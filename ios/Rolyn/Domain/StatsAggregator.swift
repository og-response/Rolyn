import Foundation

/// What the Statistics screen is currently narrowed to.
///
/// Every field is optional and `nil` means "do not narrow on this at all".
/// A non-nil empty set means the opposite — match nothing — which is a state
/// the screen can reach while the user is deselecting chips, and which the
/// folds honour rather than quietly reinterpret.
struct StatsFilter: Hashable, Sendable {
    /// nil — every account already in scope. The only field a `DailySummary`
    /// can answer, which is what keeps the cheap cashflow path alive.
    var accountIds: Set<UUID>?
    /// nil — every category. A parent id also takes everything filed under it.
    var categoryIds: Set<UUID>?
    /// nil — no floor. Compared against the *absolute* amount, so it reads the
    /// same whether the row is stored signed or unsigned.
    var minAmountMinor: Int?

    /// Narrows nothing. The resting state of the screen.
    static let all = StatsFilter()

    init(
        accountIds: Set<UUID>? = nil,
        categoryIds: Set<UUID>? = nil,
        minAmountMinor: Int? = nil
    ) {
        self.accountIds = accountIds
        self.categoryIds = categoryIds
        self.minAmountMinor = minAmountMinor
    }

    var isActive: Bool {
        accountIds != nil || categoryIds != nil || minAmountMinor != nil
    }

    /// True when the filter asks something a per-day-per-account aggregate
    /// cannot answer, and the caller therefore has to fold transactions.
    ///
    /// A `DailySummary` carries a day, an account and two totals — no category
    /// and no individual amounts — so exactly those two fields force the
    /// expensive path. An account filter alone stays on the cheap, indexed
    /// summaries path, which is the default and has to remain so.
    var needsTransactions: Bool {
        categoryIds != nil || minAmountMinor != nil
    }

    /// The account is all a daily aggregate can be narrowed by; see
    /// `needsTransactions` for the two fields this deliberately ignores.
    func matches(_ summary: DailySummary) -> Bool {
        guard let accountIds else { return true }
        return accountIds.contains(summary.accountId)
    }

    /// `categoryById` is the category table keyed by id — the tree the roll-up
    /// walks. Passed in rather than rebuilt so a fold pays for it once.
    func matches(_ transaction: Transaction, categoryById: [UUID: Category]) -> Bool {
        if let accountIds, !accountIds.contains(transaction.accountId) { return false }
        if let minAmountMinor, transaction.money.magnitudeMinor < minAmountMinor { return false }
        guard let categoryIds else { return true }
        // The same three-step roll-up `StatsAggregator.breakdown` and
        // `OperationsListViewModel.matches` already perform: the leaf is the
        // subcategory whenever there is one, no category at all counts as
        // Uncategorized, and picking a parent takes everything filed under it.
        // Three lists on one screen read the same rows — a fourth rule here
        // would put them permanently out of agreement.
        let leaf = transaction.effectiveCategoryId ?? Category.uncategorizedId
        if categoryIds.contains(leaf) { return true }
        guard let parentId = categoryById[leaf]?.parentId else { return false }
        return categoryIds.contains(parentId)
    }
}

enum StatsAggregator {

    /// How wide one chart bar is. A year of daily bars is 365 unreadable
    /// slivers, so long periods fold into weeks and then months.
    enum Granularity: Hashable, Sendable {
        case day, week, month

        /// Chosen so a chart never draws more than ~62 bars.
        static func fitting(_ range: ClosedRange<Date>, calendar: Calendar) -> Granularity {
            let first = calendar.startOfDay(for: range.lowerBound)
            let last = calendar.startOfDay(for: range.upperBound)
            let span = (calendar.dateComponents([.day], from: first, to: last).day ?? 0) + 1
            return switch span {
            case ...62: .day
            case ...400: .week
            default: .month
            }
        }

        fileprivate var component: Calendar.Component {
            switch self {
            case .day: .day
            case .week: .weekOfYear
            case .month: .month
            }
        }

        /// Start of the bucket `date` falls in: midnight, the calendar's
        /// `firstWeekday`, or the 1st of the month.
        fileprivate func bucketStart(of date: Date, calendar: Calendar) -> Date {
            calendar.dateInterval(of: component, for: date)?.start ?? calendar.startOfDay(for: date)
        }

        /// Start of the bucket after the one beginning at `start`. Taken from the
        /// interval's end rather than by adding a component so a DST day that is
        /// 23 or 25 hours long still lands exactly on the next boundary.
        fileprivate func nextStart(after start: Date, calendar: Calendar) -> Date? {
            calendar.dateInterval(of: component, for: start)?.end
        }
    }

    struct Bucket: Hashable, Sendable {
        /// Start of the bucket, not of the transaction that landed in it.
        var start: Date
        var expenseMinor: Int
        var incomeMinor: Int
    }

    // TODO: remove once StatisticsView moves to buckets
    typealias DayBar = Bucket

    /// Rows left out of a total because their currency is not the one on
    /// screen. Reported so the UI can say so instead of quietly losing money.
    struct Skipped: Hashable, Sendable {
        var count: Int              // rows dropped
        var currencyCodes: [String] // sorted, deduped
        var isEmpty: Bool { count == 0 }
    }

    struct Cashflow: Hashable, Sendable {
        var bars: [Bucket]
        var granularity: Granularity
        var totalExpenseMinor: Int
        var totalIncomeMinor: Int
        var netMinor: Int { totalIncomeMinor - totalExpenseMinor }
        var maxValueMinor: Int
        var skipped: Skipped
    }

    struct CategorySlice: Hashable, Sendable, Identifiable {
        /// Stable across reloads and unique within one list. A parent and its
        /// remainder row share a `categoryId`, so the child form is qualified.
        var id: String {
            guard let parentId else { return categoryId.uuidString }
            return "\(parentId.uuidString)/\(categoryId.uuidString)"
        }
        var categoryId: UUID
        var name: String
        var icon: String
        var colorHex: UInt32
        var imageData: Data?
        var amountMinor: Int
        /// Always against the grand total, parents and children alike, so the
        /// percentages on one screen stay comparable.
        var share: Double
        /// nil on a top-level row, the parent's id on a drilled-in child.
        var parentId: UUID?
        /// The category has children that actually spent something this period.
        var isExpandable: Bool
        var depth: Int
    }

    struct Breakdown: Hashable, Sendable {
        var slices: [CategorySlice]
        var skipped: Skipped
    }

    struct MerchantSlice: Hashable, Sendable, Identifiable {
        /// Stable across reloads and unique within one list: the merchant's
        /// uuid, `name:<normalised text>` for a shop only the bank string
        /// names, or `none` for the row that holds everything with no merchant
        /// at all. Also the tiebreak when two merchants cost the same.
        var id: String
        /// nil on the un-merchanted row, and on a group held together only by
        /// its normalised bank text.
        var merchantId: UUID?
        var name: String
        var amountMinor: Int
        var transactionCount: Int
        /// Against the total of every row here, the un-merchanted one included,
        /// so the shares on this list sum to 1 the way the category list's do.
        var share: Double
    }

    struct MerchantBreakdown: Hashable, Sendable {
        var slices: [MerchantSlice]
        var skipped: Skipped
    }

    /// One recurring rule, priced per month.
    struct RecurringCost: Hashable, Sendable, Identifiable {
        var id: UUID { ruleId }
        var ruleId: UUID
        var name: String
        var accountId: UUID
        var categoryId: UUID?
        var monthlyCostMinor: Int
        /// Day of the month the rule fires, straight off its schedule. Clamped
        /// to the last day of a short month when it actually fires — see
        /// `RecurringEngine.clampedDate` — so 31 here can mean the 28th.
        var dayOfMonth: Int
        var nextFireDate: Date
    }

    struct RecurringSummary: Hashable, Sendable {
        /// Expense rules in the screen's currency, dearest first.
        var rules: [RecurringCost]
        var monthlyTotalMinor: Int
        /// Spent in the period by transactions a rule actually generated, i.e.
        /// carrying a `recurringRuleId`.
        var periodRecurringMinor: Int
        /// Everything spent in the period, in the screen's currency.
        var periodSpendingMinor: Int
        /// `periodRecurringMinor / periodSpendingMinor`, 0…1, and 0 when the
        /// period spent nothing.
        ///
        /// Measured on what the rules actually charged inside this period, not
        /// on `monthlyTotalMinor` — a monthly figure divided by a seven-day
        /// period would report a share well over 100% and mean nothing.
        var periodShare: Double
        /// Rules *and* transactions left out for being in another currency —
        /// both are rows these totals do not contain, and a subscription billed
        /// in euro is exactly the one a złoty total must not lose in silence.
        var skipped: Skipped
    }

    // MARK: - Cashflow

    /// The cheap path, and the default: one indexed aggregate row per day per
    /// account instead of every transaction in the period.
    ///
    /// It can only be narrowed by account — see `StatsFilter.needsTransactions`
    /// for the two fields a daily aggregate cannot answer. Passing a filter
    /// that sets either of them is a caller bug, not something to paper over
    /// here, so it trips an assertion rather than returning a quietly wrong
    /// chart.
    static func cashflow(
        summaries: [DailySummary],
        in range: ClosedRange<Date>,
        currency: Currency,
        granularity: Granularity,
        filter: StatsFilter = .all,
        calendar: Calendar = .current
    ) -> Cashflow {
        assert(
            !filter.needsTransactions,
            "StatsFilter narrows below the account level; fold cashflow(transactions:) instead"
        )
        var byStart = emptyBuckets(in: range, granularity: granularity, calendar: calendar)
        var skippedCount = 0
        var skippedCodes: Set<String> = []

        for summary in summaries {
            guard filter.matches(summary) else { continue }
            let key = granularity.bucketStart(of: summary.day, calendar: calendar)
            guard var bucket = byStart[key] else { continue }
            guard summary.currency == currency else {
                // A row carrying neither income nor expense — a day whose only
                // movement was a transfer — has nothing this chart could have
                // shown in any currency. Counting it would claim money was left
                // out that was never on the chart to begin with, and it is the
                // one case where this path and `cashflow(transactions:)` would
                // otherwise disagree.
                if summary.incomeMinor != 0 || summary.expenseMinor != 0 {
                    skippedCount += 1
                    skippedCodes.insert(summary.currency.code)
                }
                continue
            }
            bucket.expenseMinor = Money.saturatedAdd(bucket.expenseMinor, summary.expenseMinor)
            bucket.incomeMinor = Money.saturatedAdd(bucket.incomeMinor, summary.incomeMinor)
            byStart[key] = bucket
        }

        return makeCashflow(
            byStart, granularity: granularity,
            skipped: Skipped(count: skippedCount, currencyCodes: skippedCodes.sorted())
        )
    }

    /// The same chart, folded from individual rows. Costs a full scan of the
    /// period, so it is only worth taking when the filter asks something the
    /// summaries cannot answer — `StatsFilter.needsTransactions` is that
    /// question, and the caller is expected to branch on it.
    ///
    /// `categories` is the tree a category filter rolls up through; the fold
    /// itself never groups by category.
    static func cashflow(
        transactions: [Transaction],
        categories: [Category],
        in range: ClosedRange<Date>,
        currency: Currency,
        granularity: Granularity,
        filter: StatsFilter = .all,
        calendar: Calendar = .current
    ) -> Cashflow {
        var byStart = emptyBuckets(in: range, granularity: granularity, calendar: calendar)
        let categoryById = Dictionary(
            categories.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }
        )
        var skippedCount = 0
        var skippedCodes: Set<String> = []

        for tx in transactions {
            let field: WritableKeyPath<Bucket, Int>
            switch tx.kind {
            // A transfer only moves money between the user's own accounts. The
            // daily aggregate books it under `transferMinor` and leaves income
            // and expense alone, so no cashflow chart has ever drawn one —
            // which is why it is dropped *before* the currency check. A euro
            // transfer is not money this chart lost.
            case .transfer, .adjustment: continue
            case .expense: field = \.expenseMinor
            case .income: field = \.incomeMinor
            }
            // Ahead of the currency check as well: a row the user filtered away
            // was not left out because of its currency, and saying so would
            // name money the screen is not missing.
            guard filter.matches(tx, categoryById: categoryById) else { continue }
            let key = granularity.bucketStart(of: tx.date, calendar: calendar)
            guard var bucket = byStart[key] else { continue }
            guard tx.money.currency == currency else {
                skippedCount += 1
                skippedCodes.insert(tx.money.currency.code)
                continue
            }
            bucket[keyPath: field] = Money.saturatedAdd(
                bucket[keyPath: field], tx.money.magnitudeMinor
            )
            byStart[key] = bucket
        }

        return makeCashflow(
            byStart, granularity: granularity,
            skipped: Skipped(count: skippedCount, currencyCodes: skippedCodes.sorted())
        )
    }

    /// Every bucket the period covers, at zero. A week without spending is a
    /// gap in the chart, not a missing column.
    private static func emptyBuckets(
        in range: ClosedRange<Date>,
        granularity: Granularity,
        calendar: Calendar
    ) -> [Date: Bucket] {
        var byStart: [Date: Bucket] = [:]
        var cursor = granularity.bucketStart(of: range.lowerBound, calendar: calendar)
        let lastDay = calendar.startOfDay(for: range.upperBound)
        while cursor <= lastDay {
            byStart[cursor] = Bucket(start: cursor, expenseMinor: 0, incomeMinor: 0)
            guard let next = granularity.nextStart(after: cursor, calendar: calendar),
                  next > cursor else { break }
            cursor = next
        }
        return byStart
    }

    /// Shared by both folds on purpose: the two paths have to be swappable, and
    /// the totals agreeing is then structural rather than a coincidence two
    /// copies of this arithmetic happen to preserve.
    private static func makeCashflow(
        _ byStart: [Date: Bucket],
        granularity: Granularity,
        skipped: Skipped
    ) -> Cashflow {
        let bars = byStart.values.sorted { $0.start < $1.start }
        return Cashflow(
            bars: bars,
            granularity: granularity,
            totalExpenseMinor: bars.reduce(0) { Money.saturatedAdd($0, $1.expenseMinor) },
            totalIncomeMinor: bars.reduce(0) { Money.saturatedAdd($0, $1.incomeMinor) },
            maxValueMinor: bars.reduce(0) { max($0, max($1.expenseMinor, $1.incomeMinor)) },
            skipped: skipped
        )
    }

    // TODO: remove once StatisticsView moves to buckets
    static func cashflow(
        summaries: [DailySummary],
        in range: ClosedRange<Date>,
        currency: Currency,
        calendar: Calendar = .current
    ) -> Cashflow {
        cashflow(
            summaries: summaries, in: range, currency: currency,
            granularity: .day, calendar: calendar
        )
    }

    // MARK: - Category breakdown

    /// Folds every transaction onto its top-level category. Parents listed in
    /// `expanded` are followed by their own children, so a drill-in is a
    /// re-render of the same flat list rather than a second screen.
    static func breakdown(
        transactions: [Transaction],
        categories: [Category],
        kind: BreakdownKind,
        currency: Currency,
        filter: StatsFilter = .all,
        expanded: Set<UUID>
    ) -> Breakdown {
        let categoryById = Dictionary(first: categories)
        var rootTotals: [UUID: Int] = [:]
        var childTotals: [UUID: [UUID: Int]] = [:]
        var skippedCount = 0
        var skippedCodes: Set<String> = []

        for tx in transactions {
            // Kind is checked before currency so a euro *income* row is not
            // reported as missing from an *expense* chart it never belonged to.
            guard kind.matches(tx.kind) else { continue }
            // Likewise the filter: a row the user narrowed away is not money
            // this breakdown lost to a foreign currency.
            guard filter.matches(tx, categoryById: categoryById) else { continue }
            guard tx.money.currency == currency else {
                skippedCount += 1
                skippedCodes.insert(tx.money.currency.code)
                continue
            }
            let leafId = tx.effectiveCategoryId ?? Category.uncategorizedId
            let parentId = categoryById[leafId]?.parentId.flatMap { categoryById[$0]?.id }
            let rootId = parentId ?? leafId
            let amount = tx.money.magnitudeMinor
            rootTotals[rootId] = Money.saturatedAdd(rootTotals[rootId] ?? 0, amount)
            if parentId != nil {
                var children = childTotals[rootId] ?? [:]
                children[leafId] = Money.saturatedAdd(children[leafId] ?? 0, amount)
                childTotals[rootId] = children
            }
        }

        let skipped = Skipped(count: skippedCount, currencyCodes: skippedCodes.sorted())
        let grandTotal = rootTotals.values.reduce(0, Money.saturatedAdd)
        guard grandTotal > 0 else { return Breakdown(slices: [], skipped: skipped) }

        var slices: [CategorySlice] = []
        for (rootId, amount) in rootTotals.sorted(by: byAmountThenId) {
            let children = childTotals[rootId] ?? [:]
            slices.append(makeSlice(
                categoryId: rootId, amountMinor: amount, grandTotal: grandTotal,
                categoryById: categoryById,
                parentId: nil, isExpandable: !children.isEmpty, depth: 0
            ))
            guard expanded.contains(rootId), !children.isEmpty else { continue }
            for (childId, childAmount) in children.sorted(by: byAmountThenId) {
                slices.append(makeSlice(
                    categoryId: childId, amountMinor: childAmount, grandTotal: grandTotal,
                    categoryById: categoryById,
                    parentId: rootId, isExpandable: false, depth: 1
                ))
            }
            // Money booked straight onto the parent has no child category to name,
            // but the rows under a parent still have to add up to it. It goes last,
            // and the view spots it by `categoryId == parentId` at depth 1.
            let childTotal = children.values.reduce(0, Money.saturatedAdd)
            let remainder = Money.saturatedSubtract(amount, childTotal)
            if remainder > 0 {
                slices.append(makeSlice(
                    categoryId: rootId, amountMinor: remainder, grandTotal: grandTotal,
                    categoryById: categoryById,
                    parentId: rootId, isExpandable: false, depth: 1
                ))
            }
        }
        return Breakdown(slices: slices, skipped: skipped)
    }

    struct GroupTotal: Hashable, Sendable {
        var group: CategoryGroup
        var amountMinor: Int
        var share: Double
    }

    static func groupTotals(_ breakdown: Breakdown, categories: [Category]) -> [GroupTotal] {
        let groupByCategory = Dictionary(keepingFirst: categories.compactMap { category in
            category.parentId == nil ? category.group.map { (category.id, $0.id) } : nil
        })
        var totals: [UUID: (amount: Int, share: Double)] = [:]
        for slice in breakdown.slices where slice.depth == 0 {
            guard let id = groupByCategory[slice.categoryId] else { continue }
            let current = totals[id] ?? (0, 0)
            totals[id] = (Money.saturatedAdd(current.amount, slice.amountMinor), current.share + slice.share)
        }
        return CategoryGroup.all(in: categories)
            .compactMap { group in
                totals[group.id].map { GroupTotal(group: group, amountMinor: $0.amount, share: min(1, $0.share)) }
            }
            .sorted { $0.amountMinor > $1.amountMinor }
    }

    /// Biggest first, ties broken by id so the list does not reshuffle between
    /// reloads — `Dictionary` order is not stable and `sort` is not stable either.
    private static func byAmountThenId(
        _ lhs: (key: UUID, value: Int),
        _ rhs: (key: UUID, value: Int)
    ) -> Bool {
        lhs.value == rhs.value
            ? lhs.key.uuidString < rhs.key.uuidString
            : lhs.value > rhs.value
    }

    // TODO: remove once StatisticsView moves to Breakdown
    static func categoryBreakdown(
        transactions: [Transaction],
        categories: [Category],
        kind: BreakdownKind,
        currency: Currency
    ) -> [CategorySlice] {
        breakdown(
            transactions: transactions, categories: categories,
            kind: kind, currency: currency, expanded: []
        ).slices
    }

    private static func makeSlice(
        categoryId: UUID,
        amountMinor: Int,
        grandTotal: Int,
        categoryById: [UUID: Category],
        parentId: UUID?,
        isExpandable: Bool,
        depth: Int
    ) -> CategorySlice {
        let category = categoryById[categoryId]
        return CategorySlice(
            categoryId: categoryId,
            name: category?.name ?? "Uncategorized",
            icon: category?.icon ?? "slash.circle",
            colorHex: category?.colorHex ?? 0x8E8E93,
            imageData: category?.imageData,
            amountMinor: amountMinor,
            share: Double(amountMinor) / Double(grandTotal),
            parentId: parentId,
            isExpandable: isExpandable,
            depth: depth
        )
    }

    // MARK: - Merchant breakdown

    /// Where the period's money went by shop rather than by category, ranked.
    ///
    /// Three things can name a row, in this order:
    ///
    /// 1. `merchantId` — the merchant the importer already resolved.
    /// 2. `originalMerchantName` run through `MerchantResolver`, the same
    ///    resolver the importer uses. A row typed by hand, or imported before
    ///    that merchant existed, carries only the bank's text; resolving it
    ///    here is what keeps one shop to one row.
    /// 3. Failing that, the text's *normalised* form. "BIEDRONKA 1234" and
    ///    "biedronka 5678" are one shop with two terminal ids, and dropping
    ///    both would hide real spending behind a data-quality problem.
    ///
    /// Rows with no merchant and no usable text are **kept, as one row**, for
    /// the same reason `breakdown` keeps "Uncategorized": the rows on screen
    /// have to add up to the period, and dropping them would inflate every
    /// share above it. It ranks by amount like any other row — the screen, not
    /// the fold, decides whether to pin or dim it.
    static func merchantBreakdown(
        transactions: [Transaction],
        merchants: [Merchant],
        categories: [Category],
        kind: BreakdownKind = .expense,
        currency: Currency,
        filter: StatsFilter = .all
    ) -> MerchantBreakdown {
        let merchantById = Dictionary(
            merchants.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }
        )
        let categoryById = Dictionary(
            categories.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }
        )
        let normalizer = MerchantNormalizer()
        // `normalize` compiles half a dozen regular expressions per call and a
        // bank repeats its strings, so both lookups are memoised — and the
        // resolver, which normalises every alias in the database to build
        // itself, is not built at all until a row actually needs it.
        var resolver: MerchantResolver?
        var resolvedByRaw: [String: UUID?] = [:]
        var normalizedByRaw: [String: String] = [:]

        var groups: [String: MerchantGroup] = [:]
        var skippedCount = 0
        var skippedCodes: Set<String> = []

        for tx in transactions {
            guard kind.matches(tx.kind) else { continue }
            guard filter.matches(tx, categoryById: categoryById) else { continue }
            guard tx.money.currency == currency else {
                skippedCount += 1
                skippedCodes.insert(tx.money.currency.code)
                continue
            }

            let raw = tx.originalMerchantName?.trimmingCharacters(in: .whitespacesAndNewlines)
            var merchantId = tx.merchantId
            if merchantId == nil, let raw, !raw.isEmpty {
                if let cached = resolvedByRaw[raw] {
                    merchantId = cached
                } else {
                    let engine = resolver ?? MerchantResolver(merchants: merchants, normalizer: normalizer)
                    resolver = engine
                    let found = engine.resolve(raw)?.id
                    resolvedByRaw[raw] = found
                    merchantId = found
                }
            }

            let key: String
            if let merchantId {
                key = merchantId.uuidString
            } else if let raw, !raw.isEmpty {
                let normalized = normalizedByRaw[raw] ?? normalizer.normalize(raw)
                normalizedByRaw[raw] = normalized
                key = normalized.isEmpty ? Self.noMerchantKey : Self.textKeyPrefix + normalized
            } else {
                key = Self.noMerchantKey
            }

            var group = groups[key] ?? MerchantGroup(merchantId: merchantId)
            group.amountMinor = Money.saturatedAdd(group.amountMinor, tx.money.magnitudeMinor)
            group.transactionCount += 1
            if let raw, !raw.isEmpty { group.rawNames[raw, default: 0] += 1 }
            groups[key] = group
        }

        let skipped = Skipped(count: skippedCount, currencyCodes: skippedCodes.sorted())
        let grandTotal = groups.values.reduce(0) { Money.saturatedAdd($0, $1.amountMinor) }
        guard grandTotal > 0 else { return MerchantBreakdown(slices: [], skipped: skipped) }

        var slices = groups.map { key, group in
            MerchantSlice(
                id: key,
                merchantId: group.merchantId,
                // A row that points at a merchant the caller did not hand over
                // still has a merchant — labelling it "No merchant" would be a
                // false statement about the data, not a graceful fallback.
                name: group.merchantId.flatMap { merchantById[$0]?.canonicalName }
                    ?? group.displayName
                    ?? (group.merchantId == nil ? Self.noMerchantName : Self.unknownMerchantName),
                amountMinor: group.amountMinor,
                transactionCount: group.transactionCount,
                share: Double(group.amountMinor) / Double(grandTotal)
            )
        }
        // Biggest first, ties broken by id — `Dictionary` order is not stable
        // and `sort` is not stable either, so two shops that cost the same
        // would otherwise swap places between reloads.
        slices.sort { $0.amountMinor == $1.amountMinor ? $0.id < $1.id : $0.amountMinor > $1.amountMinor }
        return MerchantBreakdown(slices: slices, skipped: skipped)
    }

    private static let noMerchantKey = "none"
    private static let textKeyPrefix = "name:"
    private static let noMerchantName = "No merchant"
    private static let unknownMerchantName = "Unknown merchant"

    private struct MerchantGroup {
        var merchantId: UUID?
        var amountMinor = 0
        var transactionCount = 0
        /// The bank strings seen in this group and how often. Only consulted
        /// when no resolved merchant can name the row.
        var rawNames: [String: Int] = [:]

        /// The commonest spelling the bank used, ties broken alphabetically —
        /// deterministic, and it beats showing the normalised key, which is
        /// stripped and lower-cased for matching rather than for reading.
        var displayName: String? {
            rawNames.max { lhs, rhs in
                lhs.value == rhs.value ? lhs.key > rhs.key : lhs.value < rhs.value
            }?.key
        }
    }

    // MARK: - Recurring rules

    /// What the subscriptions cost per month, and how much of this period they
    /// actually accounted for.
    ///
    /// Only expense rules in the screen's currency: money paid *in* on a
    /// schedule is not a subscription, and a transfer only moves money between
    /// the user's own accounts.
    static func recurringSummary(
        rules: [RecurringRule],
        transactions: [Transaction],
        currency: Currency
    ) -> RecurringSummary {
        var costs: [RecurringCost] = []
        var skippedCount = 0
        var skippedCodes: Set<String> = []

        for rule in rules {
            guard rule.kind == .expense else { continue }
            guard rule.money.currency == currency else {
                skippedCount += 1
                skippedCodes.insert(rule.money.currency.code)
                continue
            }
            // A monthly rule's amount is its monthly cost; a yearly one is
            // amortised across twelve months so the monthly total stays comparable.
            let dayOfMonth: Int
            let monthlyCostMinor: Int
            switch rule.schedule {
            case .monthly(let day):
                dayOfMonth = day
                monthlyCostMinor = rule.money.magnitudeMinor
            case .yearly(_, let day):
                dayOfMonth = day
                monthlyCostMinor = rule.money.magnitudeMinor / 12
            }
            costs.append(RecurringCost(
                ruleId: rule.id,
                name: rule.name,
                accountId: rule.accountId,
                categoryId: rule.categoryId,
                monthlyCostMinor: monthlyCostMinor,
                dayOfMonth: dayOfMonth,
                nextFireDate: rule.nextFireDate
            ))
        }
        costs.sort {
            $0.monthlyCostMinor == $1.monthlyCostMinor
                ? $0.ruleId.uuidString < $1.ruleId.uuidString
                : $0.monthlyCostMinor > $1.monthlyCostMinor
        }

        var periodSpendingMinor = 0
        var periodRecurringMinor = 0
        for tx in transactions {
            guard tx.kind == .expense else { continue }
            guard tx.money.currency == currency else {
                skippedCount += 1
                skippedCodes.insert(tx.money.currency.code)
                continue
            }
            let amount = tx.money.magnitudeMinor
            periodSpendingMinor = Money.saturatedAdd(periodSpendingMinor, amount)
            // `recurringRuleId` is stamped on by `RecurringEngine.generate`, so
            // this counts what the rules actually charged inside this window —
            // a rule created yesterday does not retroactively claim a share.
            if tx.recurringRuleId != nil {
                periodRecurringMinor = Money.saturatedAdd(periodRecurringMinor, amount)
            }
        }

        return RecurringSummary(
            rules: costs,
            monthlyTotalMinor: costs.reduce(0) { Money.saturatedAdd($0, $1.monthlyCostMinor) },
            periodRecurringMinor: periodRecurringMinor,
            periodSpendingMinor: periodSpendingMinor,
            periodShare: periodSpendingMinor > 0
                ? Double(periodRecurringMinor) / Double(periodSpendingMinor)
                : 0,
            skipped: Skipped(count: skippedCount, currencyCodes: skippedCodes.sorted())
        )
    }

    enum BreakdownKind: Hashable, Sendable {
        case expense, income

        func matches(_ kind: TransactionKind) -> Bool {
            switch (self, kind) {
            case (.expense, .expense), (.income, .income): true
            default: false
            }
        }
    }
}

// TODO: remove once StatisticsView moves to buckets
extension StatsAggregator.Bucket {
    var day: Date { start }
}

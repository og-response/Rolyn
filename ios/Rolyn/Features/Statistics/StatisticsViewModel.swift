import Foundation
import Observation

@MainActor
@Observable
final class StatisticsViewModel {

    enum Tab: Hashable {
        case overview, categories, insights
    }

    /// Two readings of the same money: what it was *for*, and *who* was paid.
    /// They answer different questions over identical rows, so they are siblings
    /// on one tab rather than one buried under the other.
    enum BreakdownAxis: Hashable {
        case category, merchant
    }

    /// One fact, already written out. The grid renders these and nothing else —
    /// no formatting, no arithmetic in `body`.
    struct InsightTile: Identifiable, Hashable {
        let id: String
        var title: String
        var value: String
        var caption: String?
        var icon: String
    }

    /// One chart column with its tooltip already written. Scrubbing a chart
    /// moves a selection; it must never reach a formatter, so the money on the
    /// tooltip is a `String` before the drag starts.
    struct Bar: Identifiable, Hashable {
        var id: Date { start }
        /// Start of the bucket — a day, a week, or a month, per `granularity`.
        var start: Date
        var expenseMinor: Int
        var incomeMinor: Int
        /// Tooltip heading, shaped like the bucket: "16 Aug", "11 Aug – 17 Aug",
        /// "August".
        var title: String
        var expenseText: String
        var incomeText: String
    }

    struct CategoryRow: Identifiable, Hashable {
        /// The slice's id, not the category's: an expanded parent and its
        /// remainder row share a `categoryId` and would collide in a `ForEach`.
        let id: String
        /// What `toggleExpanded(_:)` takes. Not unique across the list.
        var categoryId: UUID
        var parentId: UUID?
        var depth: Int
        var isExpandable: Bool
        var isExpanded: Bool
        var name: String
        var icon: String
        /// The category's own colour, and the only thing the donut and the
        /// progress rows colour themselves from. It travels with the row, so
        /// nothing recolours when a row above opens and no two lists have to
        /// agree on an ordering. The remainder row carries its parent's.
        var colorHex: UInt32
        var imageData: Data?
        var amountText: String
        var percentText: String
        var share: Double
        /// How much this category moved against the same category one period
        /// back, in money. Nil when there is nothing to say: no previous period
        /// at all, or a category that moved by exactly zero. A category that did
        /// not exist last period carries its whole amount here rather than a
        /// percentage against a zero baseline.
        var deltaText: String?
        var deltaIsUp: Bool
        /// Whether that direction is the good one. Spending up is bad, income up
        /// is good — the same rule `StatisticsView.legend` applies to the two
        /// totals, decided here so the row only has to pick a colour and an arrow.
        var deltaIsGood: Bool
    }

    /// One shop in the ranking. Rank, count and share are strings because the
    /// list renders them and `body` computes nothing — not even `"\(index + 1)"`.
    struct MerchantRow: Identifiable, Hashable {
        let id: String
        var rank: String
        var name: String
        var amountText: String
        var countText: String
        var percentText: String
        var share: Double
        /// The row holding everything with no shop behind it. It ranks like any
        /// other row; the screen states it more quietly rather than dropping it,
        /// because the rows have to add up to the period.
        var isUnattributed: Bool
    }

    /// One recurring rule, priced per month.
    struct RecurringRow: Identifiable, Hashable {
        let id: UUID
        var name: String
        var amountText: String
        /// "Day 15 · next 15 Sep". Deliberately not an ordinal — an ordinal
        /// needs its own formatter, and "Day 15" reads the same in every locale.
        var caption: String
        var icon: String
        var colorHex: UInt32
        var imageData: Data?
    }

    /// One budget measured over the period on screen. `statusText` already says
    /// which of the two readings it is — a share of the limit, or the overrun.
    struct BudgetRow: Identifiable, Hashable {
        let id: UUID
        var categoryId: UUID
        var name: String
        var icon: String
        var colorHex: UInt32
        var imageData: Data?
        var spentText: String
        var limitText: String
        var statusText: String
        var ratio: Double
        var status: BudgetEngine.Status
    }

    /// A thing the filter sheet can offer. Selection is not in here: the sheet
    /// edits a draft and applies it once, so an option never has to be rebuilt
    /// while a finger is on it.
    struct FilterOption: Identifiable, Hashable {
        let id: UUID
        var name: String
        var icon: String
        var colorHex: UInt32
        var imageData: Data?
    }

    struct MinAmountOption: Identifiable, Hashable {
        var id: Int { minor }
        /// 0 is "no floor", which is what `StatsFilter.minAmountMinor == nil`
        /// means. The sheet maps the two.
        let minor: Int
        var title: String
    }

    /// The CSV and the name to offer it under. Built off the main actor and
    /// handed to the view, which wraps it in the same `GenericExportDocument`
    /// the Settings export uses — there is one CSV encoder in this app.
    struct ExportPayload: Equatable, Sendable {
        var csv: String
        var filename: String
        var operationCount: Int
    }

    struct Comparison: Hashable {
        var expenseDeltaPercent: Double?
        var incomeDeltaPercent: Double?
        /// How much the net moved, in minor units. The percentages answer "by
        /// how much", this answers "by how many zloty" — which is the question
        /// a headline number raises.
        var netDeltaMinor: Int

        static func percentText(_ value: Double?) -> String? {
            guard let value else { return nil }
            let rounded = value.rounded()
            guard rounded != 0 else { return "0%" }
            return "\(rounded > 0 ? "+" : "")\(String(format: "%.0f", rounded))%"
        }
    }

    /// Everything one fold needs, captured by a load and kept afterwards. This
    /// is what makes a category or amount filter a re-fold rather than six more
    /// queries: `refold()` reads exactly this and nothing else.
    private struct Loaded: Sendable {
        var range: ClosedRange<Date>
        var previousRange: ClosedRange<Date>?
        var monthRange: ClosedRange<Date>
        var granularity: StatsAggregator.Granularity
        var now: Date
        var calendar: Calendar
        var currency: Currency
        var summaries: [DailySummary]
        var previousSummaries: [DailySummary]
        var transactions: [Transaction]
        /// The previous period's rows. A per-category delta cannot come from
        /// daily aggregates — they carry no category — and keeping them here is
        /// also what lets the ghost series stay narrowed when the filter reaches
        /// below the account level.
        var previousTransactions: [Transaction]
        var recorded: [Transaction]
        var rates: ExchangeRateTable
        var accounts: [Account]
        var categories: [Category]
        var merchants: [Merchant]
        var rules: [RecurringRule]
        var budgets: [Budget]
    }

    /// Everything the folds produce, carried back from a single trip off the
    /// main actor. Eight folds over the same period; running any of them on main
    /// is what this type exists to prevent.
    private struct Folded: Sendable {
        var flow: StatsAggregator.Cashflow
        var previous: StatsAggregator.Cashflow?
        var breakdown: StatsAggregator.Breakdown
        var insights: SpendingInsights.Summary
        var merchants: StatsAggregator.MerchantBreakdown
        var recurring: StatsAggregator.RecurringSummary
        var budgets: [BudgetEngine.Progress]
        var budgetSummary: BudgetEngine.Summary
        /// Previous-period amount per `CategorySlice.id`, or nil when there is
        /// no previous period. Folded with every parent open, so a child row and
        /// an "Other" remainder are addressable whatever is open on screen now —
        /// which is what keeps a drill-in from needing a second fold.
        var previousCategoryTotals: [String: Int]?
        /// Rows the filter kept. Drives whether there is anything to export.
        var matchingCount: Int
        var periodDayCount: Int
        var periodIsBudgetMonth: Bool
    }

    var tab: Tab = .overview

    /// Which reading of the breakdown the Categories tab is showing. Purely a
    /// view concern — both lists are folded on every load.
    var breakdownAxis: BreakdownAxis = .category

    var kind: StatsAggregator.BreakdownKind = .expense {
        didSet {
            guard kind != oldValue else { return }
            // The transactions behind both sides are already loaded, so this is
            // a re-fold, not six queries. The open rows belong to the other
            // side's categories, so they close with it.
            expanded.removeAll()
            // The deltas in hand were folded against the *other* side, so they
            // go with it. No badge for one frame is a smaller lie than an
            // expense delta sitting under an income row; `refold()` refills them.
            previousCategoryTotals = nil
            rebuildBreakdown()
            // The merchant ranking is kind-driven too, but it is nowhere near as
            // cheap as one pass over categories — it resolves shop names. So the
            // list under the finger is rebuilt synchronously and the rest of the
            // screen catches up from off the main actor.
            Task { await refold() }
        }
    }

    private(set) var period: StatsPeriod = .thisMonth
    private(set) var periodOffset = 0

    var showPeriodPicker = false
    var showFilterSheet = false

    private(set) var periodTitle: String = ""
    private(set) var previousPeriodTitle: String = ""
    /// The dates the numbers on screen cover. Exposed so a drill-in can open the
    /// operations list on the same window rather than on the whole history.
    private(set) var periodRange: ClosedRange<Date>?
    private(set) var netText: String = ""
    private(set) var expenseText: String = ""
    private(set) var incomeText: String = ""
    private(set) var chartBars: [Bar] = []
    /// The same range, one period earlier, bucketed the same way — a ghost
    /// series to draw behind the current one. Empty when the comparison is off
    /// or the period has nothing before it.
    private(set) var previousChartBars: [Bar] = []
    /// What one bar covers. The axis labels its ticks by day, week or month.
    private(set) var granularity: StatsAggregator.Granularity = .day
    private(set) var maxValueMinor: Int = 0
    /// The visible list: top-level rows, plus the children of whatever is open.
    private(set) var categories: [CategoryRow] = []
    /// Top-level rows only. The donut and the "Top categories" card have to read
    /// this one — summing a parent *and* its children counts the money twice.
    private(set) var rootCategories: [CategoryRow] = []
    private(set) var totalText: String = ""
    private(set) var comparison: Comparison?
    private(set) var insights: [InsightTile] = []
    /// One line naming money this period holds but these totals do not, because
    /// it is in another currency. Nil when nothing was left out.
    private(set) var foreignNotice: String?
    /// Set when a load fails, cleared when one succeeds. A blank screen with no
    /// sentence on it claims "there is nothing here", which is a different and
    /// much worse thing to say than "this did not load".
    private(set) var errorText: String?
    /// Categories drilled into, by id. Purely a view concern — the rows behind
    /// it never leave memory.
    private(set) var expanded: Set<UUID> = []
    private(set) var isLoaded = false

    // MARK: - Filter

    private(set) var filter: StatsFilter = .all
    /// What the filter currently narrows to, written out. Nil when nothing is
    /// narrowed — the screen shows the bar only when there is something to say.
    private(set) var filterSummary: String?
    private(set) var accountOptions: [FilterOption] = []
    private(set) var categoryOptions: [FilterOption] = []
    private(set) var minAmountOptions: [MinAmountOption] = []

    var isFilterActive: Bool { filter.isActive }
    /// A one-account scope has nothing to choose between, so the sheet drops the
    /// section rather than showing a list of one.
    var offersAccountFilter: Bool { accountOptions.count > 1 }

    // MARK: - Merchants

    private(set) var merchantRows: [MerchantRow] = []
    private(set) var merchantTotalText: String = ""
    /// "Top 12 of 48" — or just "12 merchants" when nothing was cut off.
    private(set) var merchantHeaderText: String = ""

    // MARK: - Recurring

    private(set) var recurringRows: [RecurringRow] = []
    private(set) var recurringMonthlyText: String = ""
    private(set) var recurringCountText: String = ""
    /// "18% of what this period spent". Nil when the period spent nothing, where
    /// a share would be a division by zero dressed up as a fact.
    private(set) var recurringShareText: String?
    private(set) var recurringShare: Double = 0
    private(set) var recurringPeriodText: String = ""

    // MARK: - Budgets

    private(set) var groupRows: [CategoryRow] = []
    private(set) var budgetRows: [BudgetRow] = []
    private(set) var budgetHeadlineText: String = ""
    private(set) var budgetCaptionText: String = ""
    private(set) var budgetRatio: Double = 0
    /// Says so when the budgets' month and the period on screen are not the same
    /// window. Without it the card would put a week's spending against a month's
    /// limit and let the bar imply they are comparable.
    private(set) var budgetNotice: String?

    // MARK: - Export

    private(set) var isPreparingExport = false
    private(set) var canExport = false

    private let deps: AppDependencies
    private let settings: AppSettings
    private(set) var currency: Currency = .pln

    /// The period's rows and catalogs, kept so a drill-in, the expense/income
    /// switch, or a category filter re-folds what is already here instead of
    /// going back to the store.
    @ObservationIgnored private var loaded: Loaded?
    /// The rows every fold *except* the breakdown had to leave out for being in
    /// another currency. The breakdown's own count is recomputed on each
    /// re-fold, so it is combined with these at the point of use.
    @ObservationIgnored private var otherSkipped: [StatsAggregator.Skipped] = []
    /// The previous period per `CategorySlice.id`. Kept so a drill-in — which
    /// only reshapes the current list — can badge the rows it opens without
    /// folding the previous period a second time.
    @ObservationIgnored private var previousCategoryTotals: [String: Int]?
    /// Monotonic identity for the latest store request. Period/filter/workspace
    /// changes are allowed to overlap, but only the newest request may publish.
    @ObservationIgnored private var reloadGeneration: UInt64 = 0

    init(deps: AppDependencies, settings injectedSettings: AppSettings? = nil) {
        self.deps = deps
        self.settings = injectedSettings ?? .shared
    }

    var canGoForward: Bool { period.isShiftable && periodOffset < 0 }
    var canShiftPeriod: Bool { period.isShiftable }
    var breakdownTitle: String { kind == .expense ? "Expenses" : "Income" }
    /// The merchant list follows the same expense/income switch as the donut, so
    /// its heading has to as well — "Paid to" over a list of salaries is wrong.
    var merchantTitle: String { kind == .expense ? "Paid to" : "Received from" }

    var expenseDeltaText: String? { Comparison.percentText(comparison?.expenseDeltaPercent) }
    var incomeDeltaText: String? { Comparison.percentText(comparison?.incomeDeltaPercent) }

    /// Previous-period totals, formatted — for the comparison rows in the
    /// blown-up Expenses/Income detail. Nil when the comparison is off.
    var hasComparison: Bool { !previousChartBars.isEmpty }
    var previousExpenseText: String {
        Formatters.money(minor: previousChartBars.reduce(0) { $0 + $1.expenseMinor }, currency: currency)
    }
    var previousIncomeText: String {
        Formatters.money(minor: previousChartBars.reduce(0) { $0 + $1.incomeMinor }, currency: currency)
    }

    /// The headline delta: how much better or worse this period is than the one
    /// before it, in money. Nil when there is no previous period to compare
    /// against, or when nothing moved.
    var netDeltaText: String? {
        guard let minor = comparison?.netDeltaMinor, minor != 0 else { return nil }
        return Formatters.money(minor: minor, currency: currency, forceSign: true)
    }

    var isNetDeltaPositive: Bool { (comparison?.netDeltaMinor ?? 0) >= 0 }

    struct RefreshID: Hashable {
        let dataRevision: UInt64
        let periodSettings: PeriodSettings
        let comparePeriods: Bool
        let convertsCurrencies: Bool
    }

    var refreshID: RefreshID {
        RefreshID(
            dataRevision: deps.dataRevision,
            periodSettings: settings.periodSettings,
            comparePeriods: settings.comparePeriods,
            convertsCurrencies: settings.convertsCurrencies
        )
    }

    func start() async {
        do {
            try await deps.bootstrap()
        } catch {
            errorText = Self.loadFailure
            return
        }
        await reload()
    }

    /// The way back from `errorText`. Goes through `start()` rather than
    /// `reload()` because the failure may well have been the bootstrap, and
    /// `reload()` returns without a word when there is no store.
    func retry() async {
        errorText = nil
        await start()
    }

    func selectPeriod(_ newPeriod: StatsPeriod) async {
        period = newPeriod
        periodOffset = 0
        await reload()
    }

    var showsPaywall = false

    func previousPeriod() async {
        guard canShiftPeriod else { return }
        guard FreeTier.isPro() else { showsPaywall = true; return }
        periodOffset -= 1
        await reload()
    }

    func nextPeriod() async {
        guard canGoForward else { return }
        periodOffset += 1
        await reload()
    }

    /// Open or close a category. Neither branch touches the store: the drill-in
    /// is a re-fold of rows this screen already holds.
    func toggleExpanded(_ categoryId: UUID) {
        if expanded.contains(categoryId) {
            expanded.remove(categoryId)
        } else {
            expanded.insert(categoryId)
        }
        rebuildBreakdown()
    }

    /// Narrow the screen. Which path this takes is decided by one field:
    ///
    /// - **accounts** change what has to be *fetched*. The cheap cashflow path
    ///   reads one indexed aggregate row per day per account, and "All time" is
    ///   the span the *selected* accounts occupy, so both the queries and the
    ///   period itself move. That is a reload.
    /// - **categories** and **minimum amount** are answers a daily aggregate
    ///   cannot give at all; they are folded out of the transactions this screen
    ///   already holds, exactly like a drill-in.
    func applyFilter(_ newFilter: StatsFilter) async {
        guard newFilter != filter else { return }
        let refetches = newFilter.accountIds != filter.accountIds
        filter = newFilter
        rebuildFilterSummary()
        if refetches || loaded == nil {
            await reload()
        } else {
            await refold()
        }
    }

    func resetFilter() async {
        await applyFilter(.all)
    }

    func reload() async {
        guard deps.isStoreReady else { return }
        reloadGeneration &+= 1
        let generation = reloadGeneration
        let requestedPeriod = period
        let requestedOffset = periodOffset
        let requestedFilter = filter
        let comparesPeriods = settings.comparePeriods
        do {
            let now = deps.clock.now
            let periodSettings = settings.periodSettings
            let calendar = periodSettings.calendar()

            let scope = try await deps.activeScope(settings: settings)
            guard generation == reloadGeneration else { return }
            // The filter's accounts are a subset of the scope, never a way out
            // of it: a workspace the user is not looking at stays invisible.
            let accountIds = Self.queryAccountIds(scope: scope, filter: requestedFilter)
            let periodCurrency = scope.anchorAccount?.currency ?? AppSettings.shared.mainCurrency

            // The bounds decide where "All time" starts — without them it used
            // to span ±50 years and hand the chart 36 525 bars. They are needed
            // before the range but not before the catalogs, so all four go out
            // at once.
            async let boundsRequest = deps.transactions.dateBounds(accountIds: accountIds)
            async let categoriesRequest = deps.categories.all(workspaceId: scope.workspace.id)
            async let merchantsRequest = loadMerchants()
            async let rulesRequest = deps.recurringRules.all()
            async let budgetsRequest = loadBudgets(workspaceId: scope.workspace.id)
            let (dataBounds, allCategories, allMerchants, allRules, allBudgets) = try await (
                boundsRequest, categoriesRequest, merchantsRequest, rulesRequest, budgetsRequest
            )
            guard generation == reloadGeneration else { return }

            let range = requestedPeriod.range(
                offset: requestedOffset, now: now,
                settings: periodSettings, dataBounds: dataBounds
            )

            let granularity = StatsAggregator.Granularity.fitting(range, calendar: calendar)
            let previousRange = comparesPeriods
                ? requestedPeriod.previousRange(
                    offset: requestedOffset,
                    now: now,
                    settings: periodSettings
                )
                : nil

            async let summariesRequest = deps.transactions.summaries(in: range, accountIds: accountIds)
            async let transactionsRequest = deps.transactions.inRange(range, accountIds: accountIds)
            async let previousRequest = loadSummaries(in: previousRange, accountIds: accountIds)
            async let previousRowsRequest = loadTransactions(in: previousRange, accountIds: accountIds)
            let (summaries, transactions, previousSummaries, previousTransactions) = try await (
                summariesRequest, transactionsRequest, previousRequest, previousRowsRequest
            )
            guard generation == reloadGeneration else { return }

            let accountIdSet = Set(accountIds)
            let rates = deps.totalRates(settings: settings)
            let input = Loaded(
                range: range,
                previousRange: previousRange,
                monthRange: StatsPeriod.thisMonth.range(now: now, settings: periodSettings),
                granularity: granularity,
                now: now,
                calendar: calendar,
                currency: periodCurrency,
                summaries: rates.converted(summaries, to: periodCurrency, calendar: calendar),
                previousSummaries: rates.converted(previousSummaries, to: periodCurrency, calendar: calendar),
                transactions: rates.converted(transactions, to: periodCurrency, calendar: calendar),
                previousTransactions: rates.converted(previousTransactions, to: periodCurrency, calendar: calendar),
                recorded: transactions,
                rates: rates,
                accounts: scope.accounts,
                categories: allCategories,
                merchants: allMerchants,
                // A rule belongs to an account, and the account list is how a
                // workspace is scoped here — `RecurringRuleStore.all()` has no
                // workspace of its own to ask about.
                rules: allRules.filter { accountIdSet.contains($0.accountId) },
                budgets: allBudgets
            )
            currency = periodCurrency
            periodTitle = requestedPeriod == .thisMonth && requestedOffset == 0
                ? requestedPeriod.listTitle
                : requestedPeriod.title(offset: requestedOffset, now: now, settings: periodSettings)
            previousPeriodTitle = requestedPeriod.title(
                offset: requestedOffset - 1,
                now: now,
                settings: periodSettings
            )
            periodRange = range
            loaded = input
            rebuildOptions(scope: scope, categories: allCategories)
            rebuildFilterSummary()

            await applyFold(of: input, generation: generation)
            guard generation == reloadGeneration else { return }
            errorText = nil
            isLoaded = true
        } catch {
            guard generation == reloadGeneration else { return }
            errorText = Self.loadFailure
        }
    }

    /// Every fold again over rows already in memory. One hop off the main actor,
    /// the same one `reload()` takes — the eight folds have exactly one home.
    private func refold() async {
        guard let input = loaded else { return }
        await applyFold(of: input, generation: reloadGeneration)
    }

    private func applyFold(of input: Loaded, generation: UInt64) async {
        let filter = self.filter
        let kind = self.kind
        let expanded = self.expanded
        let folded = await Task.detached(priority: .userInitiated) {
            Self.fold(input, filter: filter, kind: kind, expanded: expanded)
        }.value
        // Two quick taps on the expense/income switch start two folds; the first
        // to finish is not necessarily the one that was asked for last. A stale
        // result here would put an expense list under an income heading, so it
        // is dropped — whatever superseded it is already folding.
        guard generation == reloadGeneration,
              filter == self.filter,
              kind == self.kind else { return }
        apply(folded, input: input)
        // A drill-in during the fold is not stale data, only a stale *shape*:
        // the rows are right, the open one is missing its children. One more
        // pass over rows already in memory puts them back.
        if expanded != self.expanded { rebuildBreakdown() }
    }

    // MARK: - The fold

    /// Pure, and `nonisolated` so it can only ever run off the main actor.
    /// Everything the screen shows is folded here, once, from one set of inputs
    /// — which is also what keeps the tabs from disagreeing about the filter.
    nonisolated private static func fold(
        _ input: Loaded,
        filter: StatsFilter,
        kind: StatsAggregator.BreakdownKind,
        expanded: Set<UUID>
    ) -> Folded {
        let categoryById = Dictionary(
            input.categories.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }
        )
        let matching = input.transactions.filter {
            filter.matches($0, categoryById: categoryById)
        }

        // The path switch. `cashflow(summaries:)` asserts the filter stays above
        // the account level, so this branch is the contract, not an optimisation.
        // Both windows take the same one: a narrowed series with an unnarrowed
        // ghost behind it would be the "one card filtered, one not" this screen
        // exists to avoid, and the previous period's rows are here to prevent it.
        let flow: StatsAggregator.Cashflow
        if filter.needsTransactions {
            flow = StatsAggregator.cashflow(
                transactions: input.transactions, categories: input.categories,
                in: input.range, currency: input.currency,
                granularity: input.granularity, filter: filter, calendar: input.calendar
            )
        } else {
            flow = StatsAggregator.cashflow(
                summaries: input.summaries, in: input.range, currency: input.currency,
                granularity: input.granularity, filter: filter, calendar: input.calendar
            )
        }
        // Bucketed by the *current* period's granularity so the two series line
        // up bar for bar; the ghost is drawn on this chart's axis, not its own.
        let previous = input.previousRange.map { range -> StatsAggregator.Cashflow in
            filter.needsTransactions
                ? StatsAggregator.cashflow(
                    transactions: input.previousTransactions, categories: input.categories,
                    in: range, currency: input.currency,
                    granularity: input.granularity, filter: filter, calendar: input.calendar
                )
                : StatsAggregator.cashflow(
                    summaries: input.previousSummaries, in: range, currency: input.currency,
                    granularity: input.granularity, filter: filter, calendar: input.calendar
                )
        }

        // Every parent open, so the map holds a depth-0 row, a child row and an
        // "Other" remainder for each category that had one last period. What is
        // open *now* then cannot change what a row can be compared against.
        let previousCategoryTotals = input.previousRange.map { _ -> [String: Int] in
            let previousBreakdown = StatsAggregator.breakdown(
                transactions: input.previousTransactions, categories: input.categories,
                kind: kind, currency: input.currency, filter: filter,
                expanded: Set(input.categories.map(\.id))
            )
            return Dictionary(
                previousBreakdown.slices.map { ($0.id, $0.amountMinor) },
                uniquingKeysWith: { first, _ in first }
            )
        }

        // Three of the six insight tiles are folded from daily aggregates, which
        // hold no category and no individual amounts. Under a filter that asks
        // for either, the aggregates are rebuilt from the rows that survived it
        // — otherwise half the grid would quietly ignore the filter.
        let insightSummaries = filter.needsTransactions
            ? dailySummaries(from: matching, calendar: input.calendar)
            : input.summaries.filter { filter.matches($0) }

        let rules = input.rules.filter {
            matches($0, filter: filter, categoryById: categoryById)
        }
        // A budget the filter excludes is not a budget at zero — it is a budget
        // this screen is not looking at, so it leaves the list entirely.
        let budgets = input.budgets.filter {
            filter.categoryIds?.contains($0.categoryId) ?? true
        }
        let progress = BudgetEngine.progress(
            budgets: budgets, transactions: matching, categories: input.categories,
            range: input.range, now: input.now, calendar: input.calendar, rates: input.rates
        )

        return Folded(
            flow: flow,
            previous: previous,
            breakdown: StatsAggregator.breakdown(
                transactions: input.transactions, categories: input.categories,
                kind: kind, currency: input.currency, filter: filter, expanded: expanded
            ),
            insights: SpendingInsights.build(
                transactions: matching, summaries: insightSummaries, range: input.range,
                now: input.now, currency: input.currency, calendar: input.calendar
            ),
            merchants: StatsAggregator.merchantBreakdown(
                transactions: input.transactions, merchants: input.merchants,
                categories: input.categories, kind: kind,
                currency: input.currency, filter: filter
            ),
            recurring: StatsAggregator.recurringSummary(
                rules: rules, transactions: matching, currency: input.currency
            ),
            budgets: progress,
            budgetSummary: BudgetEngine.summary(progress),
            previousCategoryTotals: previousCategoryTotals,
            matchingCount: matching.count,
            periodDayCount: dayCount(input.range, calendar: input.calendar),
            periodIsBudgetMonth: sameDays(input.range, input.monthRange, calendar: input.calendar)
        )
    }

    /// The same rule `StatsFilter.matches(_:categoryById:)` applies to a
    /// transaction, restated for a rule. A subscription is filed under a
    /// category too, and a screen narrowed to Food that still listed the gym
    /// membership would be narrowed in name only. `StatsFilter` lives in
    /// `Domain/` and takes a `Transaction`; the rule form belongs here.
    nonisolated private static func matches(
        _ rule: RecurringRule,
        filter: StatsFilter,
        categoryById: [UUID: Category]
    ) -> Bool {
        if let minAmountMinor = filter.minAmountMinor,
           rule.money.magnitudeMinor < minAmountMinor { return false }
        guard let categoryIds = filter.categoryIds else { return true }
        let leaf = rule.categoryId ?? Category.uncategorizedId
        if categoryIds.contains(leaf) { return true }
        guard let parentId = categoryById[leaf]?.parentId else { return false }
        return categoryIds.contains(parentId)
    }

    /// Daily aggregates rebuilt from rows that passed the filter. Transfers are
    /// dropped for the same reason the real aggregate books them separately:
    /// moving money between one's own accounts is neither income nor spending.
    nonisolated private static func dailySummaries(
        from transactions: [Transaction],
        calendar: Calendar
    ) -> [DailySummary] {
        struct Key: Hashable {
            let day: Date
            let accountId: UUID
            let currency: Currency
        }
        var byKey: [Key: DailySummary] = [:]
        for tx in transactions {
            let incomeMinor: Int
            let expenseMinor: Int
            switch tx.kind {
            case .expense: expenseMinor = tx.money.magnitudeMinor; incomeMinor = 0
            case .income: incomeMinor = tx.money.magnitudeMinor; expenseMinor = 0
            case .transfer, .adjustment: continue
            }
            let key = Key(
                day: calendar.startOfDay(for: tx.date),
                accountId: tx.accountId,
                currency: tx.money.currency
            )
            var row = byKey[key] ?? DailySummary(
                day: key.day, accountId: key.accountId, currency: key.currency,
                incomeMinor: 0, expenseMinor: 0
            )
            row.incomeMinor += incomeMinor
            row.expenseMinor += expenseMinor
            byKey[key] = row
        }
        return Array(byKey.values)
    }

    nonisolated private static func dayCount(
        _ range: ClosedRange<Date>, calendar: Calendar
    ) -> Int {
        let start = calendar.startOfDay(for: range.lowerBound)
        let end = calendar.startOfDay(for: range.upperBound)
        return (calendar.dateComponents([.day], from: start, to: end).day ?? 0) + 1
    }

    nonisolated private static func sameDays(
        _ lhs: ClosedRange<Date>, _ rhs: ClosedRange<Date>, calendar: Calendar
    ) -> Bool {
        calendar.startOfDay(for: lhs.lowerBound) == calendar.startOfDay(for: rhs.lowerBound)
            && calendar.startOfDay(for: lhs.upperBound) == calendar.startOfDay(for: rhs.upperBound)
    }

    // MARK: - Applying a load

    private func apply(_ folded: Folded, input: Loaded) {
        let currency = input.currency
        let flow = folded.flow
        granularity = flow.granularity
        expenseText = Formatters.money(minor: flow.totalExpenseMinor, currency: currency)
        incomeText = Formatters.money(minor: flow.totalIncomeMinor, currency: currency, forceSign: true)
        netText = Formatters.money(minor: flow.netMinor, currency: currency, forceSign: true)
        chartBars = Self.bars(
            from: flow.bars, granularity: flow.granularity,
            currency: currency, calendar: input.calendar
        )
        previousChartBars = folded.previous.map { previous in
            // A previous period that moved no money is nothing to draw, not a
            // run of zeroes: a full set of empty buckets lays a dashed line
            // along the axis and claims last period was zero *every day*, which
            // is a statement about data that does not exist.
            previous.totalExpenseMinor == 0 && previous.totalIncomeMinor == 0
                ? []
                : Self.bars(
                    from: previous.bars, granularity: previous.granularity,
                    currency: currency, calendar: input.calendar
                )
        } ?? []
        // Match the chart: only previous buckets with a current X position are drawn.
        let previousPeak = previousChartBars.prefix(chartBars.count)
            .reduce(0) { max($0, max($1.expenseMinor, $1.incomeMinor)) }
        maxValueMinor = max(flow.maxValueMinor, previousPeak)

        comparison = folded.previous.map { previous in
            Comparison(
                expenseDeltaPercent: Self.delta(
                    current: flow.totalExpenseMinor, previous: previous.totalExpenseMinor
                ),
                incomeDeltaPercent: Self.delta(
                    current: flow.totalIncomeMinor, previous: previous.totalIncomeMinor
                ),
                netDeltaMinor: flow.netMinor - previous.netMinor
            )
        }

        previousCategoryTotals = folded.previousCategoryTotals
        otherSkipped = [flow.skipped, folded.merchants.skipped, folded.recurring.skipped]
        canExport = folded.matchingCount > 0

        applyMerchants(folded.merchants, currency: currency)
        applyRecurring(folded.recurring, input: input, currency: currency)
        applyBudgets(folded, input: input, currency: currency)
        insights = tiles(
            from: folded.insights,
            categories: input.categories,
            periodHasEnded: Self.hasEnded(input.range, now: input.now, calendar: input.calendar)
        )
        apply(folded.breakdown)
    }

    /// The rows and the two numbers that depend on them. Split out because four
    /// different things produce a breakdown: a reload, a drill-in, the
    /// expense/income switch, and a filter change.
    private func apply(_ breakdown: StatsAggregator.Breakdown) {
        let currency = self.currency
        let previousTotals = previousCategoryTotals
        // Spending up is bad news, income up is good news — the same rule the
        // two legend rows apply, resolved once here rather than per row.
        let upIsGood = kind == .income
        // A child is part of its parent's amount, so the total counts the top
        // level only — otherwise opening a row inflates the number in the donut.
        var total = 0
        var rows: [CategoryRow] = []
        rows.reserveCapacity(breakdown.slices.count)

        for slice in breakdown.slices {
            if slice.depth == 0 {
                total = Money.saturatedAdd(total, slice.amountMinor)
            }
            // Nil when there is no previous period at all; zero movement gets no
            // badge either, because "changed by nothing" is not a change worth a
            // line of colour under every row on the list.
            let delta = previousTotals.map {
                Money.saturatedSubtract(slice.amountMinor, $0[slice.id] ?? 0)
            }
            let movement: Int? = (delta ?? 0) == 0 ? nil : delta
            rows.append(CategoryRow(
                id: slice.id,
                categoryId: slice.categoryId,
                parentId: slice.parentId,
                depth: slice.depth,
                isExpandable: slice.isExpandable,
                isExpanded: slice.depth == 0 && expanded.contains(slice.categoryId),
                name: Self.rowName(slice),
                icon: slice.icon,
                colorHex: slice.colorHex,
                imageData: slice.imageData,
                amountText: Formatters.money(minor: slice.amountMinor, currency: currency),
                percentText: String(format: "%.1f%%", slice.share * 100),
                share: slice.share,
                // Money, never a percentage: a category that did not exist last
                // period has a zero baseline, and "+∞%" is not a fact about it.
                deltaText: movement.map {
                    Formatters.money(minor: Money.saturatedMagnitude($0), currency: currency)
                },
                deltaIsUp: (movement ?? 0) > 0,
                deltaIsGood: ((movement ?? 0) > 0) == upIsGood
            ))
        }

        categories = rows
        rootCategories = rows.filter { $0.depth == 0 }
        groupRows = Self.groupRows(
            StatsAggregator.groupTotals(breakdown, categories: loaded?.categories ?? []), currency: currency
        )
        totalText = Formatters.money(minor: total, currency: currency)
        foreignNotice = Self.foreignNotice(otherSkipped + [breakdown.skipped]) ?? loaded.flatMap(Self.conversionNotice)
    }

    private static func groupRows(_ totals: [StatsAggregator.GroupTotal], currency: Currency) -> [CategoryRow] {
        totals.map { total in
            CategoryRow(
                id: total.group.id.uuidString, categoryId: total.group.id, parentId: nil, depth: 0,
                isExpandable: false, isExpanded: false, name: total.group.name, icon: total.group.icon,
                colorHex: total.group.colorHex, imageData: nil,
                amountText: Formatters.money(minor: total.amountMinor, currency: currency),
                percentText: String(format: "%.1f%%", total.share * 100), share: total.share,
                deltaText: nil, deltaIsUp: false, deltaIsGood: false
            )
        }
    }

    private static func conversionNotice(_ input: Loaded) -> String? {
        let codes = Set(input.recorded.map(\.money.currency.code)).subtracting([input.currency.code]).sorted()
        guard !codes.isEmpty, !input.rates.quotes.isEmpty else { return nil }
        return "\(currencyList(codes)) converted at each day's rate"
    }

    /// A drill-in and the expense/income switch both re-fold rows already in
    /// memory. Linear over one period's transactions and synchronous on purpose:
    /// the row has to open under the finger, not a hop later.
    private func rebuildBreakdown() {
        guard isLoaded, let input = loaded else { return }
        apply(StatsAggregator.breakdown(
            transactions: input.transactions,
            categories: input.categories,
            kind: kind,
            currency: currency,
            filter: filter,
            expanded: expanded
        ))
    }

    private func applyMerchants(
        _ breakdown: StatsAggregator.MerchantBreakdown, currency: Currency
    ) {
        let shown = breakdown.slices.prefix(Self.merchantLimit)
        merchantRows = shown.enumerated().map { index, slice in
            MerchantRow(
                id: slice.id,
                rank: "\(index + 1)",
                name: slice.name,
                amountText: Formatters.money(minor: slice.amountMinor, currency: currency),
                countText: slice.transactionCount == 1
                    ? "1 operation"
                    : "\(slice.transactionCount) operations",
                percentText: String(format: "%.1f%%", slice.share * 100),
                share: slice.share,
                isUnattributed: slice.merchantId == nil && slice.id == Self.noMerchantId
            )
        }
        merchantTotalText = Formatters.money(
            minor: breakdown.slices.reduce(0) { $0 + $1.amountMinor }, currency: currency
        )
        let total = breakdown.slices.count
        merchantHeaderText = total > shown.count
            ? "Top \(shown.count) of \(total)"
            : (total == 1 ? "1 merchant" : "\(total) merchants")
    }

    private func applyRecurring(
        _ summary: StatsAggregator.RecurringSummary, input: Loaded, currency: Currency
    ) {
        let byId = Dictionary(
            input.categories.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }
        )
        recurringRows = summary.rules.map { rule in
            let category = rule.categoryId.flatMap { byId[$0] }
            return RecurringRow(
                id: rule.ruleId,
                name: rule.name,
                amountText: Formatters.money(minor: rule.monthlyCostMinor, currency: currency),
                caption: "Day \(rule.dayOfMonth) · next \(Formatters.shortDate(rule.nextFireDate))",
                icon: category?.icon ?? "repeat",
                colorHex: category?.colorHex ?? Self.neutralColorHex,
                imageData: category?.imageData
            )
        }
        recurringMonthlyText = Formatters.money(
            minor: summary.monthlyTotalMinor, currency: currency
        )
        recurringCountText = summary.rules.count == 1
            ? "1 rule, every month"
            : "\(summary.rules.count) rules, every month"
        recurringPeriodText = Formatters.money(
            minor: summary.periodRecurringMinor, currency: currency
        )
        recurringShare = summary.periodShare
        // A share of nothing is not zero, it is undefined — and the engine
        // reports 0 for both, so the distinction has to be made here.
        recurringShareText = summary.periodSpendingMinor > 0
            ? "\(String(format: "%.0f", summary.periodShare * 100))% of what this period spent"
            : nil
    }

    private func applyBudgets(_ folded: Folded, input: Loaded, currency: Currency) {
        let targets = BudgetTarget.index(input.categories)
        budgetRows = folded.budgets.compactMap { progress -> BudgetRow? in
            guard let target = targets[progress.budget.categoryId] else { return nil }
            let remaining = progress.remainingMinor
            return BudgetRow(
                id: progress.id,
                categoryId: target.id,
                name: target.name,
                icon: target.icon,
                colorHex: target.colorHex,
                imageData: target.imageData,
                spentText: Formatters.money(minor: progress.spentMinor, currency: currency),
                limitText: Formatters.money(minor: progress.limitMinor, currency: currency),
                statusText: remaining < 0
                    ? "Over by \(Formatters.money(minor: -remaining, currency: currency))"
                    : "\(String(format: "%.0f", min(progress.ratio, 1) * 100))% of the limit",
                ratio: min(1, max(0, progress.ratio)),
                status: progress.status
            )
        }

        let summary = folded.budgetSummary
        budgetHeadlineText = "\(Formatters.money(minor: summary.spentMinor, currency: currency))"
            + " of \(Formatters.money(minor: summary.limitMinor, currency: currency))"
        budgetRatio = min(1, max(0, summary.ratio))
        budgetCaptionText = summary.overCount > 0
            ? "\(summary.overCount) of \(budgetRows.count) over limit"
            : (budgetRows.count == 1 ? "1 budget on track" : "\(budgetRows.count) budgets on track")
        budgetNotice = Self.budgetNotice(
            periodIsBudgetMonth: folded.periodIsBudgetMonth,
            periodDayCount: folded.periodDayCount,
            monthTitle: StatsPeriod.thisMonth.title(
                now: input.now, settings: settings.periodSettings
            ),
            isFiltered: filter.isActive
        )
    }

    /// The one sentence that keeps this card honest. A budget is a limit *per
    /// month*; the period on screen is whatever the user chose. Comparing a
    /// week's spending with a month's limit is a useful thing to look at and a
    /// terrible thing to imply, so the numbers are the period's and the label
    /// says which two windows are being held against each other.
    private static func budgetNotice(
        periodIsBudgetMonth: Bool,
        periodDayCount: Int,
        monthTitle: String,
        isFiltered: Bool
    ) -> String? {
        var parts: [String] = []
        if !periodIsBudgetMonth {
            parts.append(
                periodDayCount == 1
                    ? "Limits are monthly (\(monthTitle)); this period is a single day"
                    : "Limits are monthly (\(monthTitle)); this period covers \(periodDayCount) days"
            )
        }
        if isFiltered { parts.append("filtered view") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The engine leaves the remainder row unnamed on purpose: only the screen
    /// knows it is read underneath its parent, where repeating the parent's name
    /// says nothing and "Other" says exactly what is in it. Icon and colour stay
    /// the parent's, which is what ties the row to the one above it.
    private static func rowName(_ slice: StatsAggregator.CategorySlice) -> String {
        slice.depth == 1 && slice.categoryId == slice.parentId ? "Other" : slice.name
    }

    // MARK: - Filter options

    private func rebuildOptions(scope: AppDependencies.WorkspaceScope, categories: [Category]) {
        // Only accounts the screen is already reading. Offering one it is not
        // scoped to would let the user pick a filter that can only ever return
        // nothing.
        let inScope = Set(scope.accountIds)
        accountOptions = scope.accounts
            .filter { inScope.contains($0.id) }
            .map {
                FilterOption(
                    id: $0.id, name: $0.name, icon: $0.iconAsset,
                    colorHex: $0.iconColorHex, imageData: $0.imageData
                )
            }

        // Top level only: a parent id already takes everything filed under it,
        // so a flat list of parents covers the whole tree in a tenth of the rows.
        categoryOptions = categories
            .filter { $0.parentId == nil }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            .map {
                FilterOption(
                    id: $0.id, name: $0.name, icon: $0.icon,
                    colorHex: $0.colorHex, imageData: $0.imageData
                )
            }

        let exponent = max(0, currency.minorUnitExponent)
        var unit = 1
        for _ in 0..<exponent { unit *= 10 }
        minAmountOptions = [MinAmountOption(minor: 0, title: "Any")]
            + Self.minAmountSteps.map { step in
                MinAmountOption(
                    minor: step * unit,
                    title: Formatters.money(minor: step * unit, currency: currency)
                )
            }
    }

    private func rebuildFilterSummary() {
        guard filter.isActive else {
            filterSummary = nil
            return
        }
        var parts: [String] = []
        if let ids = filter.accountIds {
            parts.append(Self.summaryPart(
                ids: ids, options: accountOptions, singular: "account", plural: "accounts"
            ))
        }
        if let ids = filter.categoryIds {
            parts.append(Self.summaryPart(
                ids: ids, options: categoryOptions, singular: "category", plural: "categories"
            ))
        }
        if let minAmountMinor = filter.minAmountMinor {
            parts.append("from \(Formatters.money(minor: minAmountMinor, currency: currency))")
        }
        filterSummary = parts.joined(separator: " · ")
    }

    /// One name when one thing is picked, a count when several are, and "none"
    /// when the user has deselected everything — which is a real state the sheet
    /// can be left in and a screen that then said "all accounts" would be lying.
    private static func summaryPart(
        ids: Set<UUID>, options: [FilterOption], singular: String, plural: String
    ) -> String {
        switch ids.count {
        case 0: return "No \(plural)"
        case 1:
            guard let id = ids.first, let match = options.first(where: { $0.id == id })
            else { return "1 \(singular)" }
            return match.name
        default: return "\(ids.count) \(plural)"
        }
    }

    private static func queryAccountIds(
        scope: AppDependencies.WorkspaceScope, filter: StatsFilter
    ) -> [UUID] {
        guard let ids = filter.accountIds else { return scope.accountIds }
        return scope.accountIds.filter { ids.contains($0) }
    }

    // MARK: - Chart bars

    private static func bars(
        from buckets: [StatsAggregator.Bucket],
        granularity: StatsAggregator.Granularity,
        currency: Currency,
        calendar: Calendar
    ) -> [Bar] {
        // Locale-wide arrays, read once for the whole chart rather than per bar.
        let monthNames = granularity == .month ? calendar.standaloneMonthSymbols : []
        let showsYear = granularity == .month
            && Set(buckets.map { calendar.component(.year, from: $0.start) }).count > 1
        return buckets.map { bucket in
            Bar(
                start: bucket.start,
                expenseMinor: bucket.expenseMinor,
                incomeMinor: bucket.incomeMinor,
                title: title(
                    for: bucket.start, granularity: granularity, calendar: calendar,
                    monthNames: monthNames, showsYear: showsYear
                ),
                expenseText: Formatters.money(minor: bucket.expenseMinor, currency: currency),
                incomeText: Formatters.money(minor: bucket.incomeMinor, currency: currency)
            )
        }
    }

    /// The heading reads as what the bar *is*: a day, the week it spans, the
    /// month it sums. A month bar carries its year only when the chart crosses
    /// one — inside a single year "August" is unambiguous and shorter.
    private static func title(
        for start: Date,
        granularity: StatsAggregator.Granularity,
        calendar: Calendar,
        monthNames: [String],
        showsYear: Bool
    ) -> String {
        switch granularity {
        case .day:
            return Formatters.dayMonth(start)
        case .week:
            let end = calendar.date(byAdding: .day, value: 6, to: start) ?? start
            return "\(Formatters.dayMonth(start)) – \(Formatters.dayMonth(end))"
        case .month:
            let index = calendar.component(.month, from: start) - 1
            guard monthNames.indices.contains(index) else { return Formatters.dayMonth(start) }
            guard showsYear else { return monthNames[index] }
            return "\(monthNames[index]) \(calendar.component(.year, from: start))"
        }
    }

    // MARK: - Foreign currency

    /// Four counts of the same money: the cashflow drops daily-summary rows, the
    /// breakdown and the merchant ranking drop individual transactions of the
    /// kind on screen, the recurring fold drops both rules and expenses. They
    /// overlap heavily, so adding them would double-count — the largest is the
    /// honest single number, and every currency any of them met is named.
    private static func foreignNotice(_ parts: [StatsAggregator.Skipped]) -> String? {
        let codes = Set(parts.flatMap(\.currencyCodes)).sorted()
        guard !codes.isEmpty else { return nil }
        let count = parts.reduce(0) { max($0, $1.count) }
        return "\(count) \(count == 1 ? "entry" : "entries") in \(currencyList(codes)) not included"
    }

    private static func currencyList(_ codes: [String]) -> String {
        guard let last = codes.last else { return "" }
        guard codes.count > 1 else { return last }
        return "\(codes.dropLast().joined(separator: ", ")) and \(last)"
    }

    // MARK: - Insights

    /// Whether every day of the period has already happened. Mirrors the cut-off
    /// `SpendingInsights.dailyAverage` divides by — its divisor runs to
    /// `min(period end, today)`, so the two agree on the day the period ends and
    /// part ways on every day before it.
    private static func hasEnded(
        _ range: ClosedRange<Date>, now: Date, calendar: Calendar
    ) -> Bool {
        calendar.startOfDay(for: now) >= calendar.startOfDay(for: range.upperBound)
    }

    /// Only facts the period actually supports: a tile with nothing behind it
    /// is dropped rather than shown as a dash.
    private func tiles(
        from summary: SpendingInsights.Summary,
        categories: [Category],
        periodHasEnded: Bool
    ) -> [InsightTile] {
        let byId = Dictionary(first: categories)
        var result: [InsightTile] = [
            InsightTile(
                id: "daily",
                title: "Daily average",
                value: Formatters.money(minor: summary.dailyAverageMinor, currency: currency),
                // The divisor stops at today, so a period still running is
                // averaged over fewer days than it contains. Saying "every day"
                // there would name a divisor that was not used — on the 16th of
                // a 31-day month it would understate the average by half.
                caption: periodHasEnded
                    ? "Across every day of the period"
                    : "Across the days so far",
                icon: "calendar"
            )
        ]

        if let largest = summary.largest {
            result.append(InsightTile(
                id: "largest",
                title: "Largest expense",
                value: Formatters.money(minor: largest.amountMinor, currency: currency),
                caption: largest.categoryId.flatMap { byId[$0]?.name } ?? Formatters.shortDate(largest.day),
                icon: "arrow.down.right.circle"
            ))
        }

        if let day = summary.costliestDay {
            result.append(InsightTile(
                id: "costliest",
                title: "Costliest day",
                value: Formatters.money(minor: day.amountMinor, currency: currency),
                caption: Formatters.shortDate(day.day),
                icon: "flame"
            ))
        }

        if summary.weekendShare > 0 {
            result.append(InsightTile(
                id: "weekend",
                title: "Weekend share",
                value: String(format: "%.0f%%", summary.weekendShare * 100),
                caption: "Of everything spent",
                icon: "sun.max"
            ))
        }

        result.append(InsightTile(
            id: "count",
            title: "Transactions",
            value: "\(summary.transactionCount)",
            caption: nil,
            icon: "list.bullet"
        ))

        if let busiest = summary.busiestCategory, let category = byId[busiest.categoryId] {
            result.append(InsightTile(
                id: "busiest",
                title: "Most used",
                value: category.name,
                caption: "\(busiest.count) times · \(Formatters.money(minor: busiest.amountMinor, currency: currency))",
                icon: "repeat"
            ))
        }

        return result
    }

    // MARK: - Export

    /// The period on screen, as the CSV the Settings export already produces —
    /// same encoder, same columns, same duplicate-safe ids. Narrowed exactly as
    /// the screen is: exporting rows the user cannot see would be a different
    /// answer to the question the screen is currently asking.
    func prepareExport() async -> ExportPayload? {
        guard !isPreparingExport, let input = loaded else { return nil }
        isPreparingExport = true
        defer { isPreparingExport = false }

        let filter = self.filter
        return await Task.detached(priority: .userInitiated) { () -> ExportPayload? in
            let categoryById = Dictionary(
                input.categories.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }
            )
            let shown = Set(input.transactions.filter {
                filter.matches($0, categoryById: categoryById)
            }.map(\.id))
            let rows = input.recorded.filter { shown.contains($0.id) }
            guard !rows.isEmpty else { return nil }
            let export = TransactionExporter.makeCSV(
                transactions: rows, accounts: input.accounts, categories: input.categories,
                mainCurrency: input.rates.quotes.isEmpty ? nil : input.currency, rates: input.rates
            )
            let from = Self.fileSlug(input.range.lowerBound, calendar: input.calendar)
            let to = Self.fileSlug(input.range.upperBound, calendar: input.calendar)
            return ExportPayload(
                csv: export.csv,
                filename: "Rolyn-operations-\(from)_\(to)\(filter.isActive ? "-filtered" : "").csv",
                operationCount: export.operationCount
            )
        }.value
    }

    /// Built from components rather than a `DateFormatter`: a filename is not a
    /// date the user reads, and this way the screen owns no formatter of its own.
    nonisolated private static func fileSlug(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    // MARK: - Queries

    /// The comparison period is one more aggregate query and it does not depend
    /// on the current one, so it goes out alongside. Nil range means "nothing to
    /// compare against" and costs no query at all.
    private func loadSummaries(
        in range: ClosedRange<Date>?,
        accountIds: [UUID]
    ) async throws -> [DailySummary] {
        guard let range else { return [] }
        return try await deps.transactions.summaries(in: range, accountIds: accountIds)
    }

    /// The previous period's rows, for the per-category delta and for a ghost
    /// series that has to honour a filter the aggregates cannot answer. Goes out
    /// with the rest of the group; nil range still costs no query at all.
    private func loadTransactions(
        in range: ClosedRange<Date>?,
        accountIds: [UUID]
    ) async throws -> [Transaction] {
        guard let range else { return [] }
        return try await deps.transactions.inRange(range, accountIds: accountIds)
    }

    private func loadMerchants() async throws -> [Merchant] {
        guard deps.isStoreReady else { return [] }
        return try await deps.merchants.allMerchants()
    }

    private func loadBudgets(workspaceId: UUID) async throws -> [Budget] {
        guard deps.isStoreReady else { return [] }
        return try await deps.monthlyBudgets(workspaceId: workspaceId, now: deps.clock.now, settings: settings)
    }

    private static let loadFailure = "Couldn't load statistics for this period."
    /// Matches `StatsAggregator`'s own key for the row with no shop behind it.
    private static let noMerchantId = "none"
    private static let neutralColorHex: UInt32 = 0x8E8E93
    private static let merchantLimit = 30
    /// Round numbers in *major* units; the sheet scales them by the currency.
    private static let minAmountSteps = [10, 25, 50, 100, 250, 500]

    private static func delta(current: Int, previous: Int) -> Double? {
        guard previous != 0 else { return nil }
        return (Double(current) - Double(previous)) / Double(previous) * 100
    }
}

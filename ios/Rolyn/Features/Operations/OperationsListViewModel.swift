import Foundation
import Observation

@MainActor
@Observable
final class OperationsListViewModel {

    /// A category row on Statistics means one of three different things, and the
    /// drill-down has to be able to say which: the parent with everything filed
    /// under it, one subcategory, or the parent's own un-itemised spending.
    enum CategoryScope: Hashable, Sendable {
        case includingChildren
        case exact
    }

    enum Filter: Hashable, Identifiable {
        case all
        case category(UUID, scope: CategoryScope)

        var id: String {
            switch self {
            case .all: "all"
            case .category(let id, scope: .includingChildren): id.uuidString
            case .category(let id, scope: .exact): "\(id.uuidString)-exact"
            }
        }

        var categoryId: UUID? {
            switch self {
            case .all: nil
            case .category(let id, scope: _): id
            }
        }
    }

    struct Item: Identifiable, Hashable {
        let id: UUID
        var title: String
        /// "Dining · 08:12"
        var subtitle: String
        var amountText: String
        var isIncome: Bool
        var isTransfer: Bool
        var icon: String
        var colorHex: UInt32
        var imageData: Data?
    }

    struct Section: Identifiable, Hashable {
        var id: Date { day }
        var day: Date
        var title: String
        var totalText: String
        var items: [Item]
    }

    private(set) var sections: [Section] = []
    private(set) var isLoading = false
    private(set) var loadErrorText: String?
    private(set) var hasMore = true
    private(set) var isEmpty = false
    private(set) var filterOptions: [Filter] = [.all]

    /// Empty unless the screen is restricted to a period — an unrestricted list
    /// is "everything" and has no period to announce.
    private(set) var periodTitle: String = ""

    /// The day the week strip is parked on. The list only narrows to it after
    /// `selectDay` — opening Activity still pages the full history.
    private(set) var selectedDay: Date
    private(set) var dayFilterActive = false

    /// Drives the empty state: "nothing found" only reads right when something is
    /// actually narrowing the list. A period narrows it as much as a filter does.
    var isFiltered: Bool {
        !searchText.isEmpty || filter != .all || restriction != nil || reviewOnly
    }

    var emptyTitle: String {
        if dayFilterActive, searchText.isEmpty, filter == .all {
            return "Nothing on \(Formatters.dayMonth(selectedDay))"
        }
        return isFiltered ? "Nothing found" : "No operations yet"
    }

    var emptyDetail: String {
        if dayFilterActive, searchText.isEmpty, filter == .all {
            return "Tap the day again to see every operation"
        }
        return isFiltered || dayFilterActive ? "Try a different search or filter" : "Your history will appear here"
    }

    var navTitle: String {
        if reviewOnly { return "Needs review" }
        if !periodTitle.isEmpty { return periodTitle }
        guard dayFilterActive else { return "Operations" }
        let calendar = settings.periodSettings.calendar()
        if calendar.isDateInToday(selectedDay) { return "Today" }
        return Formatters.dayMonth(selectedDay)
    }

    var weekdaySymbols: [String] {
        let calendar = settings.periodSettings.calendar()
        let symbols = calendar.veryShortWeekdaySymbols
        let start = calendar.firstWeekday - 1
        return (0..<7).map { symbols[($0 + start) % symbols.count] }
    }

    func weekDays(expanded: Bool) -> [Date] {
        let calendar = settings.periodSettings.calendar()
        guard expanded else {
            let weekStart = calendar.dateInterval(of: .weekOfYear, for: selectedDay)?.start
                ?? calendar.startOfDay(for: selectedDay)
            return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: weekStart) }
        }
        // The whole month of the selected day, aligned to weeks so it reads as a
        // calendar grid (leading/trailing days spill from the neighbouring months).
        let monthStart = calendar.date(from: calendar.dateComponents([.year, .month], from: selectedDay)) ?? selectedDay
        let gridStart = calendar.dateInterval(of: .weekOfYear, for: monthStart)?.start ?? monthStart
        let daysInMonth = calendar.range(of: .day, in: .month, for: selectedDay)?.count ?? 30
        let leading = calendar.dateComponents([.day], from: gridStart, to: monthStart).day ?? 0
        let weeks = Int((Double(leading + daysInMonth) / 7.0).rounded(.up))
        return (0..<(weeks * 7)).compactMap { calendar.date(byAdding: .day, value: $0, to: gridStart) }
    }

    func isInSelectedMonth(_ day: Date) -> Bool {
        settings.periodSettings.calendar().isDate(day, equalTo: selectedDay, toGranularity: .month)
    }

    func isSelected(_ day: Date) -> Bool {
        settings.periodSettings.calendar().isDate(day, inSameDayAs: selectedDay)
    }

    func isDayEnabled(_ day: Date) -> Bool {
        guard let restriction else { return true }
        let calendar = settings.periodSettings.calendar()
        let value = calendar.startOfDay(for: day)
        return value >= calendar.startOfDay(for: restriction.lowerBound)
            && value <= calendar.startOfDay(for: restriction.upperBound)
    }

    func selectDay(_ date: Date) async {
        let day = clampDay(date)
        if dayFilterActive, settings.periodSettings.calendar().isDate(day, inSameDayAs: selectedDay) {
            dayFilterActive = false
            if restriction != nil {
                rebuildSections()
            } else {
                await reloadFromScratch()
            }
            return
        }
        await focus(on: day)
    }

    private func focus(on day: Date) async {
        selectedDay = day
        dayFilterActive = true
        if restriction != nil {
            rebuildSections()
            return
        }
        await loadDay(day)
    }

    func shiftWeek(by weeks: Int) async {
        await shift(by: weeks, unit: .weekOfYear)
    }

    func shiftMonth(by months: Int) async {
        await shift(by: months, unit: .month)
    }

    private func shift(by value: Int, unit: Calendar.Component) async {
        let calendar = settings.periodSettings.calendar()
        guard let moved = calendar.date(byAdding: unit, value: value, to: selectedDay) else {
            return
        }
        selectedDay = clampDay(moved)
        if dayFilterActive {
            await focus(on: selectedDay)
        }
    }

    var searchText: String = "" {
        didSet { if searchText != oldValue { rebuildSections() } }
    }
    var filter: Filter = .all {
        didSet { if filter != oldValue { rebuildSections() } }
    }

    var editing: Transaction?
    var selection = RowSelection()

    var order: [UUID] { sections.flatMap { $0.items.map(\.id) } }
    private var selected: [Transaction] { loaded.filter { selection.ids.contains($0.id) } }

    var selectionTitle: String { selection.ids.count == 1 ? "1 selected" : "\(selection.ids.count) selected" }

    var selectionCategoryKind: CategoryKind? {
        let kinds = Set(selected.map { transaction -> CategoryKind? in
            switch transaction.kind {
            case .expense: .expense
            case .income: .income
            case .transfer, .adjustment: nil
            }
        })
        return kinds.count == 1 ? kinds.first ?? nil : nil
    }

    var allCategories: [Category] { Array(categories.values) }

    func recategorizeSelection(_ categoryId: UUID, subcategoryId: UUID?) async -> Bool {
        let updates = selected.map { transaction in
            var updated = transaction
            updated.categoryId = categoryId
            updated.subcategoryId = subcategoryId
            updated.categorizationSource = .userTransactionOverride
            updated.categorizationConfidence = .high
            updated.needsReview = false
            return updated
        }
        guard !updates.isEmpty else { return false }
        do {
            try await deps.edits.save(updates)
            selection.clear()
            await reloadFromScratch()
            return true
        } catch {
            return false
        }
    }

    private let pageSize = 50
    private var loaded: [Transaction] = []
    private var categories: [UUID: Category] = [:]
    private var selectableCategories: [Category] = []
    private var accounts: [UUID: Account] = [:]
    private var scopeAccountIds: [UUID] = []
    private var signAnchorAccountId: UUID?
    private var merchants: [UUID: Merchant] = [:]
    private var brandLogos: [String: Data] = [:]
    /// Invalidates in-flight page/day loads when a newer selection or reload
    /// starts. A stale request may finish, but it can no longer publish rows.
    private var loadGeneration: UInt64 = 0
    private var loadingGeneration: UInt64?
    private let deps: AppDependencies
    private let settings: AppSettings
    /// A period the screen may not look outside of. Bounded by construction, so
    /// it is read in one query instead of paged.
    private let restriction: ClosedRange<Date>?
    /// The screen shows only transactions flagged for review (the Home banner's
    /// drill-in) — one query, no paging, no day/period narrowing.
    private let reviewOnly: Bool
    /// The filter the screen was opened on. Kept so its chip survives a reload
    /// even after the user has tapped "All".
    private let pinnedFilter: Filter?

    init(
        deps: AppDependencies,
        settings injectedSettings: AppSettings? = nil,
        filter: Filter = .all,
        restrictedTo restriction: ClosedRange<Date>? = nil,
        reviewOnly: Bool = false
    ) {
        let settings = injectedSettings ?? .shared
        self.deps = deps
        self.settings = settings
        self.pinnedFilter = filter.categoryId == nil ? nil : filter
        self.restriction = restriction
        self.reviewOnly = reviewOnly
        self.periodTitle = Self.makeTitle(for: restriction)
        self.filter = filter
        self.selectedDay = Self.clamp(Date(), to: restriction, settings: settings)
    }

    func start() async {
        do {
            try await deps.bootstrap()
        } catch {
            loadErrorText = "Couldn't open your operations."
            return
        }
        await reloadFromScratch()
    }

    func reloadFromScratch() async {
        loadErrorText = nil
        loadGeneration &+= 1
        let generation = loadGeneration
        loaded = []
        brandLogos.removeAll()
        // A restricted screen holds its whole period after one query, so the
        // infinite-scroll path must never fire.
        hasMore = restriction == nil && !reviewOnly
        await loadCatalogs(generation: generation)
        guard generation == loadGeneration else { return }
        guard loadErrorText == nil else {
            isEmpty = true
            return
        }
        if reviewOnly {
            await loadReview(generation: generation)
        } else if let restriction {
            await loadPeriod(restriction, generation: generation)
        } else {
            await loadNextPage(generation: generation)
        }
    }

    /// Reflects just-saved transactions without a full reload, so the scroll
    /// position holds and the rows appear where the user left off. `loaded` is a
    /// date-desc prefix of history, so a save older than the loaded window belongs
    /// to a page not yet fetched — it is left out (and shows on scroll) rather than
    /// breaking offset paging.
    func apply(saved transactions: [Transaction]) async {
        guard !transactions.isEmpty else { return }
        var inserted: [Transaction] = []
        for transaction in transactions {
            loaded.removeAll { $0.id == transaction.id }
            let withinWindow = !hasMore
                || loaded.isEmpty
                || transaction.date >= (loaded.last?.date ?? .distantPast)
            guard withinWindow else { continue }
            let index = loaded.firstIndex { $0.date < transaction.date } ?? loaded.count
            loaded.insert(transaction, at: index)
            inserted.append(transaction)
        }
        if !inserted.isEmpty { await fillBrandLogos(for: inserted) }
        rebuildFilterOptions()
        rebuildSections()
    }

    private func loadReview(generation: UInt64) async {
        guard generation == loadGeneration, deps.isStoreReady else { return }
        isLoading = true
        loadingGeneration = generation
        defer { finishLoading(generation: generation) }
        do {
            let transactions = try await deps.transactions.reviewTransactions(accountIds: scopeAccountIds)
            guard generation == loadGeneration else { return }
            loaded = transactions
        } catch {
            guard generation == loadGeneration else { return }
            loaded = []
            loadErrorText = "Couldn't load your operations."
        }
        await fillBrandLogos(for: loaded)
        guard generation == loadGeneration else { return }
        rebuildFilterOptions()
        rebuildSections()
    }

    private func loadPeriod(_ range: ClosedRange<Date>, generation: UInt64) async {
        guard generation == loadGeneration, deps.isStoreReady else { return }
        isLoading = true
        loadingGeneration = generation
        defer { finishLoading(generation: generation) }
        do {
            let transactions = try await deps.transactions.inRange(range, accountIds: scopeAccountIds)
            guard generation == loadGeneration else { return }
            loaded = transactions
        } catch {
            guard generation == loadGeneration else { return }
            loaded = []
            loadErrorText = "Couldn't load your operations."
        }
        await fillBrandLogos(for: loaded)
        guard generation == loadGeneration else { return }
        rebuildFilterOptions()
        rebuildSections()
    }

    func loadNextPage() async {
        guard !isLoading else { return }
        await loadNextPage(generation: loadGeneration)
    }

    private func loadNextPage(generation: UInt64) async {
        guard generation == loadGeneration, hasMore, deps.isStoreReady else { return }
        isLoading = true
        loadingGeneration = generation
        defer { finishLoading(generation: generation) }
        do {
            let page = try await deps.transactions.page(
                limit: pageSize,
                offset: loaded.count,
                accountIds: scopeAccountIds
            )
            guard generation == loadGeneration else { return }
            if page.count < pageSize { hasMore = false }
            loaded.append(contentsOf: page)
            await fillBrandLogos(for: page)
            guard generation == loadGeneration else { return }
            rebuildSections()
        } catch {
            guard generation == loadGeneration else { return }
            hasMore = false
            loadErrorText = "Couldn't load more operations."
        }
    }

    func loadMoreIfNeeded(currentItem: Item) async {
        guard let last = sections.last?.items.last, last.id == currentItem.id else { return }
        await loadNextPage()
    }

    func transaction(id: UUID) -> Transaction? {
        loaded.first { $0.id == id }
    }

    func account(id: UUID) -> Account? { accounts[id] }

    func title(for filter: Filter) -> String {
        switch filter {
        case .all:
            "All categories"
        case .category(let id, scope: _):
            categories[id]?.name
                ?? categories.values.first { $0.group?.id == id }?.group?.name ?? "Category"
        }
    }

    func category(for filter: Filter) -> Category? {
        filter.categoryId.flatMap { categories[$0] }
    }

    @discardableResult
    func restore(_ transactions: [Transaction]) async -> Bool {
        do {
            try await deps.edits.restore(transactions)
            await reloadFromScratch()
            return true
        } catch {
            return false
        }
    }

    private(set) var isSkippingReview = false

    /// Dismiss the review flag without changing categorization or financial data.
    func skipReview(id: UUID? = nil) async -> Bool {
        guard reviewOnly, !isSkippingReview, !scopeAccountIds.isEmpty else { return false }
        isSkippingReview = true
        defer { isSkippingReview = false }
        do {
            let pending = try await deps.transactions.reviewTransactions(accountIds: scopeAccountIds)
            let updates = pending.filter { id == nil || $0.id == id }.map { transaction in
                var updated = transaction
                updated.needsReview = false
                return updated
            }
            try await deps.edits.save(updates)
            await reloadFromScratch()
            return true
        } catch {
            loadErrorText = "Couldn't skip review. Please try again."
            return false
        }
    }

    @discardableResult
    func delete(id: UUID) async -> Bool { await delete(ids: [id]) }

    @discardableResult
    func delete(ids: Set<UUID>) async -> Bool {
        do {
            let order = order
            try await deps.edits.delete(ids)
            selection.placeCursor(after: ids, in: order)
            await reloadFromScratch()
            return true
        } catch {
            return false
        }
    }

    private func loadCatalogs(generation: UInt64) async {
        do {
            let scope = try await deps.activeScope(settings: settings)
            let allCategories = try await deps.categories.all(workspaceId: scope.workspace.id)
            let allMerchants = deps.isStoreReady
                ? try await deps.merchants.allMerchants()
                : []
            guard generation == loadGeneration else { return }
            merchants = Dictionary(first: allMerchants)
            categories = Dictionary(first: allCategories)
            selectableCategories = allCategories.filter { !$0.isSystem }
            rebuildFilterOptions()
            // The filter is either what the screen was opened on or a chip the user
            // tapped, and both are deliberate — "Uncategorized" is a real row on the
            // breakdown. The one stale case worth dropping is a category that no
            // longer exists in this workspace.
            if let id = filter.categoryId, categories[id] == nil,
               !allCategories.contains(where: { $0.group?.id == id }) { filter = .all }
            accounts = Dictionary(first: scope.accounts)
            scopeAccountIds = scope.accountIds
            signAnchorAccountId = scope.selectedAccountId
        } catch {
            guard generation == loadGeneration else { return }
            loadErrorText = "Couldn't load account and category data."
        }
    }

    /// Unrestricted, the screen holds only the pages it has scrolled through, so
    /// the chips come from the catalog — narrowing them to what is loaded would
    /// make chips pop in as the user scrolls. A restricted screen holds its whole
    /// period, so it can honestly offer only the categories that period contains.
    private func rebuildFilterOptions() {
        guard restriction != nil else {
            filterOptions = [.all]
                + selectableCategories.map { Filter.category($0.id, scope: .includingChildren) }
            return
        }
        // The ids a chip could actually satisfy: every leaf category in the period,
        // plus the parent each one rolls up into.
        var present: Set<UUID> = []
        for transaction in loaded where transaction.kind != .adjustment {
            let leaf = Self.leafCategoryId(of: transaction)
            present.insert(leaf)
            if let parentId = categories[leaf]?.parentId { present.insert(parentId) }
        }
        // "Uncategorized" is a system category and never a chip on the full list,
        // but a period that holds uncategorized rows has to be able to say so.
        var offerable = selectableCategories
        if present.contains(Category.uncategorizedId),
           let uncategorized = categories[Category.uncategorizedId] {
            offerable.append(uncategorized)
        }
        let pinnedId = pinnedFilter?.categoryId
        var options: [Filter] = [.all]
        if let pinnedFilter { options.append(pinnedFilter) }
        options += offerable
            .filter { $0.id != pinnedId && present.contains($0.id) }
            .map { Filter.category($0.id, scope: .includingChildren) }
        filterOptions = options
    }

    /// Lives here, not on `Filter`, because the roll-up needs the category tree.
    /// `StatsAggregator.breakdown` files a transaction under the *parent of its
    /// effective category*, not under the stored `categoryId` — so a parent row
    /// and the list it opens only agree if this walks the same tree. The importer
    /// writes a child id straight into `categoryId` with a nil `subcategoryId`,
    /// and that shape is where reading the stored pair would lose rows.
    private func matches(_ filter: Filter, _ transaction: Transaction) -> Bool {
        switch filter {
        case .all:
            return true
        case .category where transaction.kind == .adjustment:
            return false
        case .category(let id, scope: .exact):
            // `effectiveCategoryId` is the subcategory whenever there is one, so a
            // parent matches only the transactions that stop at it.
            return Self.leafCategoryId(of: transaction) == id
        case .category(let id, scope: .includingChildren):
            let leaf = Self.leafCategoryId(of: transaction)
            let parent = categories[leaf]?.parentId
            return leaf == id || parent == id || categories[parent ?? leaf]?.group?.id == id
        }
    }

    /// The aggregator counts a transaction with no category under "Uncategorized",
    /// so that row carries a real total — and the list it opens has to be made of
    /// the rows the total is made of. For every other id this changes nothing.
    private static func leafCategoryId(of transaction: Transaction) -> UUID {
        transaction.effectiveCategoryId ?? Category.uncategorizedId
    }

    private func rebuildSections() {
        let calendar = settings.periodSettings.calendar()
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let focusedDay = selectedDay
        let filtersToDay = dayFilterActive
        let visible = loaded.filter { tx in
            guard matches(filter, tx) else { return false }
            if filtersToDay, !calendar.isDate(tx.date, inSameDayAs: focusedDay) {
                return false
            }
            guard !query.isEmpty else { return true }
            let category = tx.effectiveCategoryId.flatMap { categories[$0] }
            let merchantName = tx.merchantId.flatMap { merchants[$0]?.canonicalName }
            let destinationName: String
            if case .transfer(let destinationId) = tx.kind {
                destinationName = accounts[destinationId]?.name ?? ""
            } else {
                destinationName = ""
            }
            let haystack = [
                tx.displayTitle(merchantName: merchantName) ?? "",
                tx.kind == .adjustment ? "Balance adjustment" : "",
                tx.comment, tx.originalMerchantName ?? "", category?.name ?? "",
                accounts[tx.accountId]?.name ?? "", destinationName,
            ]
                .joined(separator: " ")
                .lowercased()
            return haystack.contains(query)
        }

        var grouped: [Date: [Transaction]] = [:]
        for tx in visible {
            grouped[calendar.startOfDay(for: tx.date), default: []].append(tx)
        }
        sections = grouped
            .map { day, transactions in
                Section(
                    day: day,
                    title: Formatters.dayMonthFull(day),
                    totalText: totalText(for: transactions),
                    items: transactions.map { makeItem($0, calendar: calendar) }
                )
            }
            .sorted { $0.day > $1.day }
        isEmpty = visible.isEmpty
        selection.keep(order)
    }

    private func makeItem(_ tx: Transaction, calendar: Calendar) -> Item {
        let rootCategory = tx.categoryId.flatMap { categories[$0] }
        let subcategory = tx.subcategoryId.flatMap { categories[$0] }
        let category = subcategory ?? rootCategory
        let isIncome: Bool
        if case .income = tx.kind { isIncome = true } else { isIncome = false }
        let isTransfer: Bool
        if case .transfer = tx.kind { isTransfer = true } else { isTransfer = false }

        let amount: String = switch tx.kind {
        case .expense:
            Formatters.money(minor: -tx.money.magnitudeMinor, currency: tx.money.currency)
        case .income:
            Formatters.money(minor: tx.money.magnitudeMinor, currency: tx.money.currency, forceSign: true)
        case .transfer(let destinationId):
            if signAnchorAccountId == destinationId {
                Formatters.money(
                    minor: tx.arrivingMoney.magnitudeMinor, currency: tx.arrivingMoney.currency, forceSign: true
                )
            } else if signAnchorAccountId == tx.accountId {
                Formatters.money(minor: -tx.money.magnitudeMinor, currency: tx.money.currency)
            } else {
                Formatters.money(minor: tx.money.magnitudeMinor, currency: tx.money.currency)
            }
        case .adjustment:
            Formatters.money(minor: tx.money.amountMinor, currency: tx.money.currency, forceSign: true)
        }

        let title: String
        let subtitle: String
        let icon: String
        let colorHex: UInt32
        let imageData: Data?
        if case .transfer(let destinationId) = tx.kind {
            let source = accounts[tx.accountId]?.name ?? "Account"
            let destination = accounts[destinationId]?.name ?? "Account"
            title = tx.displayTitle() ?? "Transfer"
            subtitle = "\(source) → \(destination)"
            icon = "arrow.left.arrow.right"
            colorHex = 0x2FB8B0
            imageData = nil
        } else if tx.kind == .adjustment {
            title = tx.displayTitle() ?? "Adjustment"
            subtitle = accounts[tx.accountId]?.name ?? ""
            icon = "plusminus"
            colorHex = 0x8E8E93
            imageData = nil
        } else {
            let categoryName: String = if let rootCategory, let subcategory {
                "\(rootCategory.name) · \(subcategory.name)"
            } else {
                category?.name ?? "Uncategorized"
            }
            let canonicalMerchant = tx.merchantId.flatMap { merchants[$0]?.canonicalName }
            if let name = tx.displayTitle(merchantName: canonicalMerchant) {
                title = name
                subtitle = categoryName
            } else if let rootCategory, let subcategory {
                title = subcategory.name
                subtitle = rootCategory.name
            } else {
                title = categoryName
                subtitle = accounts[tx.accountId]?.name ?? ""
            }
            icon = category?.operationIcon ?? "circle.dashed"
            colorHex = category?.colorHex ?? 0x8E8E93
            let query = BrandDomainGuesser.logoQuery(for: tx.merchantId.flatMap { merchants[$0]?.canonicalName })
                ?? BrandDomainGuesser.logoQuery(for: tx.originalMerchantName)
                ?? BrandDomainGuesser.logoQuery(for: tx.comment)
            imageData = query.flatMap { BundledBrandLogos.data(for: $0) } ?? category?.imageData ?? query.flatMap { brandLogos[$0] }
        }

        return Item(
            id: tx.id,
            title: title,
            subtitle: subtitle,
            amountText: amount,
            isIncome: isIncome,
            isTransfer: isTransfer,
            icon: icon,
            colorHex: colorHex,
            imageData: imageData
        )
    }

    private func totalText(for transactions: [Transaction]) -> String {
        guard let first = transactions.first else { return "" }
        let currency = signAnchorAccountId.flatMap { accounts[$0]?.currency } ?? first.money.currency
        var total = 0
        for tx in transactions {
            if case .transfer(let destinationId) = tx.kind, signAnchorAccountId == destinationId {
                if tx.arrivingMoney.currency == currency {
                    total = Money.saturatedAdd(total, tx.arrivingMoney.magnitudeMinor)
                }
                continue
            }
            guard tx.money.currency == currency else { continue }
            switch tx.kind {
            case .expense:
                total = Money.saturatedSubtract(total, tx.money.magnitudeMinor)
            case .income:
                total = Money.saturatedAdd(total, tx.money.magnitudeMinor)
            case .transfer:
                if signAnchorAccountId == tx.accountId {
                    total = Money.saturatedSubtract(total, tx.money.magnitudeMinor)
                }
            case .adjustment:
                break
            }
        }
        return Formatters.money(minor: total, currency: currency)
    }

    private func fillBrandLogos(for transactions: [Transaction]) async {
        let logos = deps.logoProvider()
        var queries = Set<String>()
        for tx in transactions {
            switch tx.kind {
            case .transfer, .adjustment: continue
            case .expense, .income: break
            }
            let category = tx.effectiveCategoryId.flatMap { categories[$0] }
            if category?.imageData != nil { continue }
            if let query = BrandDomainGuesser.logoQuery(for: tx.merchantId.flatMap { merchants[$0]?.canonicalName })
                ?? BrandDomainGuesser.logoQuery(for: tx.originalMerchantName)
                ?? BrandDomainGuesser.logoQuery(for: tx.comment),
               brandLogos[query] == nil {
                queries.insert(query)
            }
        }
        guard !queries.isEmpty else { return }
        await withTaskGroup(of: (String, Data?).self) { group in
            for query in queries {
                group.addTask { (query, await logos.logo(forBrand: query)) }
            }
            for await (query, data) in group {
                if let data { brandLogos[query] = data }
            }
        }
    }

    private func loadDay(_ day: Date) async {
        guard deps.isStoreReady else { return }
        loadGeneration &+= 1
        let generation = loadGeneration
        let calendar = settings.periodSettings.calendar()
        guard let next = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: day)) else {
            return
        }
        isLoading = true
        loadingGeneration = generation
        defer { finishLoading(generation: generation) }
        hasMore = false
        do {
            let transactions = try await deps.transactions.inRange(
                calendar.startOfDay(for: day)...next.addingTimeInterval(-1),
                accountIds: scopeAccountIds
            )
            guard generation == loadGeneration else { return }
            loaded = transactions
        } catch {
            guard generation == loadGeneration else { return }
            loaded = []
            loadErrorText = "Couldn't load operations for this day."
        }
        await fillBrandLogos(for: loaded)
        guard generation == loadGeneration else { return }
        rebuildFilterOptions()
        rebuildSections()
    }

    private func finishLoading(generation: UInt64) {
        guard loadingGeneration == generation else { return }
        loadingGeneration = nil
        isLoading = false
    }

    private func clampDay(_ date: Date) -> Date {
        Self.clamp(date, to: restriction, settings: settings)
    }

    private static func clamp(
        _ date: Date,
        to restriction: ClosedRange<Date>?,
        settings: AppSettings
    ) -> Date {
        let calendar = settings.periodSettings.calendar()
        let day = calendar.startOfDay(for: date)
        guard let restriction else { return day }
        let lower = calendar.startOfDay(for: restriction.lowerBound)
        let upper = calendar.startOfDay(for: restriction.upperBound)
        return min(max(day, lower), upper)
    }

    /// A whole month names itself; anything else has to spell out its days, or a
    /// single week would read "AUGUST 2026" and claim four times what it shows.
    private static func makeTitle(for range: ClosedRange<Date>?) -> String {
        guard let range else { return "" }
        let calendar = Calendar.current
        if let month = calendar.dateInterval(of: .month, for: range.lowerBound),
           calendar.startOfDay(for: range.lowerBound) == month.start,
           range.upperBound < month.end,
           calendar.startOfDay(for: range.upperBound)
            == calendar.startOfDay(for: month.end.addingTimeInterval(-1)) {
            return monthFormatter.string(from: range.lowerBound)
        }
        let start = dayFormatter.string(from: range.lowerBound)
        let end = dayFormatter.string(from: range.upperBound)
        return start == end ? start : "\(start) – \(end)"
    }

    var calendarMonthTitle: String {
        Self.monthFormatter.string(from: selectedDay)
    }

    private static let monthFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.dateFormat = "LLLL yyyy"
        return formatter
    }()

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.dateFormat = "d MMM yyyy"
        return formatter
    }()

}

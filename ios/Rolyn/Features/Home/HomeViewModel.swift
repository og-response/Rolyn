import Foundation
import Observation
import os
import WidgetKit

@MainActor
@Observable
final class HomeViewModel {

    // MARK: - Nested view models

    struct OperationRow: Identifiable, Hashable {
        let id: UUID
        var title: String
        var subtitle: String
        var amountText: String
        var isIncome: Bool
        var isTransfer: Bool
        var iconSymbol: String
        var iconColorHex: UInt32
        var imageData: Data?
    }

    struct OperationDay: Identifiable, Hashable {
        let day: Date
        var title: String
        var totalText: String
        var rows: [OperationRow]

        var id: Date { day }
    }

    struct NextPayment: Hashable {
        var title: String
        var amountText: String
        var dateText: String
        var laterText: String
        var iconSymbol: String
        var iconColorHex: UInt32
        var imageData: Data?
    }

    // MARK: - Published state

    private(set) var accounts: [Account] = []
    private(set) var selectedAccountId: UUID?
    private(set) var workspace: Workspace?
    private(set) var workspaces: [Workspace] = []
    private(set) var showsAllAccounts: Bool
    var selectedAccount: Account? { accounts.first { $0.id == selectedAccountId } }
    var selectedAccountName: String { selectedAccount?.name ?? "Account" }
    var workspaceName: String { workspace?.name ?? Workspace.defaultName }
    private(set) var reviewCount: Int = 0
    private(set) var reviewTotalText: String = ""
    private(set) var operationDays: [OperationDay] = []
    private(set) var freeToSpend: FreeToSpendCard?
    private(set) var nextPayment: NextPayment?
    private(set) var isLoaded = false
    private(set) var loadErrorText: String?
    private(set) var budgetRings: [BudgetRing] = []

    let balance = HomeBalanceModel()
    let forecast: HomeForecastModel

    // MARK: - Nested view models (budgets, routing)

    struct BudgetRing: Identifiable, Hashable {
        let id: UUID
        var name: String
        var icon: String
        var colorHex: UInt32
        var imageData: Data?
        var ratio: Double
        var percentText: String
        var leftText: String
        var isOver: Bool
        var overshoot: Double
    }

    enum Route: Identifiable, Hashable {
        case addTransaction
        case scanReceipt
        case voiceReview(ParsedVoiceTransaction)
        case voiceMulti([ParsedVoiceTransaction])
        case editTransaction(Transaction)
        case statistics
        case insights
        case allOperations
        case reviewOperations
        case subscriptions
        case plan
        case ask
        case askVoice
        case goals
        case quickExpenses
        case budgets
        case settings

        var isEditor: Bool {
            switch self {
            case .addTransaction, .scanReceipt, .voiceReview, .voiceMulti, .editTransaction: true
            default: false
            }
        }

        var id: String {
            switch self {
            case .addTransaction: "add"
            case .scanReceipt: "scan"
            case .voiceReview: "voice-review"
            case .voiceMulti: "voice-multi"
            case .editTransaction(let tx): "edit-\(tx.id)"
            case .statistics: "stats"
            case .insights: "insights"
            case .allOperations: "all"
            case .reviewOperations: "review"
            case .subscriptions: "subscriptions"
            case .plan: "plan"
            case .ask: "ask"
            case .askVoice: "ask-voice"
            case .goals: "goals"
            case .quickExpenses: "quick-expenses"
            case .budgets: "budgets"
            case .settings: "settings"
            }
        }
    }

    var route: Route?
    var showSettings = false

    private var recentTransactions: [Transaction] = []

    // MARK: - Transaction restore & delete

    func transaction(id: UUID) -> Transaction? {
        recentTransactions.first { $0.id == id }
    }

    @discardableResult
    func restore(_ transaction: Transaction) async -> Bool {
        do {
            try await deps.edits.restore([transaction])
            await refresh()
            return true
        } catch {
            return false
        }
    }

    @discardableResult
    func deleteTransaction(id: UUID) async -> Bool {
        guard recentTransactions.contains(where: { $0.id == id }) else { return false }
        do {
            try await deps.edits.delete([id])
            await refresh()
            return true
        } catch {
            return false
        }
    }

    // MARK: - Dependencies & task handles

    private let deps: AppDependencies
    private let settings: AppSettings
    let logos: any LogoProvider
    private let chartDays = 30
    private var budgetsTask: Task<Void, Never>?
    private var quickDrainTask: Task<Void, Never>?
    /// Only the newest refresh may publish. Swift main-actor methods are
    /// reentrant at every await, so actor isolation alone is not latest-wins.
    private var refreshGeneration: UInt64 = 0

    // Prepared for the home-screen widget; never read by `body`. Today's slice
    // is filled in `refresh()` where the daily summaries are already in hand;
    // the budget slice lands later, once `startBudgets` has its figures.
    private var widgetTodaySpentText = ""
    private var widgetTodayCaption = ""
    private var widgetTodayOverPace = false
    private var widgetBudgetSlice: WidgetSnapshot.BudgetSlice?
    private var widgetGoals: [WidgetSnapshot.GoalSlice]?
    private var widgetTemplates: [QuickTemplateTile]?
    private var widgetComparison: WidgetSnapshot.ComparisonSlice?
    private var widgetQuickCategories: [QuickCategory] = []
    private var widgetQuickCurrencySymbol = ""
    private var widgetQuickCurrencyCode = ""
    private var widgetQuickCurrencyExponent = 2
    private var widgetQuickWorkspaceId: UUID?
    private var widgetQuickAccountId: UUID?

    private static let log = Logger(subsystem: "com.ostinos.rolyn", category: "home")

    // MARK: - Loading

    init(deps: AppDependencies, settings injectedSettings: AppSettings? = nil) {
        let settings = injectedSettings ?? .shared
        self.deps = deps
        self.settings = settings
        self.logos = deps.logoProvider(settings: settings)
        self.showsAllAccounts = settings.homeShowsAllAccounts
        self.forecast = HomeForecastModel(deps: deps, settings: settings)
    }

    func start() async {
        applySnapshot()
        do {
            try await deps.bootstrap()
            await refresh()
            LaunchMetrics.mark("home data ready")
        } catch {
            loadErrorText = "Couldn't load your finances."
        }
    }

    func refresh() async {
        guard deps.isStoreReady else { return }
        loadErrorText = nil
        refreshGeneration &+= 1
        let generation = refreshGeneration
        budgetsTask?.cancel()
        forecast.cancel()
        await drainQuickExpenses()
        guard generation == refreshGeneration else { return }
        do {
            let now = deps.clock.now
            async let scopeRequest = deps.activeScope(settings: settings)
            async let rulesRequest = deps.recurringRules.all()
            let (scope, rules) = try await (scopeRequest, rulesRequest)
            guard generation == refreshGeneration else { return }
            // Balances wait for the scope on purpose: asking for this
            // workspace's accounts keeps the fold proportional to them instead
            // of to every row in the database.
            let balances = try await deps.transactions.balancesByAccount(
                accountIds: scope.accounts.map(\.id)
            )
            let allWorkspaces = scope.allWorkspaces
            let categories = try await deps.categories.all(workspaceId: scope.workspace.id)
            let accounts = scope.accounts
            let selectedId = scope.selectedAccountId ?? scope.anchorAccount?.id
            guard generation == refreshGeneration else { return }

            guard let selectedAccount = scope.anchorAccount else {
                deps.primeTransactionEntryData(
                    workspaceId: scope.workspace.id,
                    accounts: accounts,
                    categories: categories
                )
                self.accounts = accounts
                self.workspace = scope.workspace
                self.workspaces = allWorkspaces
                selectedAccountId = selectedId
                balance.clearCards()
                operationDays = []
                freeToSpend = nil
                nextPayment = nil
                budgetRings = []
                isLoaded = true
                return
            }
            let scopeAccountIds = scope.accountIds

            let calendar = Calendar.current
            let rangeStart = calendar.startOfDay(
                for: calendar.date(byAdding: .day, value: -(chartDays - 1), to: now) ?? now
            )
            // Every card in the pager, not just the open one: the rows carry
            // their own `accountId`, so the wide query costs one fetch and the
            // swipe costs none.
            async let summariesRequest = deps.transactions.summaries(
                in: rangeStart...now,
                accountIds: accounts.map(\.id)
            )
            async let reviewRequest = deps.transactions.reviewSummary(accountIds: scopeAccountIds)
            async let recentRequest = deps.transactions.recent(
                limit: RecentOperationDays.fetchLimit,
                accountIds: scopeAccountIds
            )
            let rates = deps.totalRates(settings: settings)
            let countedAccounts = HomeBalanceModel.countedAccounts(accounts, rates: rates)
            async let incomeRequest = deps.transactions.summaries(
                in: Self.incomeHistoryStart(now: now, calendar: calendar)...now,
                accountIds: countedAccounts.map(\.id)
            )
            async let subscriptionsRequest = deps.subscriptions.subscriptionItems(workspaceId: scope.workspace.id)
            let (summaries, review, recent) = try await (
                summariesRequest,
                reviewRequest,
                recentRequest
            )
            let (incomeHistory, subscriptions) = try await (incomeRequest, subscriptionsRequest)
            guard generation == refreshGeneration else { return }

            deps.primeTransactionEntryData(
                workspaceId: scope.workspace.id,
                accounts: accounts,
                categories: categories
            )
            self.accounts = accounts
            self.workspace = scope.workspace
            self.workspaces = allWorkspaces
            selectedAccountId = selectedId

            let primary = selectedAccount.currency
            let accountMinor = balances[selectedAccount.id] ?? selectedAccount.initialBalance.amountMinor

            // Today's spend and how it sits against the ~month average — the
            // Today widget's two lines. Reuses the summaries already fetched;
            // scoped to the focused card and its currency so the sum is coherent.
            let scopeIds: Set<UUID> = showsAllAccounts ? Set(accounts.map(\.id)) : [selectedAccount.id]
            let scopedSummaries = rates.converted(
                summaries.filter { scopeIds.contains($0.accountId) }, to: primary, calendar: calendar
            ).filter { $0.currency == primary }
            let todayStart = calendar.startOfDay(for: now)
            let todaySpentMinor = scopedSummaries
                .filter { calendar.isDate($0.day, inSameDayAs: todayStart) }
                .reduce(0) { $0 + $1.expenseMinor }
            let averageDailyMinor = scopedSummaries.reduce(0) { $0 + $1.expenseMinor } / max(1, chartDays)
            let pace = DailyPace.classify(todayMinor: todaySpentMinor, averageMinor: averageDailyMinor)
            widgetTodaySpentText = Formatters.money(minor: todaySpentMinor, currency: primary)
            widgetTodayCaption = Self.paceCaption(pace)
            widgetTodayOverPace = pace.overPace

            balance.rebuild(
                accounts: accounts,
                balances: balances,
                summaries: summaries,
                days: chartDays,
                endingAt: now,
                workspaceName: workspace?.name ?? Workspace.defaultName,
                calendar: calendar,
                focusedCardId: focusedCardId,
                rates: rates
            )

            reviewCount = review.count
            reviewTotalText = review.totalsByCurrency
                .map { code, minor in
                    Formatters.money(minor: minor, currency: CurrencyCatalog.currency(code: code))
                }
                .joined(separator: " · ")

            recentTransactions = recent
            let merchants = Dictionary(first: try await deps.merchants.allMerchants())
            let categoryById = Dictionary(first: categories)
            let accountById = Dictionary(first: accounts)
            let plan = Self.freeToSpendPlan(
                accounts: countedAccounts,
                currency: HomeBalanceModel.totalCurrency(accounts),
                balances: balances,
                rules: rules,
                subscriptions: subscriptions,
                summaries: incomeHistory,
                periodSettings: settings.periodSettings,
                rates: rates,
                now: now,
                calendar: calendar
            )
            let nextRule = plan?.nextPayment.flatMap { next in rules.first { $0.id == next.chargeId } }
            let nextSubscription = plan?.nextPayment.flatMap { next in
                subscriptions.first { $0.id == next.chargeId }
            }
            let brandLogos = await Self.brandLogos(
                for: recent,
                paymentName: nextRule?.name ?? nextSubscription?.name,
                categories: categoryById,
                merchants: merchants,
                logos: logos
            )
            guard generation == refreshGeneration else { return }
            operationDays = RecentOperationDays.group(recent, calendar: calendar).compactMap { transactions in
                guard let first = transactions.first else { return nil }
                let net = RecentOperationDays.netMinor(
                    on: first.date,
                    summaries: scopedSummaries,
                    currency: primary,
                    calendar: calendar
                )
                return OperationDay(
                    day: calendar.startOfDay(for: first.date),
                    title: HomeCopy.dayTitle(first.date, now: now, calendar: calendar),
                    totalText: net.map { Formatters.money(minor: $0, currency: primary, forceSign: true) } ?? "",
                    rows: transactions.map { transaction in
                        operationRow(
                            transaction,
                            categoryById: categoryById,
                            accountById: accountById,
                            merchants: merchants,
                            brandLogos: brandLogos,
                            relativeTo: scope.selectedAccountId
                        )
                    }
                )
            }
            freeToSpend = plan.flatMap { plan in
                guard let currency = HomeBalanceModel.totalCurrency(accounts),
                      let total = balance.cards.first(where: { $0.accountId == nil })
                else { return nil }
                return FreeToSpendCard(
                    plan: plan,
                    balancePoints: total.points,
                    periodStart: StatsPeriod.thisMonth.range(now: now, settings: settings.periodSettings).lowerBound,
                    currency: currency,
                    calendar: calendar
                )
            }
            nextPayment = plan.flatMap { plan in
                guard let next = plan.nextPayment,
                      let name = nextRule?.name ?? nextSubscription?.name,
                      let price = nextRule?.money ?? nextSubscription?.amount
                else { return nil }
                let category = nextRule?.categoryId.flatMap { categoryById[$0] }
                let query = BrandDomainGuesser.logoQuery(for: name)
                return NextPayment(
                    title: name,
                    amountText: Formatters.money(minor: -price.magnitudeMinor, currency: price.currency),
                    dateText: HomeCopy.dueText(next.date, now: now, calendar: calendar),
                    laterText: HomeCopy.laterPayments(plan),
                    iconSymbol: category?.icon ?? "arrow.2.squarepath",
                    iconColorHex: category?.colorHex ?? nextSubscription?.colorHex ?? 0x8E8E93,
                    imageData: nextSubscription?.logoData
                        ?? category?.imageData
                        ?? query.flatMap { brandLogos[$0] }
                )
            }

            isLoaded = true

            // This month's spend vs last month's — the comparison widget. A
            // dedicated two-month fetch keeps it off the 30-day chart window.
            let periodSettings = settings.periodSettings
            let thisMonthStart = StatsPeriod.thisMonth.range(now: now, settings: periodSettings).lowerBound
            let lastMonthStart = StatsPeriod.lastMonth.range(now: now, settings: periodSettings).lowerBound
            let comparisonSummaries = try await deps.transactions.summaries(
                in: lastMonthStart...now,
                accountIds: Array(scopeIds)
            )
            guard generation == refreshGeneration else { return }
            let thisMonthDay = calendar.startOfDay(for: thisMonthStart)
            var thisMonthSpent = 0
            var lastMonthSpent = 0
            for summary in rates.converted(comparisonSummaries, to: primary, calendar: calendar)
            where summary.currency == primary {
                if summary.day >= thisMonthDay { thisMonthSpent += summary.expenseMinor }
                else { lastMonthSpent += summary.expenseMinor }
            }
            widgetComparison = Self.comparisonSlice(
                thisMinor: thisMonthSpent,
                lastMinor: lastMonthSpent,
                currency: primary
            )

            // Quick Log keypad: the categories the user actually spends on, in the
            // order Settings asks for. The tap picks the category, the keypad the amount.
            let quickOrder = settings.quickLogCategories
            let quickTransactions = switch quickOrder {
            case .recent:
                try await deps.transactions.recent(limit: 60, accountIds: Array(scopeIds))
            case .frequent:
                try await deps.transactions.inRange(
                    StatsPeriod.thisMonth.range(now: now, settings: periodSettings),
                    accountIds: Array(scopeIds)
                )
            }
            guard generation == refreshGeneration else { return }
            widgetQuickCategories = Self.quickCategories(
                from: quickTransactions,
                categoryById: categoryById,
                currency: primary,
                order: quickOrder
            )
            widgetQuickCurrencySymbol = CurrencyCatalog.symbol(for: primary)
            widgetQuickCurrencyCode = primary.code
            widgetQuickCurrencyExponent = primary.minorUnitExponent
            widgetQuickWorkspaceId = scope.workspace.id
            widgetQuickAccountId = selectedAccount.id
            let templates = try await deps.quickTemplates.quickTemplates(workspaceId: scope.workspace.id)
            guard generation == refreshGeneration else { return }
            widgetTemplates = Self.templateTiles(templates, accounts: scope.accounts, categoryById: categoryById)

            saveSnapshot()

            startBudgets(
                categories: categories,
                workspaceId: scope.workspace.id,
                accountIds: scope.accounts.map(\.id),
                now: now,
                generation: generation
            )

            forecast.reload(
                currentBalanceMinor: accountMinor,
                scope: HomeForecastModel.Scope(
                    accountId: selectedAccount.id,
                    currency: primary,
                    workspaceId: scope.workspace.id,
                    showsAllAccounts: showsAllAccounts,
                    accountName: selectedAccount.name,
                    initialBalanceMinor: selectedAccount.initialBalance.amountMinor
                ),
                categories: categories,
                now: now
            )
            let paymentCurrencies = Self.paymentCurrencies(accounts: accounts, rules: rules, subscriptions: subscriptions)
            Task { [deps] in await deps.refreshExchangeRates(for: accounts, including: paymentCurrencies) }
        } catch {
            guard generation == refreshGeneration else { return }
            loadErrorText = "Couldn't refresh your finances. \(error.localizedDescription)"
            Self.log.error("home refresh failed: \(String(describing: error), privacy: .public)")
        }
    }

    // MARK: - Budgets

    private func startBudgets(
        categories: [Category],
        workspaceId: UUID,
        accountIds: [UUID],
        now: Date,
        generation: UInt64
    ) {
        budgetsTask?.cancel()
        budgetsTask = Task { [weak self] in
            guard let self, deps.isStoreReady else { return }
            do {
                let goals = try await deps.goals.goals(workspaceId: workspaceId)
                guard generation == refreshGeneration else { return }
                widgetGoals = Self.goalSlices(goals)
                let budgets = try await deps.monthlyBudgets(workspaceId: workspaceId, now: now, settings: settings)
                guard generation == refreshGeneration else { return }
                guard !budgets.isEmpty else {
                    budgetRings = []
                    widgetBudgetSlice = nil
                    saveSnapshot()
                    return
                }
                let periodSettings = settings.periodSettings
                let range = StatsPeriod.thisMonth.range(now: now, settings: periodSettings)
                let transactions = try await deps.transactions.inRange(range, accountIds: accountIds)
                guard !Task.isCancelled, generation == refreshGeneration else { return }

                // Same reason as the forecast: a pure fold over a month of
                // transactions has no business holding the main actor.
                let calendar = periodSettings.calendar()
                let rates = deps.totalRates(settings: settings)
                let progress = await Task.detached(priority: .utility) {
                    BudgetEngine.progress(
                        budgets: budgets,
                        transactions: transactions,
                        categories: categories,
                        range: range,
                        now: now,
                        calendar: calendar,
                        rates: rates
                    )
                }.value
                guard !Task.isCancelled, generation == refreshGeneration else { return }
                budgetRings = Self.rings(from: progress, categories: categories)

                let summary = BudgetEngine.summary(progress)
                let daysLeft = max(0, calendar.dateComponents(
                    [.day],
                    from: calendar.startOfDay(for: now),
                    to: calendar.startOfDay(for: range.upperBound)
                ).day ?? 0)
                widgetBudgetSlice = summary.limitMinor > 0
                    ? Self.budgetSlice(summary: summary, currency: budgets[0].limit.currency, daysLeft: daysLeft)
                    : nil
                saveSnapshot()
            } catch {
                guard generation == refreshGeneration else { return }
                budgetRings = []
            }
        }
    }

    static func templateTiles(
        _ templates: [QuickTemplate], accounts: [Account], categoryById: [UUID: Category]
    ) -> [QuickTemplateTile]? {
        let known = Set(accounts.map(\.id))
        let tiles = templates.filter { known.contains($0.accountId) }.prefix(QuickTemplate.limit).map { template in
            let category = categoryById[template.effectiveCategoryId] ?? categoryById[template.categoryId]
            return QuickTemplateTile(
                id: template.id,
                name: template.name.isEmpty ? category?.name ?? "Expense" : template.name,
                icon: category?.icon ?? "questionmark",
                colorHex: category?.colorHex ?? 0x8E8E93,
                amountText: Formatters.money(minor: template.money.amountMinor, currency: template.money.currency),
                amountMinor: template.money.amountMinor,
                currencyCode: template.money.currency.code,
                currencyExponent: template.money.currency.minorUnitExponent,
                workspaceId: template.workspaceId, accountId: template.accountId,
                categoryId: template.categoryId, subcategoryId: template.subcategoryId
            )
        }
        return tiles.isEmpty ? nil : Array(tiles)
    }

    private static func goalSlices(_ goals: [SavingsGoal]) -> [WidgetSnapshot.GoalSlice]? {
        let active = goals.filter { !$0.isReached }
        guard !active.isEmpty else { return nil }
        return active.prefix(3).map { goal in
            WidgetSnapshot.GoalSlice(
                id: goal.id, name: goal.name, icon: goal.icon, colorHex: goal.colorHex, ratio: goal.ratio,
                percentText: percent(goal.ratio),
                savedText: "\(Formatters.money(minor: goal.savedMinor, currency: goal.target.currency))"
                    + " of \(Formatters.money(minor: goal.target.amountMinor, currency: goal.target.currency))"
            )
        }
    }

    private static func rings(
        from progress: [BudgetEngine.Progress],
        categories: [Category]
    ) -> [BudgetRing] {
        let targets = BudgetTarget.index(categories)
        return progress.compactMap { item -> BudgetRing? in
            guard let target = targets[item.budget.categoryId] else { return nil }
            return BudgetRing(
                id: item.id,
                name: target.name,
                icon: target.icon,
                colorHex: target.colorHex,
                imageData: target.imageData,
                ratio: min(1, max(0, item.ratio)),
                percentText: percent(item.ratio),
                leftText: Formatters.wholeMoney(minor: item.remainingMinor, currency: item.budget.limit.currency),
                isOver: item.remainingMinor < 0,
                overshoot: item.overshootRatio
            )
        }
    }

    private static func percent(_ ratio: Double) -> String {
        "\(Money.saturatedInt((ratio * 100).rounded()))%"
    }

    static func quickCategories(
        from transactions: [Transaction],
        categoryById: [UUID: Category],
        currency: Currency,
        order: AppSettings.QuickLogCategories,
        limit: Int = 5
    ) -> [QuickCategory] {
        let expenses = transactions.filter { tx in
            guard case .expense = tx.kind, tx.money.currency == currency,
                  let categoryId = tx.effectiveCategoryId else { return false }
            return categoryById[categoryId] != nil
        }
        let ids: [UUID]
        switch order {
        case .recent:
            var seen = Set<UUID>()
            ids = expenses
                .sorted { $0.date > $1.date }
                .compactMap(\.effectiveCategoryId)
                .filter { seen.insert($0).inserted }
        case .frequent:
            var countByCategory: [UUID: Int] = [:]
            for categoryId in expenses.compactMap(\.effectiveCategoryId) {
                countByCategory[categoryId, default: 0] += 1
            }
            ids = countByCategory
                .sorted { lhs, rhs in
                    // Stable secondary key so equal-count categories don't reshuffle
                    // between refreshes (the widget's quick-log row would jump).
                    lhs.value != rhs.value
                        ? lhs.value > rhs.value
                        : lhs.key.uuidString < rhs.key.uuidString
                }
                .map(\.key)
        }
        return ids.prefix(limit).compactMap { id in
            categoryById[id].map {
                QuickCategory(id: $0.id, name: $0.name, iconSymbol: $0.icon, colorHex: $0.colorHex)
            }
        }
    }

    /// Commits any expenses the Quick Log widget queued while the app was away.
    /// Runs before the rest of `refresh()` so the numbers below already include
    /// them. Cheap no-op when the queue is empty (the common case).
    // MARK: - Quick expense drain

    private func drainQuickExpenses() async {
        if let quickDrainTask {
            await quickDrainTask.value
            return
        }
        let task = Task<Void, Never> { [weak self] in
            guard let self else { return }
            await self.performQuickExpenseDrain()
        }
        quickDrainTask = task
        await task.value
        quickDrainTask = nil
    }

    private func performQuickExpenseDrain() async {
        guard deps.beginQuickImport() else { return }
        defer { deps.endQuickImport() }
        let pending = QuickExpenseQueue.load()
        guard !pending.isEmpty else { return }
        do {
            let scope = try await deps.activeScope(settings: settings)
            let allAccounts = try await deps.accounts.all(workspaceId: nil)
            for item in pending {
                let migration = deps.sharing?.descriptors.first {
                    item.workspaceId != nil && $0.sourceID == item.workspaceId && $0.ready && !$0.revoked
                }
                let workspaceID = migration?.id ?? item.workspaceId
                let accountID = item.accountId.map { id in
                    migration.map { SharedIdentity.uuid("\($0.id):\(id)") } ?? id
                }
                func migrated(_ category: UUID) -> UUID {
                    guard let migration, category != Category.uncategorizedId else { return category }
                    return SharedIdentity.uuid("\(migration.id):\(category)")
                }
                let account: Account?
                if let accountId = accountID {
                    account = allAccounts.first {
                        $0.id == accountId
                            && (workspaceID == nil || $0.workspaceId == workspaceID)
                    }
                } else if let workspaceId = workspaceID {
                    let workspaceAccounts = allAccounts.filter { $0.workspaceId == workspaceId }
                    account = workspaceAccounts.first(where: \.isMain) ?? workspaceAccounts.first
                } else {
                    // Backward compatibility for v1 queue entries that did not
                    // capture a destination in the widget snapshot.
                    account = scope.anchorAccount
                }
                guard let account else {
                    Self.log.error("quick expense target account no longer exists")
                    continue
                }
                let currency: Currency
                if let code = item.currencyCode, let exponent = item.currencyExponent {
                    currency = Currency(
                        code: code,
                        minorUnitExponent: max(0, min(3, exponent))
                    )
                } else {
                    currency = account.currency
                }
                let tx = Transaction(
                    id: item.id,
                    money: Money(amountMinor: item.amountMinor, currency: currency),
                    kind: .expense,
                    date: item.at,
                    accountId: account.id,
                    categoryId: migrated(item.categoryId),
                    subcategoryId: item.subcategoryId.map(migrated),
                    categorizationSource: .userTransactionOverride,
                    categorizationConfidence: .high,
                    comment: item.comment ?? "",
                    needsReview: item.comment == nil,
                    recurringRuleId: nil
                )
                try await deps.transactions.save(tx)
                QuickExpenseQueue.acknowledge(ids: [item.id])
            }
        } catch {
            Self.log.error("quick expense drain failed: \(String(describing: error))")
        }
    }

    private static func comparisonSlice(
        thisMinor: Int,
        lastMinor: Int,
        currency: Currency
    ) -> WidgetSnapshot.ComparisonSlice {
        let isUp = thisMinor >= lastMinor
        let deltaText: String
        var trend = WidgetSnapshot.ComparisonSlice.Trend.flat
        if lastMinor > 0 {
            let pct = Money.saturatedInt((abs(
                (Double(thisMinor) - Double(lastMinor)) / Double(lastMinor)
            ) * 100).rounded())
            deltaText = pct == 0 ? "Same as last month" : "\(isUp ? "+" : "−")\(pct)% vs last month"
            if pct > 0 { trend = isUp ? .up : .down }
        } else if thisMinor > 0 {
            deltaText = "New spending this month"
        } else {
            deltaText = "No spending yet"
        }
        return WidgetSnapshot.ComparisonSlice(
            thisText: Formatters.money(minor: thisMinor, currency: currency),
            lastText: Formatters.money(minor: lastMinor, currency: currency),
            deltaText: deltaText,
            trend: trend
        )
    }

    private static func paceCaption(_ pace: DailyPace) -> String {
        guard pace.hasSpend else { return "No spend today" }
        guard let percent = pace.percent, percent > 0 else {
            return pace.overPace ? "Above daily pace" : "On daily pace"
        }
        return pace.overPace
            ? "\(percent)% over daily pace"
            : "\(percent)% under daily pace"
    }

    private static func budgetSlice(
        summary: BudgetEngine.Summary,
        currency: Currency,
        daysLeft: Int
    ) -> WidgetSnapshot.BudgetSlice {
        let remaining = summary.remainingMinor
        let remainingText = remaining >= 0
            ? "\(Formatters.money(minor: remaining, currency: currency)) left"
            : "Over by \(Formatters.money(minor: -remaining, currency: currency))"
        let status: WidgetSnapshot.BudgetSlice.Status =
            summary.overCount > 0 ? .over
            : (summary.ratio >= BudgetEngine.warningRatio ? .warning : .onTrack)
        let caption: String
        switch daysLeft {
        case 0: caption = "Last day"
        case 1: caption = "1 day left"
        default: caption = "\(daysLeft) days left"
        }
        return WidgetSnapshot.BudgetSlice(
            ratio: min(1, max(0, summary.ratio)),
            percentText: percent(summary.ratio),
            remainingText: remainingText,
            caption: caption,
            status: status
        )
    }

    // MARK: - Card focus & account / workspace selection

    var focusedCardId: String {
        showsAllAccounts ? "all" : selectedAccountId?.uuidString ?? "all"
    }

    func selectAccount(_ id: UUID) async {
        guard accounts.contains(where: { $0.id == id }) else { return }
        guard showsAllAccounts || id != selectedAccountId else { return }
        setScope(allAccounts: false, accountId: id)
        await refresh()
    }

    /// The pager settled on a card. Its numbers are already on screen — this
    /// only catches up the rest of Home: recent activity, review, budgets and
    /// the forecast, all of which are scoped.
    func focusCard(_ card: HomeBalanceModel.BalanceCardModel) async {
        guard card.id != focusedCardId else { return }
        guard let accountId = card.accountId else { return await showAllAccounts() }
        await selectAccount(accountId)
    }

    func showAllAccounts() async {
        guard !showsAllAccounts else { return }
        setScope(allAccounts: true, accountId: selectedAccountId)
        await refresh()
    }

    func createAccount(_ account: Account) async {
        do {
            try await deps.accounts.save(account)
            deps.invalidateTransactionEntryData()
            setScope(allAccounts: false, accountId: account.id)
            await refresh()
        } catch {
            Self.log.error("account save failed: \(String(describing: error))")
        }
    }

    func updateAccount(_ account: Account) async {
        do {
            try await deps.accounts.save(account)
            deps.invalidateTransactionEntryData()
            await refresh()
        } catch {
            Self.log.error("account update failed: \(String(describing: error))")
        }
    }

    /// The account the "Your balance" label edits: the focused one, or the main
    /// account when the workspace total ("All") is showing.
    var editableAccount: Account? {
        selectedAccount ?? accounts.first(where: \.isMain) ?? accounts.first
    }

    var adjustableAccounts: [Account] {
        selectedAccount.map { [$0] } ?? accounts
    }

    func accountDraft() -> Account {
        .draft(after: accounts, workspaceId: workspace?.id ?? Workspace.defaultId)
    }

    func selectWorkspace(_ id: UUID) async {
        guard id != workspace?.id, workspaces.contains(where: { $0.id == id }) else { return }
        settings.selectedWorkspaceId = id
        settings.selectedAccountId = nil
        selectedAccountId = nil
        deps.invalidateTransactionEntryData()
        HomeSnapshotCache.clear()
        await refresh()
    }

    private func setScope(allAccounts: Bool, accountId: UUID?) {
        showsAllAccounts = allAccounts
        settings.homeShowsAllAccounts = allAccounts
        if let accountId {
            selectedAccountId = accountId
            settings.selectedAccountId = accountId
        }
        // The cards are already built, so the rest of the screen can follow the
        // new scope now instead of waiting for the round-trip.
        balance.focus(focusedCardId)
    }

    // MARK: - Free to spend & recent days

    private static let incomeHistoryDays = 120

    private static func incomeHistoryStart(now: Date, calendar: Calendar) -> Date {
        let today = calendar.startOfDay(for: now)
        return calendar.date(byAdding: .day, value: -incomeHistoryDays, to: today) ?? today
    }

    static func paymentCurrencies(
        accounts: [Account], rules: [RecurringRule], subscriptions: [Subscription]
    ) -> Set<String> {
        let accountIds = Set(accounts.map(\.id))
        return Set(rules.filter { accountIds.contains($0.accountId) }.map(\.money.currency.code))
            .union(subscriptions.map(\.currency.code))
    }

    private static func freeToSpendPlan(
        accounts: [Account],
        currency: Currency?,
        balances: [UUID: Int],
        rules: [RecurringRule],
        subscriptions: [Subscription],
        summaries: [DailySummary],
        periodSettings: PeriodSettings,
        rates: ExchangeRateTable,
        now: Date,
        calendar: Calendar
    ) -> FreeToSpendPlan? {
        guard let currency, !accounts.isEmpty else { return nil }
        let lastDay = calendar.startOfDay(
            for: StatsPeriod.thisMonth.range(now: now, settings: periodSettings).upperBound
        )
        return FreeToSpendEngine.plan(.init(
            balanceMinor: HomeBalanceModel.totalBalance(
                accounts: accounts, balances: balances, currency: currency, rates: rates
            ),
            currency: currency,
            accountIds: Set(accounts.map(\.id)),
            rules: rules,
            subscriptions: subscriptions,
            summaries: summaries,
            periodEnd: calendar.date(byAdding: .day, value: 1, to: lastDay) ?? lastDay,
            rates: rates,
            now: now,
            calendar: calendar
        ))
    }

    private func operationRow(
        _ tx: Transaction,
        categoryById: [UUID: Category],
        accountById: [UUID: Account],
        merchants: [UUID: Merchant],
        brandLogos: [String: Data],
        relativeTo focusedAccountId: UUID?
    ) -> OperationRow {
        let account = accountById[tx.accountId]
        let amountText = Self.signedAmount(tx, relativeTo: focusedAccountId)
        if case .transfer(let destinationId) = tx.kind {
            let destinationName = accountById[destinationId]?.name ?? "Account"
            return OperationRow(
                id: tx.id,
                title: tx.displayTitle() ?? "Transfer",
                subtitle: "\(account?.name ?? "Account") → \(destinationName)",
                amountText: amountText,
                isIncome: false,
                isTransfer: true,
                iconSymbol: "arrow.left.arrow.right",
                iconColorHex: 0x2FB8B0,
                imageData: nil
            )
        }
        if tx.kind == .adjustment {
            return OperationRow(
                id: tx.id,
                title: tx.displayTitle() ?? "Adjustment",
                subtitle: account?.name ?? "",
                amountText: amountText,
                isIncome: false,
                isTransfer: false,
                iconSymbol: "plusminus",
                iconColorHex: 0x8E8E93,
                imageData: nil
            )
        }

        let category = tx.effectiveCategoryId.flatMap { categoryById[$0] }
        let merchantName = tx.merchantId.flatMap { merchants[$0]?.canonicalName }
        let title = tx.displayTitle(merchantName: merchantName) ?? category?.name ?? "Operation"
        let query = BrandDomainGuesser.logoQuery(for: merchantName)
            ?? BrandDomainGuesser.logoQuery(for: tx.originalMerchantName)
            ?? BrandDomainGuesser.logoQuery(for: tx.comment)
        let isIncome = if case .income = tx.kind { true } else { false }
        return OperationRow(
            id: tx.id,
            title: title,
            subtitle: HomeCopy.operationSubtitle(title: title, category: category, account: account),
            amountText: amountText,
            isIncome: isIncome,
            isTransfer: false,
            iconSymbol: category?.operationIcon ?? "circle.dashed",
            iconColorHex: category?.colorHex ?? 0x8E8E93,
            imageData: query.flatMap { BundledBrandLogos.data(for: $0) }
                ?? category?.imageData
                ?? query.flatMap { brandLogos[$0] }
        )
    }

    private static func brandLogos(
        for transactions: [Transaction],
        paymentName: String?,
        categories: [UUID: Category],
        merchants: [UUID: Merchant],
        logos: any LogoProvider
    ) async -> [String: Data] {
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
                ?? BrandDomainGuesser.logoQuery(for: tx.comment) {
                queries.insert(query)
            }
        }
        if let query = paymentName.flatMap({ BrandDomainGuesser.logoQuery(for: $0) }) {
            queries.insert(query)
        }
        guard !queries.isEmpty else { return [:] }
        return await withTaskGroup(of: (String, Data?).self, returning: [String: Data].self) { group in
            for query in queries {
                group.addTask { (query, await logos.logo(forBrand: query)) }
            }
            var result: [String: Data] = [:]
            for await (query, data) in group {
                if let data { result[query] = data }
            }
            return result
        }
    }

    private static func signedAmount(_ tx: Transaction, relativeTo accountId: UUID?) -> String {
        switch tx.kind {
        case .expense:
            Formatters.money(minor: -tx.money.magnitudeMinor, currency: tx.money.currency)
        case .income:
            Formatters.money(minor: tx.money.magnitudeMinor, currency: tx.money.currency, forceSign: true)
        case .transfer(let destinationId):
            if accountId == destinationId {
                Formatters.money(
                    minor: tx.arrivingMoney.magnitudeMinor, currency: tx.arrivingMoney.currency, forceSign: true
                )
            } else if accountId == tx.accountId {
                Formatters.money(minor: -tx.money.magnitudeMinor, currency: tx.money.currency)
            } else {
                Formatters.money(minor: tx.money.magnitudeMinor, currency: tx.money.currency)
            }
        case .adjustment:
            Formatters.money(minor: tx.money.amountMinor, currency: tx.money.currency, forceSign: true)
        }
    }

    // MARK: - Home snapshot cache

    private func applySnapshot() {
        let expectedId = settings.homeShowsAllAccounts ? nil : settings.selectedAccountId
        guard let workspaceId = settings.selectedWorkspaceId,
              let snapshot = HomeSnapshotCache.load(),
              snapshot.workspaceId == workspaceId,
              snapshot.accountId == expectedId else { return }
        let calendar = Calendar.current
        let points: [BalancePoint] = snapshot.chartValues.enumerated().compactMap { offset, value in
            calendar.date(byAdding: .day, value: offset, to: snapshot.chartStartDay)
                .map { BalancePoint(day: $0, valueMinor: value) }
        }
        // The pager needs a page to draw before the store answers, and this one
        // already sits at the id the scroll will rest on — the real cards
        // replace it without moving anything. The account's name is not in the
        // snapshot and the store has not answered yet, so a single-account card
        // opens without a title rather than with a placeholder one.
        selectedAccountId = expectedId
        if calendar.isDate(snapshot.updatedAt, inSameDayAs: deps.clock.now) {
            freeToSpend = snapshot.freeToSpend
        }
        balance.applyColdStart(
            balanceText: snapshot.balanceText,
            chartPoints: points,
            accountId: expectedId
        )
    }

    private func saveSnapshot() {
        guard let firstDay = balance.chartPoints.first?.day, let workspace else { return }
        let card = balance.cards.first(where: { $0.id == focusedCardId }) ?? balance.cards.first
        let title: String
        if let card, !card.title.isEmpty {
            title = card.title
        } else {
            title = workspace.name
        }
        HomeSnapshotCache.save(HomeSnapshot(
            workspaceId: workspace.id,
            accountId: showsAllAccounts ? nil : selectedAccountId,
            balanceText: balance.balanceText,
            chartValues: balance.chartPoints.map(\.valueMinor),
            chartStartDay: firstDay,
            updatedAt: deps.clock.now,
            freeToSpend: freeToSpend
        ))
        WidgetSnapshotStore.save(WidgetSnapshot(
            title: title,
            balanceText: balance.balanceText,
            balanceWhole: balance.balanceWhole,
            balanceFraction: balance.balanceFraction,
            incomeText: balance.incomeText,
            spentText: balance.spentText,
            chartValues: balance.chartPoints.map(\.valueMinor),
            updatedAt: deps.clock.now,
            todaySpentText: widgetTodaySpentText,
            todayCaption: widgetTodayCaption,
            todayOverPace: widgetTodayOverPace,
            budget: widgetBudgetSlice,
            comparison: widgetComparison,
            quickCategories: widgetQuickCategories,
            quickCurrencySymbol: widgetQuickCurrencySymbol,
            quickCurrencyCode: widgetQuickCurrencyCode,
            quickCurrencyExponent: widgetQuickCurrencyExponent,
            quickWorkspaceId: widgetQuickWorkspaceId,
            quickAccountId: widgetQuickAccountId,
            goals: widgetGoals,
            quickTemplates: widgetTemplates
        ))
        WidgetCenter.shared.reloadAllTimelines()
        #if targetEnvironment(macCatalyst)
        MacMenuBar.shared.refresh()
        #endif
    }
}

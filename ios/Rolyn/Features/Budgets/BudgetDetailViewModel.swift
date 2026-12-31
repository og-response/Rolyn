import Foundation
import Observation

@MainActor
@Observable
final class BudgetDetailViewModel {

    struct Trend: Hashable {
        let actual: [BalancePoint]
        let forecast: [BalancePoint]
        let scale: TrendScale
        let limitMinor: Int
        let limitText: String
        let endText: String?
        let runsOutText: String?
        let startLabel: String
        let endLabel: String
        let tips: [HomeBalanceModel.BalanceTip]

        var spentMinor: Int { actual.last?.valueMinor ?? 0 }
        var isPastLimit: Bool { (forecast.last?.valueMinor ?? spentMinor) > limitMinor }
    }

    private(set) var title = ""
    private(set) var icon = "tag.fill"
    private(set) var colorHex: UInt32 = 0x8E8E93
    private(set) var imageData: Data?

    private(set) var periodTitle = ""
    private(set) var overview: BudgetsViewModel.Overview?
    private(set) var trend: Trend?
    private(set) var pace: Double?
    private(set) var spentText = ""
    private(set) var forecastText: String?
    private(set) var carriedText: String?
    private(set) var dueText: String?
    private(set) var history: LimitHistory?
    private(set) var historyLimitMinor = 0

    private(set) var operations: [HomeViewModel.OperationRow] = []
    private(set) var operationsText = ""
    private(set) var isLoaded = false
    private(set) var didFail = false
    var errorMessage: String?

    private(set) var budget: Budget?
    private(set) var editableTargets: [BudgetTarget] = []
    var showForm = false
    private(set) var isDeleted = false

    private(set) var periodOffset: Int
    private let budgetId: UUID
    private let deps: AppDependencies
    private let settings: AppSettings
    private var currency: Currency = .pln

    init(
        budgetId: UUID,
        deps: AppDependencies,
        periodOffset: Int = 0,
        settings injectedSettings: AppSettings? = nil
    ) {
        self.budgetId = budgetId
        self.periodOffset = periodOffset
        self.deps = deps
        self.settings = injectedSettings ?? .shared
    }

    var isCurrentPeriod: Bool { periodOffset == 0 }

    func shiftPeriod(_ delta: Int) async {
        guard periodOffset + delta <= 0 else { return }
        periodOffset += delta
        await load(refreshesHistory: false)
    }

    var currentCurrency: Currency { currency }

    func save(categoryId: UUID, limitMinor: Int, rollsOver: Bool = false) async {
        do {
            let workspaceId = if let budget {
                budget.workspaceId
            } else {
                try await deps.activeScope(settings: settings).workspace.id
            }
            try await deps.saveBudget(
                id: budgetId,
                workspaceId: workspaceId,
                categoryId: categoryId,
                limit: Money(amountMinor: limitMinor, currency: currency),
                rollsOver: rollsOver,
                settings: settings
            )
            await load()
        } catch {
            errorMessage = "Couldn't save budget"
        }
    }

    func deleteBudget() async {
        do {
            try await deps.activeBudgets().deleteBudget(id: budgetId)
            isDeleted = true
        } catch {
            errorMessage = "Couldn't delete budget"
        }
    }

    func load(refreshesHistory: Bool = true) async {
        let offset = periodOffset
        do {
            try await deps.bootstrap()
            let now = deps.clock.now
            let periodSettings = settings.periodSettings
            let calendar = periodSettings.calendar()
            let range = StatsPeriod.thisMonth.range(offset: offset, now: now, settings: periodSettings)

            let scope = try await deps.activeScope(settings: settings)
            let accountIds = scope.accounts.map(\.id)
            async let categoriesRequest = deps.categories.all(workspaceId: scope.workspace.id)
            async let budgetsRequest = deps.monthlyBudgets(
                workspaceId: scope.workspace.id, offset: offset, now: now, settings: settings
            )
            async let transactionsRequest = deps.transactions.inRange(range, accountIds: accountIds)
            async let rulesRequest = deps.recurringRules.all()
            let (categories, budgets, transactions, rules) = try await (
                categoriesRequest, budgetsRequest, transactionsRequest, rulesRequest
            )
            guard offset == periodOffset else { return }
            guard let budget = budgets.first(where: { $0.id == budgetId }) else {
                isDeleted = isLoaded
                didFail = !isLoaded
                return
            }

            let target = BudgetTarget.index(categories)[budget.categoryId]
            let currency = budget.limit.currency
            var history = history
            if refreshesHistory || history == nil, let target {
                history = try? await LimitHistory(
                    deps.spendingHistory(currency: currency, settings: settings), target: target, currency: currency
                )
                guard offset == periodOffset else { return }
            }

            let rates = deps.totalRates(settings: settings)
            let planned = PlannedExpense.upcoming(
                rules.filter { accountIds.contains($0.accountId) }, range: range, now: now, calendar: calendar
            )
            let progress = BudgetEngine.progress(
                budgets: [budget], transactions: transactions, categories: categories,
                range: range, now: now, calendar: calendar, rates: rates, planned: planned
            )
            let series = BudgetEngine.series(
                budget: budget, transactions: transactions, categories: categories,
                range: range, now: now, calendar: calendar, rates: rates, planned: planned
            )

            self.budget = budget
            self.currency = currency
            self.history = history
            historyLimitMinor = budget.limit.amountMinor
            title = target?.name ?? "Budget"
            icon = target?.icon ?? "tag.fill"
            colorHex = target?.colorHex ?? 0x8E8E93
            imageData = target?.imageData
            periodTitle = BudgetCopy.period(range, offset: offset, now: now, settings: periodSettings)
            editableTargets = BudgetTarget.choices(
                in: categories, taken: Set(budgets.filter { $0.id != budgetId }.map(\.categoryId))
            )

            let paceRatio = BudgetEngine.paceRatio(range: range, now: now, calendar: calendar)
            pace = isCurrentPeriod ? paceRatio : nil
            overview = BudgetsViewModel.Overview(
                BudgetEngine.summary(progress),
                count: 1,
                pace: paceRatio,
                daysLeft: BudgetEngine.allowanceDays(range: range, now: now, calendar: calendar),
                isCurrentPeriod: isCurrentPeriod,
                currency: currency
            )
            applyProgress(progress.first)
            applyTrend(series, range: range, lastDay: calendar.startOfDay(for: range.upperBound))
            applyOperations(transactions, budget: budget, categories: categories, accounts: scope.accounts, rates: rates)
            isLoaded = true
            didFail = false
        } catch is CancellationError {
            return
        } catch {
            didFail = !isLoaded
            errorMessage = "Couldn't load budget"
        }
    }

    // MARK: - Private

    private func applyProgress(_ progress: BudgetEngine.Progress?) {
        guard let progress else { return }
        spentText = "\(Formatters.wholeMoney(minor: progress.spentMinor, currency: currency)) spent"
        operationsText = Formatters.money(minor: progress.spentMinor, currency: currency)
        dueText = BudgetCopy.due(progress, currency: currency)
        let carried = progress.budget.carriedMinor
        carriedText = carried > 0
            ? "\(Formatters.wholeMoney(minor: progress.budget.limit.amountMinor, currency: currency)) a month"
                + " + \(Formatters.wholeMoney(minor: carried, currency: currency)) carried over"
            : nil
    }

    private func applyTrend(_ series: BudgetEngine.Series, range: ClosedRange<Date>, lastDay: Date) {
        guard let first = series.actual.first, let last = series.actual.last else {
            trend = nil
            forecastText = nil
            return
        }
        let forecast = series.projectedMinor > 0 ? series.forecast : []
        let end = forecast.last ?? last
        let top = max(1, series.limitMinor, last.valueMinor, end.valueMinor)
        let runsOut = series.runsOutOn.map { Formatters.shortDate($0) }
        trend = Trend(
            actual: series.actual,
            forecast: forecast,
            scale: TrendScale(days: first.day...max(end.day, lastDay), balances: 0...top),
            limitMinor: series.limitMinor,
            limitText: "Limit \(Formatters.wholeMoney(minor: series.limitMinor, currency: currency))",
            endText: forecast.isEmpty && isCurrentPeriod
                ? nil : Formatters.wholeMoney(minor: end.valueMinor, currency: currency),
            runsOutText: runsOut.map { "Runs out \($0)" },
            startLabel: Formatters.shortDate(range.lowerBound),
            endLabel: Formatters.shortDate(range.upperBound),
            tips: tips(series.actual)
        )
        forecastText = forecast.isEmpty ? nil : forecastText(series, runsOut: runsOut, end: range.upperBound)
    }

    private func forecastText(_ series: BudgetEngine.Series, runsOut: String?, end: Date) -> String {
        if let runsOut { return "At this pace it runs out on \(runsOut)" }
        let left = Money.saturatedSubtract(series.limitMinor, series.projectedMinor)
        let amount = Formatters.wholeMoney(minor: Money.saturatedMagnitude(left), currency: currency)
        if left < 0 { return "At this pace \(amount) over by \(Formatters.shortDate(end))" }
        return left == 0 ? "At this pace it lasts until \(Formatters.shortDate(end))" : "At this pace \(amount) will be left"
    }

    private func tips(_ points: [BalancePoint]) -> [HomeBalanceModel.BalanceTip] {
        points.enumerated().map { index, point in
            let before = index > 0 ? points[index - 1].valueMinor : 0
            return HomeBalanceModel.BalanceTip(
                day: point.day,
                valueMinor: point.valueMinor,
                dayTitle: Formatters.dayMonthFull(point.day),
                changeText: Formatters.money(minor: Money.saturatedSubtract(point.valueMinor, before), currency: currency),
                balanceText: Formatters.money(minor: point.valueMinor, currency: currency)
            )
        }
    }

    private func applyOperations(
        _ transactions: [Transaction], budget: Budget, categories: [Category], accounts: [Account],
        rates: ExchangeRateTable
    ) {
        let categoryById = Dictionary(first: categories)
        let accountById = Dictionary(keepingFirst: accounts.map { ($0.id, $0.name) })
        let covered = BudgetEngine.coveredCategoryIds(budget, categories: categories)

        operations = transactions
            .filter { tx in
                guard case .expense = tx.kind,
                      rates.rate(from: tx.money.currency, to: currency, on: tx.date) != nil else { return false }
                return covered.contains(tx.effectiveCategoryId ?? Category.uncategorizedId)
            }
            .sorted { $0.date > $1.date }
            .map { tx in
                let category = tx.effectiveCategoryId.flatMap { categoryById[$0] }
                return HomeViewModel.OperationRow(
                    id: tx.id,
                    title: tx.displayTitle() ?? category?.name ?? "Expense",
                    subtitle: [Formatters.shortDate(tx.date), accountById[tx.accountId]]
                        .compactMap(\.self).joined(separator: ", "),
                    amountText: "−" + Formatters.money(minor: tx.money.magnitudeMinor, currency: tx.money.currency),
                    isIncome: false,
                    isTransfer: false,
                    iconSymbol: category?.operationIcon ?? "circle.dashed",
                    iconColorHex: category?.colorHex ?? 0x8E8E93,
                    imageData: category?.imageData
                )
            }
    }
}

import Foundation
import Observation

@MainActor
@Observable
final class BudgetDetailViewModel {

    struct OperationRow: Identifiable, Hashable {
        let id: UUID
        var title: String
        var dateText: String
        var amountText: String
        var icon: String
        var colorHex: UInt32
        var imageData: Data?
    }

    private(set) var title = ""
    private(set) var icon = "tag.fill"
    private(set) var colorHex: UInt32 = 0x8E8E93
    private(set) var imageData: Data?

    private(set) var spentText = ""
    private(set) var periodTitle = ""
    private(set) var comparisonText: String?
    private(set) var isSpendingMore = true

    private(set) var actual: [BalancePoint] = []
    private(set) var forecast: [BalancePoint] = []
    private(set) var limitMinor = 0
    private(set) var limitText = ""
    private(set) var carriedText: String?

    private(set) var availableText = ""
    private(set) var availableRatio: Double = 0
    private(set) var isOverspent = false
    private(set) var status: BudgetEngine.Status = .onTrack

    private(set) var projectedText = ""
    private(set) var paceText = ""
    private(set) var projectedRatio: Double = 0

    private(set) var operations: [OperationRow] = []
    private(set) var isLoaded = false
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

    var canGoForward: Bool { periodOffset < 0 }

    func shiftPeriod(_ delta: Int) async {
        let next = periodOffset + delta
        guard next <= 0 else { return }
        periodOffset = next
        await load()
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

    func load() async {
        do {
            try await deps.bootstrap()
            let scope = try await deps.activeScope(settings: settings)
            let now = deps.clock.now
            let allBudgets = try await deps.monthlyBudgets(
                workspaceId: scope.workspace.id, offset: periodOffset, now: now, settings: settings
            )
            guard let budget = allBudgets.first(where: { $0.id == budgetId }) else {
                errorMessage = "Budget not found"
                return
            }
            self.budget = budget
            currency = budget.limit.currency

            let periodSettings = settings.periodSettings
            let calendar = periodSettings.calendar()
            let period = StatsPeriod.thisMonth
            let range = period.range(offset: periodOffset, now: now, settings: periodSettings)
            periodTitle = period.title(offset: periodOffset, now: now, settings: periodSettings)

            let categories = try await deps.categories.all(workspaceId: scope.workspace.id)
            let transactions = try await deps.transactions.inRange(
                range, accountIds: scope.accounts.map(\.id)
            )

            let taken = Set(allBudgets.filter { $0.id != budgetId }.map(\.categoryId))
            editableTargets = BudgetTarget.choices(in: categories, taken: taken)

            applyTarget(BudgetTarget.index(categories)[budget.categoryId])
            let rates = deps.totalRates(settings: settings)
            applyProgress(
                BudgetEngine.progress(
                    budgets: [budget], transactions: transactions, categories: categories,
                    range: range, now: now, calendar: calendar, rates: rates
                ).first
            )
            applySeries(
                BudgetEngine.series(
                    budget: budget, transactions: transactions, categories: categories,
                    range: range, now: now, calendar: calendar, rates: rates
                )
            )
            applyOperations(transactions, budget: budget, categories: categories)
            await applyComparison(
                budget: budget, categories: categories, period: period,
                now: now, periodSettings: periodSettings, calendar: calendar,
                accountIds: scope.accounts.map(\.id)
            )
            isLoaded = true
        } catch {
            errorMessage = "Couldn't load budget"
        }
    }

    // MARK: - Private

    private func applyTarget(_ target: BudgetTarget?) {
        title = target?.name ?? "Budget"
        icon = target?.icon ?? "tag.fill"
        colorHex = target?.colorHex ?? 0x8E8E93
        imageData = target?.imageData
    }

    private func applyProgress(_ progress: BudgetEngine.Progress?) {
        guard let progress else { return }
        spentText = Formatters.money(minor: progress.spentMinor, currency: currency)
        limitMinor = progress.limitMinor
        limitText = Formatters.money(minor: progress.limitMinor, currency: currency)
        let carried = progress.budget.carriedMinor
        carriedText = carried > 0
            ? "\(Formatters.money(minor: progress.budget.limit.amountMinor, currency: currency)) a month"
                + " + \(Formatters.money(minor: carried, currency: currency)) carried over"
            : nil
        status = progress.status
        isOverspent = progress.remainingMinor < 0
        availableText = Formatters.money(minor: progress.remainingMinor, currency: currency)
        availableRatio = min(1, max(0, progress.ratio))
    }

    private func applySeries(_ series: BudgetEngine.Series) {
        actual = series.actual
        forecast = series.forecast
        projectedText = Formatters.money(minor: series.projectedMinor, currency: currency)
        projectedRatio = series.limitMinor > 0
            ? min(1, Double(series.projectedMinor) / Double(series.limitMinor))
            : 0
        paceText = Formatters.money(minor: series.perDayMinor, currency: currency) + " / day"
    }

    private func applyOperations(_ transactions: [Transaction], budget: Budget, categories: [Category]) {
        let categoryById = Dictionary(first: categories)
        let rates = deps.totalRates(settings: settings)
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
                return OperationRow(
                    id: tx.id,
                    title: tx.displayTitle() ?? category?.name ?? "Expense",
                    dateText: Formatters.shortDate(tx.date),
                    amountText: "−" + Formatters.money(
                        minor: tx.money.magnitudeMinor,
                        currency: tx.money.currency
                    ),
                    icon: category?.operationIcon ?? "circle.dashed",
                    colorHex: category?.colorHex ?? 0x8E8E93,
                    imageData: category?.imageData
                )
            }
    }

    private func applyComparison(
        budget: Budget,
        categories: [Category],
        period: StatsPeriod,
        now: Date,
        periodSettings: PeriodSettings,
        calendar: Calendar,
        accountIds: [UUID]
    ) async {
        guard let previousRange = period.previousRange(
            offset: periodOffset, now: now, settings: periodSettings
        ) else {
            comparisonText = nil
            return
        }

        let previous = (try? await deps.transactions.inRange(
            previousRange, accountIds: accountIds
        )) ?? []
        guard let previousProgress = BudgetEngine.progress(
            budgets: [budget], transactions: previous, categories: categories,
            range: previousRange, now: previousRange.upperBound, calendar: calendar,
            rates: deps.totalRates(settings: settings)
        ).first else {
            comparisonText = nil
            return
        }

        let delta = Money.saturatedSubtract(spentMinor, previousProgress.spentMinor)
        guard previousProgress.spentMinor > 0 || spentMinor > 0 else {
            comparisonText = nil
            return
        }
        isSpendingMore = delta >= 0
        let sign = delta >= 0 ? "+" : "−"
        comparisonText = "\(sign)\(Formatters.money(minor: Money.saturatedMagnitude(delta), currency: currency)) vs last period"
    }

    private var spentMinor: Int { actual.last?.valueMinor ?? 0 }
}

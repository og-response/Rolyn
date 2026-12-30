import Foundation
import Observation

@MainActor
@Observable
final class BudgetsViewModel {

    struct Row: Identifiable, Hashable {
        let id: UUID
        let categoryId: UUID
        var name: String
        var icon: String
        var colorHex: UInt32
        var imageData: Data?
        var limitText: String
        var spentText: String
        var remainingText: String
        var dailyAllowanceText: String
        var carriedText: String?
        var barRatio: Double
        var status: BudgetEngine.Status
        var isAheadOfPace: Bool
    }

    private(set) var rows: [Row] = []
    private(set) var isLoaded = false
    private(set) var periodTitle = ""
    private(set) var totalSpentText = ""
    private(set) var totalLimitText = ""
    private(set) var totalRemainingText = ""
    private(set) var totalBarRatio: Double = 0
    private(set) var overCount = 0
    private(set) var availableTargets: [BudgetTarget] = []
    private(set) var currency: Currency = .pln

    var editing: Budget?
    var showForm = false
    var errorMessage: String?

    private var budgets: [Budget] = []
    private var categories: [Category] = []
    private var targets: [UUID: BudgetTarget] = [:]
    private var workspaceId: UUID?
    private let deps: AppDependencies
    private let settings: AppSettings

    init(deps: AppDependencies, settings injectedSettings: AppSettings? = nil) {
        self.deps = deps
        self.settings = injectedSettings ?? .shared
    }

    var isEmpty: Bool { isLoaded && rows.isEmpty }

    func load() async {
        do {
            try await deps.bootstrap()
            let now = deps.clock.now
            let periodSettings = settings.periodSettings
            let calendar = periodSettings.calendar()
            let range = StatsPeriod.thisMonth.range(now: now, settings: periodSettings)
            periodTitle = StatsPeriod.thisMonth.title(now: now, settings: periodSettings)

            let scope = try await deps.activeScope(settings: settings)
            workspaceId = scope.workspace.id
            currency = selectedCurrency(in: scope.accounts)
            categories = try await deps.categories.all(workspaceId: scope.workspace.id)
            targets = BudgetTarget.index(categories)
            budgets = try await deps.monthlyBudgets(workspaceId: scope.workspace.id, now: now, settings: settings)

            let transactions = try await deps.transactions.inRange(
                range, accountIds: scope.accounts.map(\.id)
            )
            let progress = BudgetEngine.progress(
                budgets: budgets,
                transactions: transactions,
                categories: categories,
                range: range,
                now: now,
                calendar: calendar,
                rates: deps.totalRates(settings: settings)
            )

            rows = progress.compactMap(makeRow)
            applySummary(BudgetEngine.summary(progress))
            refreshAvailableTargets()
            isLoaded = true
        } catch {
            errorMessage = "Couldn't load budgets"
        }
    }

    func startCreate() {
        editing = nil
        refreshAvailableTargets()
        showForm = true
    }

    func startEdit(id: UUID) {
        guard let budget = budgets.first(where: { $0.id == id }) else { return }
        editing = budget
        refreshAvailableTargets()
        showForm = true
    }

    func save(categoryId: UUID, limitMinor: Int, rollsOver: Bool = false) async {
        do {
            try await deps.saveBudget(
                id: editing?.id,
                workspaceId: editing?.workspaceId ?? workspaceId ?? Workspace.defaultId,
                categoryId: categoryId,
                limit: Money(amountMinor: limitMinor, currency: currency),
                rollsOver: rollsOver,
                settings: settings
            )
            editing = nil
            await load()
        } catch {
            errorMessage = "Couldn't save budget"
        }
    }

    func delete(id: UUID) async {
        do {
            try await deps.activeBudgets().deleteBudget(id: id)
            if editing?.id == id { editing = nil }
            await load()
        } catch {
            errorMessage = "Couldn't delete budget"
        }
    }

    // MARK: - Private

    private func makeRow(_ progress: BudgetEngine.Progress) -> Row? {
        guard let target = targets[progress.budget.categoryId] else { return nil }
        let remaining = progress.remainingMinor
        return Row(
            id: progress.id,
            categoryId: target.id,
            name: target.name,
            icon: target.icon,
            colorHex: target.colorHex,
            imageData: target.imageData,
            limitText: Formatters.money(minor: progress.limitMinor, currency: currency),
            spentText: Formatters.money(minor: progress.spentMinor, currency: currency),
            remainingText: remaining < 0
                ? "Over by \(Formatters.money(minor: -remaining, currency: currency))"
                : "\(Formatters.money(minor: remaining, currency: currency)) left",
            // The allowance equals what is left only on the period's last day.
            dailyAllowanceText: remaining <= 0 ? ""
                : progress.dailyAllowanceMinor == remaining ? "Last day"
                : Formatters.money(minor: progress.dailyAllowanceMinor, currency: currency) + " / day",
            carriedText: progress.budget.carriedMinor > 0
                ? "Includes \(Formatters.money(minor: progress.budget.carriedMinor, currency: currency)) carried over" : nil,
            barRatio: min(1, max(0, progress.ratio)),
            status: progress.status,
            isAheadOfPace: progress.isAheadOfPace
        )
    }

    private func applySummary(_ summary: BudgetEngine.Summary) {
        totalSpentText = Formatters.money(minor: summary.spentMinor, currency: currency)
        totalLimitText = Formatters.money(minor: summary.limitMinor, currency: currency)
        totalRemainingText = summary.remainingMinor < 0
            ? "Over by \(Formatters.money(minor: -summary.remainingMinor, currency: currency))"
            : "\(Formatters.money(minor: summary.remainingMinor, currency: currency)) left"
        totalBarRatio = min(1, max(0, summary.ratio))
        overCount = summary.overCount
    }

    private func refreshAvailableTargets() {
        let taken = Set(budgets.filter { $0.id != editing?.id }.map(\.categoryId))
        availableTargets = BudgetTarget.choices(in: categories, taken: taken)
    }

    private func selectedCurrency(in accounts: [Account]) -> Currency {
        if let id = settings.selectedAccountId,
           let account = accounts.first(where: { $0.id == id }) {
            return account.currency
        }
        return accounts.first(where: \.isMain)?.currency ?? accounts.first?.currency ?? AppSettings.shared.mainCurrency
    }
}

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
        var carriedText: String?
        var barRatio: Double
        var overshoot: Double
        var dueRatio: Double
        var status: BudgetEngine.Status
        var isAheadOfPace: Bool
        var leftText: String
        var usedText: String
        var perDayText: String?
        var dueText: String?
        var isDuePastLimit: Bool
    }

    struct Overview: Hashable {
        var leftMinor: Int
        var leftText: String
        var amountText: String
        var limitText: String
        var perDayText: String?
        var daysText: String
        var overText: String?
        var usedText: String
        var paceText: String?
        var dueText: String?
        var ratio: Double
        var overshoot: Double
        var dueRatio: Double
        var isOver: Bool
        var isAheadOfPace: Bool

        var title: String { isOver ? "Over by" : "Left" }
    }

    struct Section: Identifiable, Hashable {
        enum Kind: Hashable {
            case over, fast, steady
        }

        let id: Kind
        let title: String
        let rows: [Row]
    }

    private(set) var rows: [Row] = []
    private(set) var sections: [Section] = []
    private(set) var overview: Overview?
    private(set) var paceRatio: Double = 0
    private(set) var isLoaded = false
    private(set) var didFail = false
    private(set) var periodTitle = ""
    private(set) var periodOffset = 0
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
    var isCurrentPeriod: Bool { periodOffset == 0 }
    var todayPace: Double? { isCurrentPeriod ? paceRatio : nil }

    func shiftPeriod(_ delta: Int) async {
        guard periodOffset + delta <= 0 else { return }
        periodOffset += delta
        await load()
    }

    func load() async {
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

            let progress = BudgetEngine.progress(
                budgets: budgets,
                transactions: transactions,
                categories: categories,
                range: range,
                now: now,
                calendar: calendar,
                rates: deps.totalRates(settings: settings),
                planned: PlannedExpense.upcoming(
                    rules.filter { accountIds.contains($0.accountId) }, range: range, now: now, calendar: calendar
                )
            )

            workspaceId = scope.workspace.id
            currency = settings.budgetCurrency(in: scope.accounts)
            self.categories = categories
            self.budgets = budgets
            targets = BudgetTarget.index(categories)
            periodTitle = BudgetCopy.period(range, offset: offset, now: now, settings: periodSettings)
            paceRatio = BudgetEngine.paceRatio(range: range, now: now, calendar: calendar)
            rows = progress.compactMap(makeRow)
            sections = makeSections()
            overview = rows.isEmpty ? nil : Overview(
                BudgetEngine.summary(progress),
                count: rows.count,
                pace: paceRatio,
                daysLeft: BudgetEngine.allowanceDays(range: range, now: now, calendar: calendar),
                isCurrentPeriod: isCurrentPeriod,
                currency: currency
            )
            refreshAvailableTargets()
            isLoaded = true
            didFail = false
        } catch is CancellationError {
            return
        } catch {
            didFail = !isLoaded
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
            carriedText: progress.budget.carriedMinor > 0
                ? "Includes \(Formatters.money(minor: progress.budget.carriedMinor, currency: currency)) carried over" : nil,
            barRatio: min(1, max(0, progress.ratio)),
            overshoot: progress.overshootRatio,
            dueRatio: progress.dueRatio,
            status: progress.status,
            isAheadOfPace: progress.isAheadOfPace,
            leftText: Formatters.money(minor: Money.saturatedMagnitude(remaining), currency: currency),
            usedText: BudgetCopy.used(
                spentMinor: progress.spentMinor, limitMinor: progress.limitMinor, currency: currency
            ),
            perDayText: remaining > 0 && isCurrentPeriod
                ? BudgetCopy.perDay(progress.dailyAllowanceMinor, currency: currency) : nil,
            dueText: BudgetCopy.due(progress, currency: currency),
            isDuePastLimit: progress.dueMinor > max(0, remaining)
        )
    }

    private func makeSections() -> [Section] {
        let steadyTitle = isCurrentPeriod ? "On pace" : "Within the limit"
        let parts: [(Section.Kind, String, [Row])] = [
            (.over, "Over the limit", rows.filter { $0.status == .over }),
            (.fast, "Faster than the month", rows.filter { $0.status != .over && $0.isAheadOfPace }),
            (.steady, steadyTitle, rows.filter { $0.status != .over && !$0.isAheadOfPace }),
        ]
        return parts.compactMap { kind, title, rows in
            rows.isEmpty ? nil : Section(id: kind, title: title, rows: rows)
        }
    }

    private func refreshAvailableTargets() {
        let taken = Set(budgets.filter { $0.id != editing?.id }.map(\.categoryId))
        availableTargets = BudgetTarget.choices(in: categories, taken: taken)
    }
}

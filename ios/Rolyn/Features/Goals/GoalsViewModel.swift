import Foundation
import Observation

@MainActor
@Observable
final class GoalsViewModel {
    private(set) var goals: [SavingsGoal] = []
    private(set) var isLoaded = false
    private(set) var currency: Currency = .pln
    var errorMessage: String?

    private var workspaceId = Workspace.defaultId
    private let deps: AppDependencies
    private let settings: AppSettings

    init(deps: AppDependencies, settings injectedSettings: AppSettings? = nil) {
        self.deps = deps
        settings = injectedSettings ?? .shared
    }

    var active: [SavingsGoal] { goals.filter { !$0.isReached } }
    var reached: [SavingsGoal] { goals.filter(\.isReached) }
    var now: Date { deps.clock.now }

    func goal(_ id: UUID) -> SavingsGoal? { goals.first { $0.id == id } }

    func load() async {
        do {
            try await deps.bootstrap()
            let scope = try await deps.activeScope(settings: settings)
            workspaceId = scope.workspace.id
            currency = scope.accounts.first(where: \.isMain)?.currency ?? scope.accounts.first?.currency ?? settings.mainCurrency
            goals = try await deps.goals.goals(workspaceId: workspaceId)
            isLoaded = true
        } catch {
            errorMessage = "Couldn't load goals"
        }
    }

    func draft() -> SavingsGoal {
        SavingsGoal(
            id: UUID(), workspaceId: workspaceId, name: "", icon: CatalogPresets.goalIcons[0],
            colorHex: CatalogPresets.colors.first ?? 0xFFC432, target: Money(amountMinor: 0, currency: currency),
            plan: .open, createdAt: now
        )
    }

    func save(_ goal: SavingsGoal) async {
        await change("Couldn't save the goal") { try await deps.goals.saveGoal(goal) }
        await GoalReminderScheduler.refresh(deps: deps)
    }

    func delete(id: UUID) async {
        await change("Couldn't delete the goal") { try await deps.goals.deleteGoal(id: id) }
        await GoalReminderScheduler.refresh(deps: deps)
    }

    func record(_ minor: Int, on date: Date, goalId: UUID) async {
        guard minor != 0 else { return }
        let entry = SavingsGoal.Entry(id: UUID(), amountMinor: minor, date: date)
        await change("Couldn't save this amount") { try await deps.goals.saveGoalEntry(entry, goalId: goalId) }
    }

    @discardableResult
    func deleteEntry(_ id: UUID, goalId: UUID) async -> Bool {
        await change("Couldn't delete this entry") { try await deps.goals.deleteGoalEntry(id: id, goalId: goalId) }
    }

    func savedText(_ goal: SavingsGoal) -> String {
        "\(money(goal.savedMinor, goal)) of \(money(goal.target.amountMinor, goal))"
    }

    func percentText(_ goal: SavingsGoal) -> String {
        "\(Int((goal.ratio * 100).rounded(.down)))%"
    }

    func outlookText(_ goal: SavingsGoal) -> String {
        Self.outlookText(goal, now: now, calendar: settings.periodSettings.calendar())
    }

    func money(_ minor: Int, _ goal: SavingsGoal) -> String {
        Formatters.money(minor: minor, currency: goal.target.currency)
    }

    static func outlookText(_ goal: SavingsGoal, now: Date, calendar: Calendar) -> String {
        func money(_ minor: Int) -> String { Formatters.money(minor: minor, currency: goal.target.currency) }
        return switch goal.outlook(now: now, calendar: calendar) {
        case .reached: "Goal reached"
        case .open: "\(money(goal.remainingMinor)) to go"
        case .perMonth(let minor, let until):
            "\(money(minor)) a month until \(until.formatted(.dateTime.day().month().year()))"
        case .overdue(let day):
            "\(money(goal.remainingMinor)) short on \(day.formatted(.dateTime.day().month().year()))"
        case .ready(let day, let monthly):
            "\(money(monthly)) a month, ready in \(day.formatted(.dateTime.month(.wide).year()))"
        }
    }

    @discardableResult
    private func change(_ failure: String, _ body: () async throws -> Void) async -> Bool {
        do {
            try await body()
            deps.noteDataChanged()
            await load()
            return true
        } catch {
            errorMessage = failure
            return false
        }
    }
}

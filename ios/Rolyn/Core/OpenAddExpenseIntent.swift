import AppIntents
import Observation
import Foundation

@MainActor
@Observable
final class LaunchRoute {
    static let shared = LaunchRoute()
    var url: URL?
}

struct OpenAddExpenseIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Expense"
    static let description = IntentDescription("Opens Rolyn on a new expense.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        LaunchRoute.shared.url = WidgetLink.addExpense
        return .result()
    }
}

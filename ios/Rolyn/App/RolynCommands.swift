import SwiftUI

struct RolynCommands: Commands {
    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            link("New Expense", WidgetLink.addExpense, "n")
        }
        CommandGroup(replacing: .appSettings) {
            link("Settings…", WidgetLink.settings, ",")
        }
        CommandMenu("Go") {
            link("Operations", WidgetLink.operations, "1")
            link("Statistics", WidgetLink.statistics, "2")
            link("Budgets", WidgetLink.budgets, "3")
            link("Goals", WidgetLink.goals, "4")
            link("Subscriptions", WidgetLink.subscriptions, "5")
            link("Olyn AI", WidgetLink.olyn, "6")
            link("Plan", WidgetLink.plan, "7")
        }
    }

    private func link(_ title: String, _ url: URL, _ key: KeyEquivalent) -> some View {
        Button(title) { LaunchRoute.shared.url = url }
            .keyboardShortcut(key)
    }
}

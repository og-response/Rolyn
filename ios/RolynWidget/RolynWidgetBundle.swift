import SwiftUI
import WidgetKit

@main
struct RolynWidgetBundle: WidgetBundle {
    var body: some Widget {
        BalanceWidget()
        BudgetWidget()
        GoalsWidget()
        TodaySpentWidget()
        QuickAddWidget()
        MonthCompareWidget()
        QuickLogWidget()
        QuickTemplatesWidget()
        OlynWidget()
        AddExpenseControl()
    }
}

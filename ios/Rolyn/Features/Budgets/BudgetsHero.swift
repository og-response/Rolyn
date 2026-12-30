import SwiftUI

struct BudgetsHero: View {
    let overview: BudgetsViewModel.Overview
    let pace: Double?
    let periodTitle: String
    let isCurrentPeriod: Bool
    let onShift: (Int) -> Void

    var body: some View {
        VStack(spacing: DS.Spacing.m) {
            BudgetPeriodArrows(
                title: periodTitle, canGoForward: !isCurrentPeriod, identifier: "budgets.period", onShift: onShift
            )
            .padding(.bottom, -DS.Spacing.s)
            VStack(spacing: DS.Spacing.m) {
                BudgetGauge(overview: overview, pace: pace)
                caption
                    .font(DS.Font.role(.label))
                    .monospacedDigit()
                    .foregroundStyle(DS.Colors.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(overview.title)
            .accessibilityValue(spoken)
            .accessibilityIdentifier("budgets.hero")
        }
        .fadesUnderHeader()
    }

    private var caption: Text {
        guard isCurrentPeriod else {
            return overview.overText.map { Text($0).foregroundStyle(DS.Colors.spent) }
                ?? Text("Every budget within its limit")
        }
        if overview.isOver, let over = overview.overText {
            return Text("\(Text(over).foregroundStyle(DS.Colors.spent)) · \(overview.daysText)")
        }
        guard let perDay = overview.perDayText else { return Text(overview.daysText) }
        return Text("\(Text(perDay).foregroundStyle(DS.Colors.textPrimary)) · \(overview.daysText)")
    }

    private var spoken: String {
        let parts = [
            "\(overview.amountText) \(overview.limitText)",
            overview.dueText,
            isCurrentPeriod && !overview.isOver ? overview.perDayText : overview.overText,
            isCurrentPeriod ? overview.daysText : nil,
        ]
        return parts.compactMap(\.self).joined(separator: ", ")
    }
}

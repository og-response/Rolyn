import SwiftUI

struct BudgetsHero: View {
    let overview: BudgetsViewModel.Overview
    let pace: Double?
    let periodTitle: String
    let isCurrentPeriod: Bool
    let onShift: (Int) -> Void

    private static let figureInset: CGFloat = 28

    var body: some View {
        VStack(spacing: DS.Spacing.m) {
            period
            VStack(spacing: DS.Spacing.m) {
                BudgetRing(
                    ratio: overview.ratio,
                    overshoot: overview.overshoot,
                    dueRatio: overview.dueRatio,
                    isOver: overview.isOver,
                    pace: pace
                )
                .overlay { figure.padding(.horizontal, Self.figureInset) }
                .frame(width: DS.Size.heroRing, height: DS.Size.heroRing)
                caption
                    .font(DS.Font.role(.label))
                    .monospacedDigit()
                    .foregroundStyle(DS.Colors.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityValue(spoken)
            .accessibilityIdentifier("budgets.hero")
        }
        .fadesUnderHeader()
    }

    private var title: String { overview.isOver ? "Over by" : "Left" }

    private var figure: some View {
        VStack(spacing: 0) {
            Text(title)
                .font(DS.Font.role(.label))
                .foregroundStyle(DS.Colors.textSecondary)
            Text(overview.amountText)
                .font(DS.Font.role(.gauge))
                .tracking(-0.8)
                .monospacedDigit()
                .foregroundStyle(DS.Colors.textPrimary)
                .minimumScaleFactor(0.4)
                .contentTransition(.numericText(value: Double(overview.leftMinor)))
            Text(overview.limitText)
                .font(DS.Font.role(.caption))
                .monospacedDigit()
                .foregroundStyle(DS.Colors.textSecondary)
                .minimumScaleFactor(0.8)
        }
        .lineLimit(1)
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

    private var period: some View {
        HStack(spacing: 0) {
            arrow("chevron.left", label: "Previous month", isEnabled: true) { onShift(-1) }
            Text(periodTitle)
                .font(DS.Font.role(.label))
                .monospacedDigit()
                .foregroundStyle(DS.Colors.textSecondary)
                .lineLimit(1)
                .contentTransition(.opacity)
                .accessibilityIdentifier("budgets.period")
            arrow("chevron.right", label: "Next month", isEnabled: !isCurrentPeriod) { onShift(1) }
        }
        .padding(.bottom, -DS.Spacing.s)
    }

    private func arrow(
        _ systemName: String, label: String, isEnabled: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(DS.Font.role(.label))
                .foregroundStyle(isEnabled ? DS.Colors.textPrimary : DS.Colors.textDisabled)
                .frame(width: DS.Size.iconButton, height: DS.Size.iconButton)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityLabel(label)
    }
}

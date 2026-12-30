import SwiftUI

struct PlanBudgetsCard: View {
    let rows: [BudgetsViewModel.Row]
    let pace: Double
    let onSelect: (BudgetsViewModel.Row) -> Void

    static let shownCount = 3

    var body: some View {
        VStack(spacing: 0) {
            ForEach(rows.prefix(Self.shownCount)) { row in
                Button {
                    HapticsEngine.shared.action()
                    onSelect(row)
                } label: {
                    PlanBudgetRow(row: row, pace: pace)
                }
                .buttonStyle(.dsPressable)
            }
        }
        .padding(.vertical, DS.Spacing.s)
        .dsSurfaceCard()
    }
}

private struct PlanBudgetRow: View {
    let row: BudgetsViewModel.Row
    let pace: Double

    private var isOver: Bool { row.status == .over }

    var body: some View {
        HStack(spacing: DS.Spacing.m) {
            CategoryAvatar(
                imageData: row.imageData,
                icon: row.icon,
                colorHex: row.colorHex,
                size: DS.Size.rowIcon
            )
            VStack(spacing: DS.Spacing.s) {
                HStack(alignment: .firstTextBaseline, spacing: DS.Spacing.s) {
                    Text(row.name)
                        .font(DS.Font.role(.body))
                        .foregroundStyle(DS.Colors.textPrimary)
                    Spacer(minLength: 0)
                    left
                        .layoutPriority(1)
                }
                PaceBar(ratio: row.barRatio, overshoot: row.overshoot, isOver: isOver, pace: pace)
                HStack(spacing: DS.Spacing.s) {
                    Text(row.usedText)
                    Spacer(minLength: 0)
                    if let perDay = row.perDayText { Text(perDay) }
                }
                .font(DS.Font.role(.caption))
                .monospacedDigit()
                .foregroundStyle(DS.Colors.textSecondary)
                .minimumScaleFactor(0.8)
            }
        }
        .lineLimit(1)
        .padding(.horizontal, DS.Spacing.m)
        .padding(.vertical, DS.Spacing.s)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var left: some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Spacing.xs) {
            Text(row.leftText)
                .font(DS.Font.role(.amount))
                .monospacedDigit()
                .foregroundStyle(isOver ? DS.Colors.spent : DS.Colors.textPrimary)
            Text(isOver ? "over" : "left")
                .font(DS.Font.role(.caption))
                .foregroundStyle(DS.Colors.textSecondary)
        }
    }
}

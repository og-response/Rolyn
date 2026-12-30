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
                    BudgetRow(row: row, pace: pace)
                }
                .buttonStyle(.dsPressable)
            }
        }
        .padding(.vertical, DS.Spacing.s)
        .dsSurfaceCard()
    }
}

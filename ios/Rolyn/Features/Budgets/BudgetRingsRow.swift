import SwiftUI

struct BudgetRingsRow: View {
    let rings: [HomeViewModel.BudgetRing]
    let onSelect: (HomeViewModel.BudgetRing) -> Void
    let onAdd: () -> Void

    private enum Layout {
        static let columns = 5
        static let spacing: CGFloat = 4
        static let stroke: CGFloat = 4
        static let icon: CGFloat = 46
        static let smallestArc = 0.02
    }

    var body: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: Layout.spacing) {
                ForEach(rings) { ring in
                    Button {
                        HapticsEngine.shared.keyTap()
                        onSelect(ring)
                    } label: {
                        item(ring)
                    }
                    .buttonStyle(.dsPressable)
                    .containerRelativeFrame(.horizontal, count: Layout.columns, spacing: Layout.spacing)
                    .accessibilityLabel("\(ring.name) budget")
                    .accessibilityValue("\(ring.leftText) left, \(ring.percentText) used")
                }
                if rings.count < Layout.columns {
                    addButton
                        .containerRelativeFrame(.horizontal, count: Layout.columns, spacing: Layout.spacing)
                }
            }
        }
        .contentMargins(.horizontal, DS.Spacing.margin, for: .scrollContent)
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }

    private func item(_ ring: HomeViewModel.BudgetRing) -> some View {
        VStack(spacing: 6) {
            ZStack {
                Circle()
                    .strokeBorder(DS.Colors.tray, lineWidth: Layout.stroke)
                Circle()
                    .inset(by: Layout.stroke / 2)
                    .trim(from: 0, to: max(Layout.smallestArc, ring.ratio))
                    .stroke(
                        ring.isOver ? DS.Colors.spent : Color(hex: TileGloss(hex: ring.colorHex).bottom),
                        style: StrokeStyle(lineWidth: Layout.stroke, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                CategoryAvatar(
                    imageData: ring.imageData,
                    icon: ring.icon,
                    colorHex: ring.colorHex,
                    size: Layout.icon,
                    cornerRadius: Layout.icon / 2
                )
            }
            .frame(width: DS.Size.budgetRing, height: DS.Size.budgetRing)

            VStack(spacing: 0) {
                Text(ring.leftText)
                    .font(DS.Font.system(size: 13, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(ring.isOver ? DS.Colors.spent : DS.Colors.textPrimary)
                Text(ring.name)
                    .font(DS.Font.system(size: 12))
                    .foregroundStyle(DS.Colors.textTertiary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }

    private var addButton: some View {
        Button {
            HapticsEngine.shared.keyTap()
            onAdd()
        } label: {
            VStack(spacing: 6) {
                Image(systemName: "plus")
                    .font(DS.Font.system(size: 18, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .frame(width: DS.Size.budgetRing, height: DS.Size.budgetRing)
                    .background(DS.Colors.tray, in: Circle())
                Text("Budget")
                    .font(DS.Font.system(size: 12))
                    .foregroundStyle(DS.Colors.textTertiary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.dsPressable)
        .accessibilityLabel("New budget")
    }
}

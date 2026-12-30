import SwiftUI

struct BudgetRingsRow: View {
    let rings: [HomeViewModel.BudgetRing]
    let onSelect: (HomeViewModel.BudgetRing) -> Void
    let onAdd: () -> Void

    private enum Layout {
        static let columns = 5
        static let stroke: CGFloat = 4
        static let icon: CGFloat = 48
        static let smallestArc = 0.02
    }

    var body: some View {
        VStack(spacing: DS.Spacing.s) {
            HomeSectionHeader(title: "Left in budgets")
            row
                .clipShape(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
                .dsSurfaceCard()
        }
        .padding(.horizontal, DS.Spacing.margin)
    }

    @ViewBuilder
    private var row: some View {
        if rings.count > Layout.columns {
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: DS.Spacing.xs) {
                    ForEach(rings) { ring in
                        button(ring)
                            .containerRelativeFrame(.horizontal, count: Layout.columns, spacing: DS.Spacing.xs)
                    }
                }
            }
            .contentMargins(.horizontal, DS.Spacing.s, for: .scrollContent)
            .contentMargins(.vertical, DS.Spacing.m, for: .scrollContent)
            .scrollIndicators(.hidden)
        } else {
            HStack(alignment: .top, spacing: DS.Spacing.xs) {
                ForEach(rings, content: button)
                if rings.count < Layout.columns { addButton }
                ForEach(rings.count + 1..<max(rings.count + 1, Layout.columns), id: \.self) { _ in
                    Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                }
            }
            .padding(.horizontal, DS.Spacing.s)
            .padding(.vertical, DS.Spacing.m)
        }
    }

    private func button(_ ring: HomeViewModel.BudgetRing) -> some View {
        Button {
            HapticsEngine.shared.keyTap()
            onSelect(ring)
        } label: {
            item(ring)
        }
        .buttonStyle(.dsPressable)
        .accessibilityLabel("\(ring.name) budget")
        .accessibilityValue("\(ring.leftText) left, \(ring.percentText) used")
    }

    private func item(_ ring: HomeViewModel.BudgetRing) -> some View {
        VStack(spacing: DS.Spacing.s) {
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
                    cornerRadius: Layout.icon / 2,
                    isQuiet: true
                )
            }
            .frame(width: DS.Size.budgetRing, height: DS.Size.budgetRing)

            VStack(spacing: 0) {
                Text(ring.leftText)
                    .font(DS.Font.role(.caption).weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(ring.isOver ? DS.Colors.spent : DS.Colors.textPrimary)
                Text(ring.name)
                    .font(DS.Font.role(.tag))
                    .foregroundStyle(DS.Colors.textTertiary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.65)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }

    private var addButton: some View {
        Button {
            HapticsEngine.shared.keyTap()
            onAdd()
        } label: {
            VStack(spacing: DS.Spacing.s) {
                Image(systemName: "plus")
                    .font(DS.Font.role(.headline))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .frame(width: DS.Size.budgetRing, height: DS.Size.budgetRing)
                    .background(DS.Colors.tray, in: Circle())
                Text("Budget")
                    .font(DS.Font.role(.tag))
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

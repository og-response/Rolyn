import SwiftUI

struct BudgetRingsRow: View {
    let rings: [HomeViewModel.BudgetRing]
    let onSelect: (HomeViewModel.BudgetRing) -> Void
    let onAdd: () -> Void

    private enum Layout {
        static let columns = 5
        static let stroke: CGFloat = 5
        static let smallestArc = 0.02
        static let smallestText = 0.6
        static let fullLapOpacity = 0.22
    }

    private var overText: String {
        let count = rings.filter(\.isOver).count
        return count == 0 ? "" : "\(count) over"
    }

    var body: some View {
        VStack(spacing: DS.Spacing.s) {
            HomeSectionHeader(title: "Left in budgets", detail: overText)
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
                HStack(alignment: .top, spacing: 0) {
                    ForEach(rings) { ring in
                        button(ring)
                            .containerRelativeFrame(.horizontal, count: Layout.columns, spacing: 0)
                    }
                }
            }
            .contentMargins(.horizontal, DS.Spacing.s, for: .scrollContent)
            .contentMargins(.vertical, DS.Spacing.m, for: .scrollContent)
            .scrollIndicators(.hidden)
        } else {
            HStack(alignment: .top, spacing: 0) {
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
                    .strokeBorder(
                        ring.isOver ? DS.Colors.spent.opacity(Layout.fullLapOpacity) : DS.Colors.tray,
                        lineWidth: Layout.stroke
                    )
                Circle()
                    .inset(by: Layout.stroke / 2)
                    .trim(from: 0, to: max(Layout.smallestArc, ring.isOver ? ring.overshoot : ring.ratio))
                    .stroke(
                        ring.isOver ? DS.Colors.spent : DS.Colors.leaf,
                        style: StrokeStyle(lineWidth: Layout.stroke, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                CategoryAvatar(
                    imageData: ring.imageData,
                    icon: ring.icon,
                    colorHex: ring.colorHex,
                    size: DS.Size.rowIcon,
                    cornerRadius: DS.Size.rowIcon / 2,
                    isQuiet: true
                )
            }
            .frame(width: DS.Size.budgetRing, height: DS.Size.budgetRing)

            VStack(spacing: 0) {
                line(ring.leftText, role: .label)
                    .monospacedDigit()
                    .foregroundStyle(ring.isOver ? DS.Colors.spent : DS.Colors.textPrimary)
                    .padding(.horizontal, DS.Spacing.xs)
                line(ring.name, role: .tag)
                    .foregroundStyle(DS.Colors.textSecondary)
            }
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }

    private func line(_ text: String, role: DS.Font.Role) -> some View {
        Text(verbatim: " ")
            .frame(maxWidth: .infinity)
            .overlay {
                Text(text)
                    .lineLimit(1)
                    .minimumScaleFactor(Layout.smallestText)
            }
            .font(DS.Font.role(role))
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
                    .foregroundStyle(DS.Colors.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.dsPressable)
        .accessibilityLabel("New budget")
    }
}

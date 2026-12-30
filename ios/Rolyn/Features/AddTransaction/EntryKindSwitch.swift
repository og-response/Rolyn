import SwiftUI

struct EntryKindSwitch: View {
    let viewModel: AddTransactionViewModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var thumb

    private static let kinds: [(kind: AddTransactionViewModel.EntryKind, title: String, identifier: String)] = [
        (.expense, "Expense", "add.kind.expense"),
        (.income, "Income", "add.kind.income"),
        (.transfer, "Transfer", "add.kind.transfer"),
    ]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Self.kinds, id: \.identifier) { item in
                segment(item.kind, title: item.title)
                    .accessibilityIdentifier(item.identifier)
            }
        }
        .padding(DS.Spacing.xs)
        .frame(height: DS.Size.iconButton)
        .dsControlGlass(in: Capsule(), tint: DS.Colors.tray)
        .animation(reduceMotion ? nil : DS.Motion.spring, value: viewModel.kind)
        .accessibilityElement(children: .contain)
    }

    private func segment(_ kind: AddTransactionViewModel.EntryKind, title: String) -> some View {
        let isSelected = viewModel.kind == kind
        return Button {
            guard !isSelected else { return }
            viewModel.kind = kind
            HapticsEngine.shared.action()
        } label: {
            Text(title)
                .font(DS.Font.role(.label))
                .foregroundStyle(isSelected ? DS.Colors.textPrimary : DS.Colors.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .background {
                    if isSelected {
                        Capsule()
                            .fill(DS.Colors.trayThumb)
                            .matchedGeometryEffect(id: "thumb", in: thumb)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

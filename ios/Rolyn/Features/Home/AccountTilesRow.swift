import SwiftUI

struct AccountTilesRow: View {
    let accounts: [HomeBalanceModel.BalanceCardModel]
    let focusedId: String
    let onSelect: (HomeBalanceModel.BalanceCardModel) -> Void
    let onEdit: (HomeBalanceModel.BalanceCardModel) -> Void
    let onAdjust: (HomeBalanceModel.BalanceCardModel) -> Void
    let onAdd: () -> Void

    private enum Layout {
        static let columns = 3
        static let spacing: CGFloat = 8
        static let icon: CGFloat = 32
        static let height: CGFloat = 104
    }

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Layout.spacing) {
                ForEach(accounts) { account in
                    tile(account)
                        .containerRelativeFrame(.horizontal, count: Layout.columns, spacing: Layout.spacing)
                }
                addTile
                    .containerRelativeFrame(.horizontal, count: Layout.columns, spacing: Layout.spacing)
            }
            .scrollTargetLayout()
        }
        .contentMargins(.horizontal, DS.Spacing.margin, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    private func tile(_ account: HomeBalanceModel.BalanceCardModel) -> some View {
        let isFocused = account.id == focusedId
        return Button {
            HapticsEngine.shared.keyTap()
            onSelect(account)
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                CategoryAvatar(
                    imageData: account.imageData,
                    icon: account.iconAsset.isEmpty ? "banknote.fill" : account.iconAsset,
                    colorHex: account.iconColorHex,
                    size: Layout.icon
                )
                Spacer(minLength: 8)
                Text(account.title)
                    .font(DS.Font.system(size: 13))
                    .foregroundStyle(DS.Colors.textTertiary)
                Text(account.balanceWhole + account.balanceFraction)
                    .font(DS.Font.system(size: 15, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(DS.Colors.textPrimary)
                    .minimumScaleFactor(0.7)
            }
            .lineLimit(1)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: Layout.height)
            .dsSurfaceCard(cornerRadius: DS.Radius.tile)
            .overlay {
                if isFocused {
                    RoundedRectangle(cornerRadius: DS.Radius.tile, style: .continuous)
                        .strokeBorder(DS.Colors.leaf, lineWidth: 2)
                }
            }
        }
        .buttonStyle(.dsPressable)
        .contextMenu {
            Button("Adjust balance", systemImage: "plusminus") { onAdjust(account) }
            Button("Edit account", systemImage: "square.and.pencil") { onEdit(account) }
        }
        .accessibilityAddTraits(isFocused ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("home.account")
    }

    private var addTile: some View {
        Button {
            HapticsEngine.shared.action()
            onAdd()
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: "plus")
                    .font(DS.Font.system(size: 15, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .frame(width: Layout.icon, height: Layout.icon)
                    .background(DS.Colors.tray, in: Circle())
                Spacer(minLength: 8)
                Text("New account")
                    .font(DS.Font.system(size: 13))
                    .foregroundStyle(DS.Colors.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: Layout.height)
            .dsSurfaceCard(cornerRadius: DS.Radius.tile)
        }
        .buttonStyle(.dsPressable)
        .accessibilityLabel("New account")
    }
}

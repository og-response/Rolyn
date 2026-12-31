import SwiftUI

struct AccountTilesRow: View {
    let accounts: [HomeBalanceModel.BalanceCardModel]
    let focusedId: String
    let onSelect: (HomeBalanceModel.BalanceCardModel) -> Void
    let onEdit: (HomeBalanceModel.BalanceCardModel) -> Void
    let onAdjust: (HomeBalanceModel.BalanceCardModel) -> Void
    let onAdd: () -> Void

    @State private var position = ScrollPosition(idType: String.self)
    @Environment(\.horizontalSizeClass) private var width

    private enum Layout {
        static let height: CGFloat = 112
    }

    private var tiles: (columns: Int, span: Int) { width == .regular ? (4, 1) : (5, 2) }

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: DS.Spacing.s) {
                ForEach(accounts) { account in
                    tile(account)
                        .containerRelativeFrame(
                            .horizontal, count: tiles.columns, span: tiles.span, spacing: DS.Spacing.s
                        )
                }
                addTile
                    .containerRelativeFrame(
                        .horizontal, count: tiles.columns, span: tiles.span, spacing: DS.Spacing.s
                    )
            }
            .scrollTargetLayout()
        }
        .contentMargins(.horizontal, DS.Spacing.margin, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition($position, anchor: .center)
        .onChange(of: focusedId, initial: true) { _, id in
            guard accounts.contains(where: { $0.id == id }) else { return }
            withAnimation(DS.Motion.spring) { position.scrollTo(id: id, anchor: .center) }
        }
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
                    size: DS.Size.childIcon
                )
                Spacer(minLength: DS.Spacing.s)
                Text(account.title)
                    .font(DS.Font.role(.caption))
                    .foregroundStyle(DS.Colors.textTertiary)
                Text(account.balanceWhole + account.balanceFraction)
                    .font(DS.Font.role(.amount))
                    .monospacedDigit()
                    .foregroundStyle(DS.Colors.textPrimary)
                    .minimumScaleFactor(0.7)
            }
            .lineLimit(1)
            .padding(DS.Spacing.m)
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
                    .font(DS.Font.role(.label))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .frame(width: DS.Size.childIcon, height: DS.Size.childIcon)
                    .background(DS.Colors.tray, in: Circle())
                Spacer(minLength: DS.Spacing.s)
                Text("New account")
                    .font(DS.Font.role(.caption))
                    .foregroundStyle(DS.Colors.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(DS.Spacing.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: Layout.height)
            .dsSurfaceCard(cornerRadius: DS.Radius.tile)
        }
        .buttonStyle(.dsPressable)
        .accessibilityLabel("New account")
    }
}

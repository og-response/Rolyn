import SwiftUI

struct EntryTransferPanel: View {
    let viewModel: AddTransactionViewModel

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                row(title: "From", account: viewModel.selectedAccount, options: viewModel.accounts, isSource: true) {
                    viewModel.selectedAccountId = $0
                }
                RowSeparator(leadingInset: DS.Spacing.m + DS.Size.childIcon + DS.Spacing.s)
                row(
                    title: "To", account: viewModel.selectedDestinationAccount,
                    options: viewModel.destinationAccounts, isSource: false
                ) { viewModel.selectedDestinationAccountId = $0 }
            }
            .dsSurfaceCard()

            if let message = viewModel.transferUnavailableMessage {
                Text(message)
                    .font(DS.Font.role(.caption))
                    .foregroundStyle(DS.Colors.spent)
                    .frame(height: Self.footerHeight)
            } else if let rate = viewModel.transferRateText {
                rateRow(rate)
                    .frame(height: Self.footerHeight)
            }
        }
    }

    private func row(
        title: String,
        account: Account?,
        options: [Account],
        isSource: Bool,
        onSelect: @escaping (UUID) -> Void
    ) -> some View {
        HStack(spacing: DS.Spacing.s) {
            Menu {
                if options.isEmpty {
                    Text("No available accounts")
                } else {
                    ForEach(options) { option in
                        Button(option.name) { onSelect(option.id) }
                    }
                }
            } label: {
                HStack(spacing: DS.Spacing.s) {
                    CategoryAvatar(
                        imageData: account?.imageData,
                        icon: account.flatMap { $0.iconAsset.isEmpty ? nil : $0.iconAsset } ?? "creditcard",
                        colorHex: account?.iconColorHex ?? 0x8E8E93,
                        size: DS.Size.childIcon
                    )
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title)
                            .font(DS.Font.role(.caption))
                            .foregroundStyle(DS.Colors.textTertiary)
                        Text(account?.name ?? "Select account")
                            .font(DS.Font.role(.label))
                            .foregroundStyle(DS.Colors.textPrimary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if !viewModel.isCrossCurrency {
                        Image(systemName: "chevron.up.chevron.down")
                            .font(DS.Font.role(.caption))
                            .foregroundStyle(DS.Colors.textTertiary)
                    }
                }
                .contentShape(Rectangle())
            }
            .disabled(options.isEmpty)

            if viewModel.isCrossCurrency { amount(isSource: isSource) }
        }
        .padding(.horizontal, DS.Spacing.m)
        .frame(height: Self.rowHeight)
    }

    private static let rowHeight: CGFloat = 56
    private static let footerHeight = DS.Spacing.xl

    private func amount(isSource: Bool) -> some View {
        let isActive = viewModel.isEditingReceived != isSource
        return Button {
            withAnimation(DS.Motion.quick) { viewModel.isEditingReceived = !isSource }
            HapticsEngine.shared.keyTap()
        } label: {
            Text(viewModel.transferAmountText(isSource: isSource))
                .font(DS.Font.role(.label))
                .monospacedDigit()
                .foregroundStyle(isActive ? DS.Colors.onForest : DS.Colors.textPrimary)
                .lineLimit(1)
                .padding(.horizontal, DS.Spacing.m)
                .frame(height: DS.Size.chip)
                .background(isActive ? DS.Colors.forest : DS.Colors.tray, in: Capsule())
                .frame(height: DS.Size.iconButton)
                .contentShape(Rectangle())
        }
        .buttonStyle(.dsPressable)
        .accessibilityLabel(isSource ? "Sent amount" : "Received amount")
        .accessibilityValue(viewModel.transferAmountText(isSource: isSource))
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityIdentifier(isSource ? "add.transfer.sent" : "add.transfer.received")
    }

    private func rateRow(_ text: String) -> some View {
        HStack(spacing: DS.Spacing.s) {
            Text(text)
                .font(DS.Font.role(.caption))
                .monospacedDigit()
                .foregroundStyle(DS.Colors.textSecondary)
                .accessibilityIdentifier("add.transfer.rate")
            Spacer(minLength: 0)
            if viewModel.canUseOfficialRate {
                Button("Use bank rate") {
                    viewModel.useOfficialRate()
                    HapticsEngine.shared.action()
                }
                .font(DS.Font.role(.label))
                .foregroundStyle(DS.Colors.accent)
                .buttonStyle(.plain)
                .accessibilityIdentifier("add.transfer.useRate")
            }
        }
        .padding(.horizontal, DS.Spacing.m)
    }
}

import SwiftUI

struct EntryChips: View {
    @Bindable var viewModel: AddTransactionViewModel
    let onNeedsPro: () -> Void

    var body: some View {
        GlassEffectContainer(spacing: DS.Spacing.s) {
            HStack(spacing: DS.Spacing.s) {
                Button { viewModel.showDatePicker = true } label: {
                    EntryChip(systemName: "calendar", title: viewModel.dateText)
                }
                .accessibilityLabel("Date")
                .accessibilityValue(viewModel.dateText)
                .accessibilityIdentifier("add.date")
                .entryChipGlass()

                if viewModel.kind == .transfer {
                    swapButton
                } else {
                    accountMenu
                    if !viewModel.isEditing { repeatMenu }
                }
            }
            .buttonStyle(.plain)
        }
        .frame(height: DS.Size.iconButton)
    }

    private var accountMenu: some View {
        Menu {
            Picker("Account", selection: Binding(
                get: { viewModel.selectedAccount?.id },
                set: { viewModel.selectedAccountId = $0 }
            )) {
                ForEach(viewModel.accounts) { account in
                    Text(account.name).tag(Optional(account.id))
                }
            }
        } label: {
            EntryChip(systemName: "creditcard", title: viewModel.selectedAccount?.name ?? "—")
        }
        .accessibilityLabel("Account")
        .accessibilityValue(viewModel.selectedAccount?.name ?? "")
        .accessibilityIdentifier("add.account")
        .entryChipGlass()
    }

    private var repeatMenu: some View {
        Menu {
            option("Don't repeat", .none)
            option("Monthly", .monthly)
            option("Yearly", .yearly)
        } label: {
            EntryChip(systemName: "repeat", title: repeatTitle, isActive: viewModel.recurrence != .none)
        }
        .accessibilityLabel("Repeat")
        .accessibilityValue(viewModel.recurrence == .none ? "Off" : repeatTitle)
        .accessibilityIdentifier("add.repeat")
        .entryChipGlass(isActive: viewModel.recurrence != .none)
    }

    private var swapButton: some View {
        Button {
            withAnimation(DS.Motion.snappy) { viewModel.swapTransferAccounts() }
            HapticsEngine.shared.action()
        } label: {
            EntryChip(systemName: "arrow.up.arrow.down", title: "Swap")
        }
        .disabled(viewModel.selectedDestinationAccount == nil)
        .accessibilityLabel("Swap transfer accounts")
        .entryChipGlass()
    }

    private var repeatTitle: String {
        switch viewModel.recurrence {
        case .none: "Repeat"
        case .monthly: "Monthly"
        case .yearly: "Yearly"
        }
    }

    private func option(_ title: String, _ value: AddTransactionViewModel.Recurrence) -> some View {
        Button {
            HapticsEngine.shared.keyTap()
            Task {
                if value != .none, viewModel.recurrence == .none, !(await viewModel.canAddRecurring()) {
                    onNeedsPro()
                    return
                }
                viewModel.recurrence = value
            }
        } label: {
            if viewModel.recurrence == value {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }
}

extension View {
    func entryChipGlass(isActive: Bool = false) -> some View {
        dsControlGlass(
            in: Capsule().inset(by: (DS.Size.iconButton - DS.Size.chip) / 2),
            tint: isActive ? DS.Colors.forest : nil
        )
    }
}

struct EntryChip: View {
    let systemName: String
    let title: String
    var isActive = false

    var body: some View {
        HStack(spacing: DS.Spacing.s) {
            Image(systemName: systemName)
                .imageScale(.small)
            Text(title)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .font(DS.Font.role(.label))
        .foregroundStyle(isActive ? DS.Colors.onForest : DS.Colors.textPrimary)
        .padding(.horizontal, DS.Spacing.m)
        .frame(height: DS.Size.iconButton)
        .contentShape(Rectangle())
    }
}

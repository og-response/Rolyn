import SwiftUI

struct AdjustBalanceView: View {
    @State private var viewModel: AdjustBalanceViewModel
    @Environment(\.dismiss) private var dismiss
    private let onSaved: (Transaction) -> Void
    private let onDelete: ((UUID) -> Void)?

    init(
        deps: AppDependencies,
        account: Account,
        editing: Transaction? = nil,
        onSaved: @escaping (Transaction) -> Void,
        onDelete: ((UUID) -> Void)? = nil
    ) {
        _viewModel = State(initialValue: AdjustBalanceViewModel(deps: deps, account: account, editing: editing))
        self.onSaved = onSaved
        self.onDelete = onDelete
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AuraBackground()
                ScrollView {
                    VStack(spacing: 16) {
                        amount
                        details
                        Text("Stays out of spending, income and budgets.")
                            .font(DS.Font.system(size: 13.5))
                            .foregroundStyle(DS.Colors.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 4)
                    }
                    .padding(.horizontal, DS.Spacing.margin)
                    .padding(.top, 8)
                    .padding(.bottom, 16)
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.immediately)
                .safeAreaInset(edge: .bottom, spacing: 0) { entry }
            }
            .navigationTitle(viewModel.editing == nil ? "Adjust balance" : "Balance adjustment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(DS.Font.system(size: 16, weight: .semibold))
                            .foregroundStyle(DS.Colors.textPrimary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close")
                }
                if let editing = viewModel.editing, let onDelete {
                    ToolbarItem(placement: .destructiveAction) {
                        Button(role: .destructive) {
                            onDelete(editing.id)
                            dismiss()
                        } label: {
                            Image(systemName: "trash")
                                .font(DS.Font.system(size: 16, weight: .semibold))
                                .foregroundStyle(DS.Colors.spent)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Delete adjustment")
                    }
                }
            }
            .task(id: viewModel.day) { await viewModel.load() }
        }
    }

    private var amount: some View {
        VStack(spacing: 6) {
            Text("\(viewModel.account.name) really has")
                .font(DS.Font.system(size: 15, weight: .medium))
                .foregroundStyle(DS.Colors.textSecondary)
                .lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text((viewModel.isNegative ? "−" : "") + viewModel.amountText)
                    .font(DS.Font.system(size: 48, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(DS.Colors.textPrimary)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                Text(viewModel.currencySymbol)
                    .font(DS.Font.system(size: 22, weight: .semibold, design: .rounded))
                    .foregroundStyle(DS.Colors.textTertiary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("adjust.amount")
            Text("Rolyn shows \(viewModel.recordedText)")
                .font(DS.Font.system(size: 14, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(DS.Colors.textTertiary)
        }
        .frame(maxWidth: .infinity)
    }

    private var preview: some View {
        Group {
            if let message = viewModel.errorMessage {
                Text(message)
                    .foregroundStyle(DS.Colors.spent)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let difference = viewModel.differenceText {
                HStack {
                    Text("Adjustment")
                        .foregroundStyle(DS.Colors.textSecondary)
                    Spacer(minLength: 12)
                    Text(difference)
                        .monospacedDigit()
                        .foregroundStyle(DS.Colors.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("adjust.difference")
            } else {
                Text("Nothing to adjust yet")
                    .foregroundStyle(DS.Colors.textTertiary)
            }
        }
        .font(DS.Font.system(size: 17, weight: .semibold))
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
    }

    private var details: some View {
        VStack(spacing: 0) {
            preview
            DS.Colors.separator.frame(height: 1).padding(.leading, 16)
            DatePicker(
                "Date",
                selection: Binding(get: { viewModel.day }, set: { viewModel.day = $0 }),
                in: ...viewModel.latestDay,
                displayedComponents: .date
            )
            .font(DS.Font.system(size: 17, weight: .medium))
            .foregroundStyle(DS.Colors.textPrimary)
            .tint(DS.Colors.accent)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(minHeight: 56)
            DS.Colors.separator.frame(height: 1).padding(.leading, 16)
            TextField(
                "",
                text: Binding(get: { viewModel.note }, set: { viewModel.note = $0 }),
                prompt: Text("Note").foregroundStyle(DS.Colors.textTertiary)
            )
            .font(DS.Font.system(size: 17))
            .foregroundStyle(DS.Colors.textPrimary)
            .padding(.horizontal, 16)
            .frame(minHeight: 56)
            .accessibilityIdentifier("adjust.note")
        }
        .dsSurfaceCard(cornerRadius: DS.Radius.pill)
    }

    private var entry: some View {
        VStack(spacing: 14) {
            Button {
                viewModel.isNegative.toggle()
                HapticsEngine.shared.keyTap()
            } label: {
                Label(
                    viewModel.isNegative ? "Below zero" : "Above zero",
                    systemImage: viewModel.isNegative ? "minus" : "plus"
                )
                .font(DS.Font.system(size: 15, weight: .semibold))
                .foregroundStyle(DS.Colors.textPrimary)
                .padding(.horizontal, 18)
                .frame(minHeight: DS.Size.iconButton)
                .dsSurfaceCapsule(elevated: false)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Switches the sign of the balance")
            .accessibilityIdentifier("adjust.sign")
            NumberPad(
                engine: Binding(get: { viewModel.engine }, set: { viewModel.engine = $0 }),
                decimalSeparator: viewModel.decimalSeparator
            )
            Button("Save adjustment") {
                Task {
                    guard let saved = await viewModel.save() else { return }
                    HapticsEngine.shared.saved()
                    onSaved(saved)
                    dismiss()
                }
            }
            .buttonStyle(.dsPrimary)
            .disabled(!viewModel.canSave)
            .accessibilityIdentifier("adjust.save")
        }
        .padding(.horizontal, DS.Spacing.margin)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .background(DS.Colors.background)
    }
}

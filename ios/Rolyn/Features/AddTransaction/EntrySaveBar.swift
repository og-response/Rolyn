import SwiftUI

struct EntrySaveBar: View {
    @Bindable var viewModel: AddTransactionViewModel
    let isSaving: Bool
    let height: CGFloat
    let onSave: (Transaction) async -> Void

    var body: some View {
        HStack(spacing: DS.Spacing.s) {
            saveButton
            if !viewModel.isEditing { serialToggle }
        }
        .interactiveDismissDisabled(viewModel.canSave)
    }

    private var saveButton: some View {
        Button {
            guard !isSaving, let transaction = viewModel.makeTransaction() else { return }
            Task { await onSave(transaction) }
        } label: {
            SaveButtonFace(viewModel: viewModel)
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .contentShape(Capsule())
                .animation(DS.Motion.quick) { $0.opacity(viewModel.canSave || isSaving ? 1 : 0.4) }
        }
        .buttonStyle(.dsPressable)
        .disabled(!viewModel.canSave)
        .allowsHitTesting(!isSaving)
        .accessibilityIdentifier("add.save")
    }

    private var serialToggle: some View {
        let isOn = viewModel.keepOpenAfterSave
        return Button {
            viewModel.keepOpenAfterSave.toggle()
            HapticsEngine.shared.action()
        } label: {
            Image(systemName: "plus.square.on.square")
                .font(DS.Font.role(.headline))
                .foregroundStyle(isOn ? DS.Colors.onForest : DS.Colors.textPrimary)
                .frame(width: height, height: height)
                .background(isOn ? DS.Colors.forest : DS.Colors.keypadOp, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.dsPressable)
        .overlay(alignment: .topTrailing) {
            if viewModel.savedCount > 0 {
                Text("\(viewModel.savedCount)")
                    .font(DS.Font.role(.tag))
                    .monospacedDigit()
                    .foregroundStyle(DS.Colors.onBadge)
                    .padding(.horizontal, DS.Spacing.xs)
                    .frame(minWidth: DS.Spacing.m, minHeight: DS.Spacing.m)
                    .background(DS.Colors.badge, in: Capsule())
                    .contentTransition(.numericText(value: Double(viewModel.savedCount)))
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(DS.Motion.snappy, value: viewModel.savedCount)
        .animation(DS.Motion.snappy, value: isOn)
        .accessibilityLabel("Keep open for more entries")
        .accessibilityValue(isOn ? "On, \(viewModel.savedCount) added" : "Off")
        .accessibilityIdentifier("add.keepOpen")
    }
}

private struct SaveButtonFace: View {
    let viewModel: AddTransactionViewModel

    var body: some View {
        Capsule()
            .fill(DS.Colors.forest)
            .overlay {
                Text(title)
                    .font(DS.Font.role(.headline))
                    .monospacedDigit()
                    .foregroundStyle(DS.Colors.onForest)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, DS.Spacing.m)
            }
    }

    private var title: String {
        if viewModel.isEditing { return "Update" }
        if viewModel.keepOpenAfterSave { return "Save & next" }
        return viewModel.savingText.map { "Save \($0)" } ?? "Save"
    }
}

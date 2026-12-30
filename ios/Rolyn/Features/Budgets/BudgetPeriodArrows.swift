import SwiftUI

struct BudgetPeriodArrows: View {
    let title: String
    let canGoForward: Bool
    let identifier: String
    let onShift: (Int) -> Void

    var body: some View {
        HStack(spacing: 0) {
            arrow("chevron.left", label: "Previous month", isEnabled: true) { onShift(-1) }
            Text(title)
                .font(DS.Font.role(.label))
                .monospacedDigit()
                .foregroundStyle(DS.Colors.textSecondary)
                .lineLimit(1)
                .contentTransition(.opacity)
                .accessibilityIdentifier(identifier)
            arrow("chevron.right", label: "Next month", isEnabled: canGoForward) { onShift(1) }
        }
    }

    private func arrow(
        _ systemName: String, label: String, isEnabled: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(DS.Font.role(.label))
                .foregroundStyle(isEnabled ? DS.Colors.textPrimary : DS.Colors.textDisabled)
                .frame(width: DS.Size.iconButton, height: DS.Size.iconButton)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityLabel(label)
    }
}

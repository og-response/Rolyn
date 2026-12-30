import SwiftUI

struct EntryAmount: View {
    let viewModel: AddTransactionViewModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let text = viewModel.amountText
        let value = viewModel.amountValue
        let expression = viewModel.expressionText
        let motion = reduceMotion ? nil : DS.Motion.quick
        Color.clear
            .overlay {
                Text(text)
                    .font(DS.Font.role(.entry))
                    .tracking(-1.6)
                    .monospacedDigit()
                    .foregroundStyle(value == 0 ? DS.Colors.textTertiary : DS.Colors.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
                    .contentTransition(expression == nil || reduceMotion ? .identity : .numericText(value: value))
                    .animation(expression == nil ? nil : motion, value: text)
                    .overlay(alignment: .top) {
                        if let expression {
                            Text(expression)
                                .font(DS.Font.role(.title))
                                .monospacedDigit()
                                .foregroundStyle(DS.Colors.textSecondary)
                                .lineLimit(1)
                                .truncationMode(.head)
                                .fixedSize(horizontal: expression.count < Self.longExpression, vertical: true)
                                .offset(y: -DS.Spacing.m)
                                .transition(.opacity)
                        }
                    }
                    .offset(y: expression == nil ? 0 : DS.Spacing.s)
                    .animation(motion, value: expression == nil)
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: EntryBackdrop.endEditing)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Amount")
            .accessibilityValue(expression.map { "\($0), \(text)" } ?? text)
            .accessibilityIdentifier("add.amount")
    }

    private static let longExpression = 28
}

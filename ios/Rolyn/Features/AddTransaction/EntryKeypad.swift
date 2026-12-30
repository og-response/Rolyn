import SwiftUI

struct EntryKeypad: View, @MainActor Equatable {
    enum Key: Hashable {
        case digit(Int), comma, backspace
        case operation(CalculatorEngine.Op)
    }

    let keyHeight: CGFloat
    let decimalSeparator: String
    var hasOperations = true
    let onKey: (Key) -> Void

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.keyHeight == rhs.keyHeight && lhs.decimalSeparator == rhs.decimalSeparator
            && lhs.hasOperations == rhs.hasOperations
    }

    private static let rows: [[Key]] = [
        [.digit(1), .digit(2), .digit(3), .operation(.divide)],
        [.digit(4), .digit(5), .digit(6), .operation(.multiply)],
        [.digit(7), .digit(8), .digit(9), .operation(.subtract)],
        [.comma, .digit(0), .backspace, .operation(.add)],
    ]
    private static let digitColumns = 3

    private var columns: Int { hasOperations ? Self.digitColumns + 1 : Self.digitColumns }

    var body: some View {
        VStack(spacing: DS.Spacing.s) {
            ForEach(Self.rows, id: \.self) { row in
                HStack(spacing: DS.Spacing.s) {
                    ForEach(row.prefix(columns), id: \.self) { key in
                        EntryKeyButton(key: key, decimalSeparator: decimalSeparator) {
                            onKey(key)
                            HapticsEngine.shared.keyTap()
                        }
                        .frame(height: keyHeight)
                    }
                }
            }
        }
        .background { plates }
    }

    private var plates: some View {
        ZStack {
            Color.clear.dsSurface(
                in: KeyPlates(columns: 0..<Self.digitColumns, count: columns), fill: DS.Colors.keypadKey
            )
            if hasOperations {
                KeyPlates(columns: Self.digitColumns..<columns, count: columns).fill(DS.Colors.keypadOp)
            }
        }
        .accessibilityHidden(true)
    }
}

private struct KeyPlates: InsettableShape {
    let columns: Range<Int>
    let count: Int
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let gap = DS.Spacing.s
        let width = (rect.width - gap * CGFloat(count - 1)) / CGFloat(count), height = (rect.height - gap * 3) / 4
        var path = Path()
        for column in columns {
            for row in 0..<4 {
                let key = CGRect(
                    x: rect.minX + CGFloat(column) * (width + gap),
                    y: rect.minY + CGFloat(row) * (height + gap),
                    width: width, height: height
                ).insetBy(dx: inset, dy: inset)
                path.addRoundedRect(
                    in: key, cornerSize: CGSize(width: DS.Radius.key, height: DS.Radius.key), style: .continuous
                )
            }
        }
        return path
    }

    func inset(by amount: CGFloat) -> KeyPlates {
        KeyPlates(columns: columns, count: count, inset: inset + amount)
    }
}

private struct EntryKeyButton: View {
    let key: EntryKeypad.Key
    let decimalSeparator: String
    let onPress: () -> Void

    @State private var answeredTouch = false

    var body: some View {
        Button {
            if !answeredTouch { onPress() }
            answeredTouch = false
        } label: {
            label
                .foregroundStyle(DS.Colors.textPrimary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(EntryKeyStyle {
            answeredTouch = true
            onPress()
        })
        .accessibilityLabel(name)
        .accessibilityAction(.default, onPress)
    }

    @ViewBuilder
    private var label: some View {
        switch key {
        case .digit(let digit): Text("\(digit)").font(DS.Font.role(.key))
        case .comma: Text(decimalSeparator).font(DS.Font.role(.key))
        case .backspace: Image(systemName: "delete.left").font(DS.Font.role(.title))
        case .operation(let operation): Image(systemName: symbol(operation)).font(DS.Font.role(.title))
        }
    }

    private var name: String {
        switch key {
        case .digit(let digit): "\(digit)"
        case .comma: decimalSeparator
        case .backspace: "Delete"
        case .operation(.add): "Add"
        case .operation(.subtract): "Subtract"
        case .operation(.multiply): "Multiply"
        case .operation(.divide): "Divide"
        }
    }

    private func symbol(_ operation: CalculatorEngine.Op) -> String {
        switch operation {
        case .add: "plus"
        case .subtract: "minus"
        case .multiply: "multiply"
        case .divide: "divide"
        }
    }
}

private struct EntryKeyStyle: ButtonStyle {
    let onPress: () -> Void

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.88 : 1)
            .background(
                DS.Colors.textPrimary.opacity(configuration.isPressed ? 0.1 : 0),
                in: RoundedRectangle(cornerRadius: DS.Radius.key, style: .continuous)
            )
            .animation(configuration.isPressed ? nil : DS.Motion.spring, value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, isPressed in
                if isPressed { onPress() }
            }
    }
}

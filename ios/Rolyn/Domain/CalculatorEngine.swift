import Foundation

struct CalculatorEngine: Equatable {

    enum Op: Equatable {
        case add, subtract, multiply, divide

        var symbol: String {
            switch self {
            case .add: "+"
            case .subtract: "−"
            case .multiply: "×"
            case .divide: "÷"
            }
        }
    }

    private(set) var entry: String = "0"
    private var lhs: Decimal?
    private var pendingOp: Op?
    private var replaceEntry = true
    private var operands: [String] = []
    private var ops: [Op] = []

    private let maxIntegerDigits = 9
    private let maxFractionDigits = 2

    init() {}

    init(magnitudeOf money: Money) {
        let magnitude = Money.saturatedMagnitude(money.amountMinor)
        let exponent = max(0, money.currency.minorUnitExponent)
        let digits = String(magnitude)
        let split = max(0, digits.count - exponent)
        let whole = split == 0 ? "0" : String(digits.prefix(split))
        let fraction = String(repeating: "0", count: max(0, exponent - digits.count)) + digits.suffix(min(exponent, digits.count))
        for character in whole { inputDigit(character.wholeNumberValue ?? 0) }
        guard !fraction.allSatisfy({ $0 == "0" }) else { return }
        inputComma()
        for character in fraction { inputDigit(character.wholeNumberValue ?? 0) }
    }

    /// Amount editors accept at most nine integer and two fractional digits.
    /// Arithmetic must honor the same boundary: otherwise multiplying two
    /// valid entries can create a value that later traps at the Money bridge.
    private static let maximumMagnitude = Decimal(string: "999999999.99")!

    mutating func inputDigit(_ digit: Int) {
        guard (0...9).contains(digit) else { return }
        if replaceEntry {
            entry = "\(digit)"
            replaceEntry = false
            return
        }
        let parts = entry.split(separator: ",", omittingEmptySubsequences: false)
        if parts.count == 2 {
            guard parts[1].count < maxFractionDigits else { return }
        } else {
            guard parts[0].count < maxIntegerDigits || entry == "0" else { return }
        }
        if entry == "0" {
            entry = "\(digit)"
        } else {
            entry.append("\(digit)")
        }
    }

    mutating func inputComma() {
        if replaceEntry {
            entry = "0,"
            replaceEntry = false
            return
        }
        guard !entry.contains(",") else { return }
        entry.append(",")
    }

    mutating func backspace() {
        if replaceEntry {
            entry = "0"
            replaceEntry = false
            return
        }
        entry.removeLast()
        if entry.isEmpty || entry == "-" { entry = "0" }
    }

    mutating func clear() {
        self = CalculatorEngine()
    }

    mutating func apply(_ op: Op) {
        if pendingOp != nil, replaceEntry {
            ops[ops.count - 1] = op
        } else {
            if pendingOp != nil, let lhs {
                let result = Self.evaluate(lhs, entryDecimal, pendingOp!)
                self.lhs = result
                operands.append(entry)
                entry = Self.format(result)
            } else {
                lhs = entryDecimal
                operands = [entry]
            }
            ops.append(op)
        }
        pendingOp = op
        replaceEntry = true
    }

    mutating func equals() {
        guard let lhs, let op = pendingOp else { return }
        let result = Self.evaluate(lhs, entryDecimal, op)
        entry = Self.format(result)
        self.lhs = nil
        pendingOp = nil
        operands = []
        ops = []
        replaceEntry = true
    }

    mutating func percent() {
        let result = Self.bounded(entryDecimal / 100)
        entry = Self.format(result)
    }

    var entryDecimal: Decimal {
        Decimal(string: entry.replacingOccurrences(of: ",", with: ".")) ?? 0
    }

    var committedValue: Decimal {
        if let lhs, let op = pendingOp {
            return Self.evaluate(lhs, entryDecimal, op)
        }
        return entryDecimal
    }

    /// The whole chain as typed — "55 × 55 + 55" — while an operator is
    /// pending, so the person sees what they entered rather than a running
    /// fold. Nil for a plain number.
    var expressionText: String? { expressionText(decimal: ",") }

    func expressionText(decimal: String) -> String? {
        guard pendingOp != nil else { return nil }
        var text = zip(operands, ops).map { "\(Self.group($0, decimal: decimal)) \($1.symbol)" }.joined(separator: " ")
        if !replaceEntry { text += " " + displayText(decimal: decimal) }
        return text
    }

    var resultText: String { resultText(decimal: ",") }

    func resultText(decimal: String) -> String { Self.group(Self.format(committedValue), decimal: decimal) }

    var displayText: String { displayText(decimal: ",") }

    func displayText(decimal: String) -> String { Self.group(entry, decimal: decimal) }

    static func decimalSeparator(for currency: Currency, locale: Locale = .current) -> String {
        currency.code == "PLN" || locale.decimalSeparator != "." ? "," : "."
    }

    private static func group(_ entry: String, decimal: String) -> String {
        let parts = entry.split(separator: ",", omittingEmptySubsequences: false)
        var integer = String(parts[0])
        let negative = integer.hasPrefix("-")
        if negative { integer.removeFirst() }
        var grouped = ""
        for (i, ch) in integer.reversed().enumerated() {
            if i > 0 && i % 3 == 0 { grouped.append(decimal == "." ? "," : " ") }
            grouped.append(ch)
        }
        var result = String(grouped.reversed())
        if negative { result = "-" + result }
        if parts.count == 2 { result += decimal + parts[1] }
        return result
    }

    var hasPendingOperation: Bool { pendingOp != nil }

    // MARK: - Private

    private static func evaluate(_ l: Decimal, _ r: Decimal, _ op: Op) -> Decimal {
        let result: Decimal = switch op {
        case .add: l + r
        case .subtract: l - r
        case .multiply: l * r
        case .divide: r == 0 ? l : l / r
        }
        return bounded(result)
    }

    private static func bounded(_ value: Decimal) -> Decimal {
        guard !value.isNaN else { return 0 }
        return min(max(value, -maximumMagnitude), maximumMagnitude)
    }

    private static func format(_ value: Decimal) -> String {
        var v = value
        var rounded = Decimal()
        NSDecimalRound(&rounded, &v, 2, .plain)
        var s = "\(rounded)".replacingOccurrences(of: ".", with: ",")
        if s.contains(",") {
            while s.hasSuffix("0") { s.removeLast() }
            if s.hasSuffix(",") { s.removeLast() }
        }
        return s.isEmpty ? "0" : s
    }
}

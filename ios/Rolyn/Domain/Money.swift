import Foundation

struct Currency: Hashable, Codable, Sendable {
    let code: String
    let minorUnitExponent: Int

    static let pln = Currency(code: "PLN", minorUnitExponent: 2)
    static let eur = Currency(code: "EUR", minorUnitExponent: 2)
    static let usd = Currency(code: "USD", minorUnitExponent: 2)
}

struct Money: Hashable, Codable, Sendable {
    var amountMinor: Int
    let currency: Currency

    init(amountMinor: Int, currency: Currency) {
        self.amountMinor = amountMinor
        self.currency = currency
    }

    init(decimal: Decimal, currency: Currency) {
        // Kept for source compatibility with UI code whose input is already
        // bounded. Domain ingestion must use `init(validating:currency:)` so an
        // out-of-range value is rejected instead of becoming `Int.min` through
        // NSDecimalNumber.intValue.
        precondition(
            Money.minorUnits(decimal: decimal, currency: currency) != nil,
            "Money: decimal amount is outside the representable minor-unit range"
        )
        self.amountMinor = Money.minorUnits(decimal: decimal, currency: currency)!
        self.currency = currency
    }

    init?(validating decimal: Decimal, currency: Currency) {
        guard let amountMinor = Money.minorUnits(decimal: decimal, currency: currency) else {
            return nil
        }
        self.amountMinor = amountMinor
        self.currency = currency
    }

    var decimalValue: Decimal {
        Decimal(amountMinor) / Money.pow10(currency.minorUnitExponent)
    }

    var isNegative: Bool { amountMinor < 0 }

    /// Absolute minor units without `abs(Int.min)`'s runtime trap. `Int.min`
    /// cannot have a positive `Int` counterpart, so corrupted legacy data is
    /// conservatively capped while new input is rejected by the validating
    /// decimal initializer.
    var magnitudeMinor: Int {
        Self.saturatedMagnitude(amountMinor)
    }

    var negated: Money {
        Money(
            amountMinor: amountMinor == .min ? .max : -amountMinor,
            currency: currency
        )
    }

    static func + (l: Money, r: Money) -> Money {
        precondition(l.currency == r.currency, "Money: currency mismatch \(l.currency.code) + \(r.currency.code)")
        return Money(
            amountMinor: saturatedAdd(l.amountMinor, r.amountMinor),
            currency: l.currency
        )
    }

    static func - (l: Money, r: Money) -> Money {
        precondition(l.currency == r.currency, "Money: currency mismatch \(l.currency.code) - \(r.currency.code)")
        return Money(
            amountMinor: saturatedSubtract(l.amountMinor, r.amountMinor),
            currency: l.currency
        )
    }

    static func zero(_ currency: Currency) -> Money { Money(amountMinor: 0, currency: currency) }

    private static func pow10(_ exp: Int) -> Decimal {
        var result = Decimal(1)
        for _ in 0..<exp { result *= 10 }
        return result
    }

    private static func minorUnits(decimal: Decimal, currency: Currency) -> Int? {
        // CurrencyCatalog currently ranges from 0 to 3. Bounding the exponent
        // also prevents a malformed imported Currency from causing a huge loop.
        guard (0...18).contains(currency.minorUnitExponent), !decimal.isNaN else { return nil }
        var scaled = decimal * pow10(currency.minorUnitExponent)
        guard !scaled.isNaN else { return nil }
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
        let number = NSDecimalNumber(decimal: rounded)
        guard number != .notANumber,
              number.compare(NSDecimalNumber(value: Int64.min)) != .orderedAscending,
              number.compare(NSDecimalNumber(value: Int64.max)) != .orderedDescending else {
            return nil
        }
        return number.intValue
    }

    static func saturatedAdd(_ lhs: Int, _ rhs: Int) -> Int {
        let (value, overflow) = lhs.addingReportingOverflow(rhs)
        guard overflow else { return value }
        return rhs >= 0 ? .max : .min
    }

    static func saturatedMagnitude(_ value: Int) -> Int {
        value == .min ? .max : Swift.abs(value)
    }

    static func saturatedInt(_ value: Double) -> Int {
        guard !value.isNaN else { return 0 }
        if value >= Double(Int.max) { return .max }
        if value <= Double(Int.min) { return .min }
        return Int(value)
    }

    static func saturatedSubtract(_ lhs: Int, _ rhs: Int) -> Int {
        let (value, overflow) = lhs.subtractingReportingOverflow(rhs)
        guard overflow else { return value }
        return rhs >= 0 ? .min : .max
    }

    static func saturatedMultiply(_ lhs: Int, _ rhs: Int) -> Int {
        let (value, overflow) = lhs.multipliedReportingOverflow(by: rhs)
        guard overflow else { return value }
        return (lhs < 0) == (rhs < 0) ? .max : .min
    }
}

protocol ExchangeRateProvider: Sendable {
    func rate(from: Currency, to: Currency) -> Decimal?
}

extension ExchangeRateProvider {
    func convert(_ money: Money, to target: Currency) -> Money? {
        if money.currency == target { return money }
        guard let r = rate(from: money.currency, to: target) else { return nil }
        return Money(validating: money.decimalValue * r, currency: target)
    }
}

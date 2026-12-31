import Foundation

@MainActor
enum Formatters {
    /// Keyed on the whole currency, not on its code: a code that reaches the
    /// app from a CSV or a backup can carry the wrong exponent, and a
    /// code-keyed cache would then hand that first formatter to every later
    /// caller and print the right currency with the wrong number of decimals.
    private static var money: [Currency: NumberFormatter] = [:]
    private static var wholeMoney: [Currency: NumberFormatter] = [:]
    private static let shortDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.dateFormat = "MMM d"
        return f
    }()
    private static let shortMonth: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.dateFormat = "LLL"
        return f
    }()
    private static let weekday: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.dateFormat = "EEEE"
        return f
    }()
    private static let dayNumber: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "d"
        return f
    }()
    /// Chart ticks: short enough that four fit under a card, still unambiguous
    /// across a month boundary.
    private static let dayMonth: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("d MMM")
        return f
    }()
    /// The same date with the month spelled out, for a heading that owns its
    /// own line — the scrub panel on the Home balance card. Kept apart from
    /// `dayMonth` rather than replacing it: that one is sized for an axis tick
    /// and several screens are laid out around its width.
    private static let dayMonthFull: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("d MMMM")
        return f
    }()

    /// "1 234,50 zł" / "-45,67 zł" / "+10 000,00 zł"
    static func money(minor: Int, currency: Currency, forceSign: Bool = false) -> String {
        let formatter = moneyFormatter(for: currency)
        let magnitude = Money.saturatedMagnitude(minor)
        let value = NSDecimalNumber(
            decimal: Money(amountMinor: magnitude, currency: currency).decimalValue
        )
        let core = formatter.string(from: value) ?? "\(value)"
        if minor < 0 { return "-\(core)" }
        if forceSign && minor > 0 { return "+\(core)" }
        return core
    }

    static func typed(_ engine: CalculatorEngine, currency: Currency) -> String {
        let digits = engine.displayText(decimal: CalculatorEngine.decimalSeparator(for: currency))
        let symbol = CurrencyCatalog.symbol(for: currency)
        return symbolLeads(currency) ? "\(symbol)\(digits)" : "\(digits)\u{00A0}\(symbol)"
    }

    static func symbolLeads(_ currency: Currency) -> Bool {
        money(minor: 0, currency: currency).first?.isNumber == false
    }

    /// Rounded to whole units, for chart labels and headline tiles where the
    /// cents are noise: "13 160 zł".
    static func wholeMoney(minor: Int, currency: Currency) -> String {
        let formatter: NumberFormatter
        if let cached = wholeMoney[currency] {
            formatter = cached
        } else {
            // swiftlint:disable:next force_cast
            formatter = moneyFormatter(for: currency).copy() as! NumberFormatter
            formatter.minimumFractionDigits = 0
            formatter.maximumFractionDigits = 0
            if currency.code == "PLN" {
                formatter.positiveFormat = "#,##0 ¤"
                formatter.negativeFormat = "-#,##0 ¤"
            }
            wholeMoney[currency] = formatter
        }
        let value = NSDecimalNumber(decimal: Money(amountMinor: minor, currency: currency).decimalValue)
        return formatter.string(from: value) ?? "\(value)"
    }

    static func wholeMoneyDown(minor: Int, currency: Currency) -> String {
        let unit = (0..<max(0, currency.minorUnitExponent)).reduce(1) { value, _ in value * 10 }
        guard minor >= unit else { return money(minor: minor, currency: currency) }
        return wholeMoney(minor: minor - minor % unit, currency: currency)
    }

    static func shortDate(_ date: Date) -> String { shortDate.string(from: date) }
    static func shortMonth(_ date: Date) -> String { shortMonth.string(from: date) }
    static func weekday(_ date: Date) -> String { weekday.string(from: date) }
    static func dayNumber(_ date: Date) -> String { dayNumber.string(from: date) }
    static func dayMonth(_ date: Date) -> String { dayMonth.string(from: date) }
    static func dayMonthFull(_ date: Date) -> String { dayMonthFull.string(from: date) }

    private static func moneyFormatter(for currency: Currency) -> NumberFormatter {
        if let cached = money[currency] { return cached }
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.locale = currency.code == "PLN" ? Locale(identifier: "pl_PL") : Locale.current
        f.currencyCode = currency.code
        f.minimumFractionDigits = currency.minorUnitExponent
        f.maximumFractionDigits = currency.minorUnitExponent
        f.usesGroupingSeparator = true
        f.groupingSize = 3
        if currency.code == "PLN" {
            let fraction = currency.minorUnitExponent > 0
                ? "." + String(repeating: "0", count: currency.minorUnitExponent)
                : ""
            f.locale = Locale(identifier: "en_US_POSIX")
            f.currencySymbol = "zł"
            f.decimalSeparator = ","
            f.currencyDecimalSeparator = ","
            f.groupingSeparator = "\u{00A0}"
            f.currencyGroupingSeparator = "\u{00A0}"
            f.positiveFormat = "#,##0\(fraction) ¤"
            f.negativeFormat = "-#,##0\(fraction) ¤"
        }
        money[currency] = f
        return f
    }
}

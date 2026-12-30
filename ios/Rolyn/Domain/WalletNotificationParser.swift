import Foundation

struct WalletNotificationPhrases: Equatable, Sendable {
    var purchase: [String] = []
    var refund: [String] = []
    var credit: [String] = []
    var withdrawal: [String] = []
    var declined: [String] = []
    var acceptsBareAmounts = false

    static let english = WalletNotificationPhrases(
        purchase: ["%@ Purchase"],
        refund: ["%@ Refund"],
        credit: ["%@ Credit"],
        withdrawal: ["%@ Withdrawal"],
        declined: ["Declined"]
    )

    func merging(_ other: WalletNotificationPhrases) -> WalletNotificationPhrases {
        func union(_ lhs: [String], _ rhs: [String]) -> [String] { lhs + rhs.filter { !lhs.contains($0) } }
        return WalletNotificationPhrases(
            purchase: union(purchase, other.purchase),
            refund: union(refund, other.refund),
            credit: union(credit, other.credit),
            withdrawal: union(withdrawal, other.withdrawal),
            declined: union(declined, other.declined),
            acceptsBareAmounts: acceptsBareAmounts || other.acceptsBareAmounts
        )
    }
}

struct WalletCurrencyResolver: Sendable {
    private let codesBySymbol: [String: String]
    private let isoCodes: Set<String>

    // Locale order matters: the first locale's symbols win, so "$" is CAD for en_CA and USD for en_US.
    init(locales: [Locale]) {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        var codes: [String: String] = [:]
        for locale in locales {
            formatter.locale = locale
            for entry in CurrencyCatalog.all {
                formatter.currencyCode = entry.code
                let symbol = WalletNotificationParser.normalized(formatter.currencySymbol)
                if codes[symbol] == nil { codes[symbol] = entry.code }
            }
        }
        for entry in CurrencyCatalog.all where !entry.symbol.isEmpty && codes[entry.symbol] == nil {
            codes[entry.symbol] = entry.code
        }
        codesBySymbol = codes
        isoCodes = Set(Locale.Currency.isoCurrencies.map(\.identifier))
    }

    func code(for token: String) -> String? {
        if let code = codesBySymbol[token] { return code }
        return token.count == 3 && isoCodes.contains(token) ? token : nil
    }
}

enum WalletNotificationParser {
    enum Outcome: Equatable {
        case purchase(amount: Decimal, currencyCode: String, merchant: String, card: String)
        case skipped(SkipReason)
        case notAPayment
    }

    enum SkipReason: Equatable {
        case declined, refund, credit, withdrawal, unsupportedCurrency
    }

    private enum Kind { case purchase, refund, credit, withdrawal }

    private struct Amount {
        let value: Decimal
        let currencyCode: String
        let isCredit: Bool
        let remainder: String
    }

    static func parse(
        amount amountText: String,
        merchant: String,
        card: String,
        phrases: WalletNotificationPhrases,
        currencies: WalletCurrencyResolver
    ) -> Outcome {
        let text = normalized(amountText)
        guard text.contains(where: \.isNumber) else { return .notAPayment }

        let lines = text.components(separatedBy: "\n")
        let template = templateMatch(in: lines, phrases: phrases)
        let context = [card, merchant, amountText].map(normalized).joined(separator: "\n")
        if phrases.declined.contains(where: { containsPhrase($0, in: context) }) {
            return .skipped(.declined)
        }
        if let template {
            switch template.kind {
            case .refund: return .skipped(.refund)
            case .credit: return .skipped(.credit)
            case .withdrawal: return .skipped(.withdrawal)
            case .purchase: break
            }
        }

        guard let amount = amount(in: template?.captured ?? text, currencies: currencies) else {
            return template == nil ? .notAPayment : .skipped(.unsupportedCurrency)
        }
        if amount.isCredit { return .skipped(.credit) }
        if template == nil && !(phrases.acceptsBareAmounts && isBare(amount.remainder)) { return .notAPayment }

        return .purchase(
            amount: amount.value,
            currencyCode: amount.currencyCode,
            merchant: merchant.trimmingCharacters(in: .whitespacesAndNewlines),
            card: card.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    static func normalized(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x00A0, 0x2000...0x200A, 0x202F, 0x205F, 0x3000:
                scalars.append(" ")
            case 0x200B...0x200F, 0x061C, 0x202A...0x202E, 0x2066...0x2069, 0xFEFF:
                continue
            case 0x066B:
                scalars.append(".")
            case 0x066C:
                scalars.append(",")
            case 0x2212:
                scalars.append("-")
            default:
                if scalar.properties.numericType == .decimal,
                   let digit = scalar.properties.numericValue,
                   let ascii = Unicode.Scalar(UInt32(48 + Int(digit))) {
                    scalars.append(ascii)
                } else {
                    scalars.append(scalar)
                }
            }
        }
        return String(scalars)
            .components(separatedBy: "\n")
            .map { $0.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ") }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    // MARK: - Apple's phrases

    private static let placeholder = try! NSRegularExpression(pattern: #"%(?:\d+\$)?@"#)

    private static func templateMatch(
        in lines: [String], phrases: WalletNotificationPhrases
    ) -> (kind: Kind, captured: String)? {
        let kinds: [(Kind, [String])] = [
            (.refund, phrases.refund), (.credit, phrases.credit),
            (.withdrawal, phrases.withdrawal), (.purchase, phrases.purchase),
        ]
        for line in lines {
            for (kind, templates) in kinds {
                for template in templates {
                    if let captured = capture(template, in: line), captured.contains(where: \.isNumber) {
                        return (kind, captured)
                    }
                }
            }
        }
        return nil
    }

    private static func capture(_ template: String, in line: String) -> String? {
        let format = normalized(template) as NSString
        let placeholders = placeholder.matches(in: format as String, range: NSRange(location: 0, length: format.length))
        guard placeholders.count == 1, let slot = placeholders.first else { return nil }
        let prefix = format.substring(to: slot.range.location)
        let suffix = format.substring(from: slot.range.location + slot.range.length)
        let pattern = NSRegularExpression.escapedPattern(for: prefix) + "(.+)"
            + NSRegularExpression.escapedPattern(for: suffix)
        guard let expression = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = expression.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let range = Range(match.range(at: 1), in: line) else { return nil }
        return String(line[range])
    }

    private static func containsPhrase(_ phrase: String, in text: String) -> Bool {
        let needle = normalized(phrase)
        guard !needle.isEmpty else { return false }
        let pattern = #"(?<![\p{L}\p{N}])"# + NSRegularExpression.escapedPattern(for: needle) + #"(?![\p{L}\p{N}])"#
        guard let expression = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return false }
        return expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    // MARK: - Amount

    private static let groupSeparator = try! NSRegularExpression(pattern: #"(?<=\d)[ '’](?=\d{3}(?!\d))"#)
    private static let number = try! NSRegularExpression(pattern: #"[+-]?\d(?:[\d.,]*\d)?"#)
    private static let wrapping = CharacterSet(charactersIn: "()[]{}:;,·•\"'«»“”„+-")

    private static func amount(in text: String, currencies: WalletCurrencyResolver) -> Amount? {
        let compact = groupSeparator.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text), withTemplate: ""
        )
        for match in number.matches(in: compact, range: NSRange(compact.startIndex..., in: compact)) {
            guard let numberRange = Range(match.range, in: compact) else { continue }
            let sides = [token(in: compact, before: numberRange.lowerBound),
                         token(in: compact, after: numberRange.upperBound)]
            for side in sides {
                guard let side, let code = resolve(side.text, currencies: currencies) else { continue }
                let digits = String(compact[numberRange])
                let exponent = CurrencyCatalog.currency(code: code).minorUnitExponent
                guard let value = MoneyStringParser.decimalMagnitude(from: digits, minorUnitExponent: exponent),
                      value > 0 else { continue }
                var remainder = compact
                let used = min(side.range.lowerBound, numberRange.lowerBound)..<max(side.range.upperBound, numberRange.upperBound)
                remainder.replaceSubrange(used, with: " ")
                return Amount(
                    value: value,
                    currencyCode: code,
                    isCredit: digits.hasPrefix("+") || (side.range.upperBound <= numberRange.lowerBound && side.text.hasPrefix("+")),
                    remainder: remainder
                )
            }
        }
        return nil
    }

    private static func token(in text: String, before index: String.Index) -> (text: String, range: Range<String.Index>)? {
        var end = index
        while end > text.startIndex, text[text.index(before: end)] == " " { end = text.index(before: end) }
        var start = end
        while start > text.startIndex {
            let previous = text[text.index(before: start)]
            if previous == " " || previous == "\n" || previous.isNumber { break }
            start = text.index(before: start)
        }
        return start < end ? (String(text[start..<end]), start..<end) : nil
    }

    private static func token(in text: String, after index: String.Index) -> (text: String, range: Range<String.Index>)? {
        var start = index
        while start < text.endIndex, text[start] == " " { start = text.index(after: start) }
        var end = start
        while end < text.endIndex, text[end] != " ", text[end] != "\n", !text[end].isNumber {
            end = text.index(after: end)
        }
        return start < end ? (String(text[start..<end]), start..<end) : nil
    }

    private static func resolve(_ token: String, currencies: WalletCurrencyResolver) -> String? {
        let unwrapped = token.trimmingCharacters(in: wrapping)
        let withoutDot = unwrapped.hasSuffix(".") ? String(unwrapped.dropLast()) : unwrapped
        for candidate in [token, unwrapped, withoutDot] where !candidate.isEmpty {
            if let code = currencies.code(for: candidate) { return code }
        }
        return nil
    }

    private static func isBare(_ remainder: String) -> Bool {
        let words = remainder.split(whereSeparator: { $0 == " " || $0 == "\n" })
        return !remainder.contains(where: \.isNumber)
            && words.filter { $0.contains(where: \.isLetter) }.count <= 3
    }
}

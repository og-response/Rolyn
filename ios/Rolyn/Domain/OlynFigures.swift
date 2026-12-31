import Foundation

enum OlynFigures {
    static func areGrounded(_ reply: String, toolOutputs: [String], userTexts: [String]) -> Bool {
        let stated = stated(in: reply)
        guard !stated.isEmpty else { return true }
        let known = Set((toolOutputs + userTexts).flatMap(known))
        return stated.allSatisfy { figure in
            if figure.value == 0 { return !toolOutputs.isEmpty }
            let tolerance = figure.value == figure.value.rounded() ? 0.5 : 0.006
            if known.contains(where: { abs($0 - figure.value) <= tolerance }) { return true }
            return known.contains { one in
                known.contains { other in
                    figure.isShare
                        ? other > 0 && abs(one / other * 100 - figure.value) <= max(tolerance, 0.06)
                        : abs(one - other - figure.value) <= tolerance
                }
            }
        }
    }

    private static func stated(in reply: String) -> [(value: Double, isShare: Bool)] {
        let text = reply.replacing("*", with: "")
        return text.matches(of: number).compactMap { match in
            let value = value(String(match.output))
            let after = text[match.range.upperBound...].drop { $0.isWhitespace }
            let before = text[..<match.range.lowerBound].last { !$0.isWhitespace }
            let isShare = after.first == "%"
            let isMoney = before.map(isCurrencySign) ?? false || after.first.map(isCurrencySign) ?? false
                || after.prefixMatch(of: currency) != nil
            let isCountOrYear = value == value.rounded() && (value < 32 || 2000...2100 ~= value)
            return isMoney || isShare || !isCountOrYear ? (value, isShare) : nil
        }
    }

    private static func known(in source: String) -> [Double] {
        let source = source.replacing(/\d{4}-\d{2}-\d{2}/, with: "")
        return source.matches(of: number).map { value(String($0.output)) }
            + source.matches(of: /\d+(?:\.\d+)?/).compactMap { Double($0.output) }
    }

    private static func value(_ text: String) -> Double {
        var digits = text.filter { $0.isNumber || $0 == "." || $0 == "," }
        if let last = digits.lastIndex(where: { $0 == "." || $0 == "," }) {
            let decimals = digits.distance(from: last, to: digits.endIndex) - 1
            let whole = digits[..<last].filter(\.isNumber)
            let rest = digits[digits.index(after: last)...]
            digits = decimals == 3 ? whole + rest : whole + "." + rest
        }
        return Double(digits) ?? 0
    }

    private static func isCurrencySign(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { $0.properties.generalCategory == .currencySymbol }
    }

    nonisolated(unsafe) private static let number = /\d{1,3}(?:[ \u{00A0}\u{202F}.,'’]\d{3})+(?:[.,]\d{1,2})?(?!\d)|\d+(?:[.,]\d+)?/
    nonisolated(unsafe) private static let currency = /[A-Z]{3}\b|zł|злот|грн|гривень|руб|euro|dollar/
}

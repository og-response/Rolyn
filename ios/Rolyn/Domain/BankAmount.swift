import Foundation

struct BankAmount: Equatable {
    let money: Money
    let isLabelledIncome: Bool
    fileprivate let range: NSRange

    static func written(in text: String) -> [BankAmount] {
        let whole = NSRange(text.startIndex..., in: text)
        let found = amountThenCurrency.matches(in: text, range: whole).map { ($0, $0.range(at: 1), $0.range(at: 2)) }
            + currencyThenAmount.matches(in: text, range: whole).map { ($0, $0.range(at: 2), $0.range(at: 1)) }
        return found.compactMap { match, amount, currency in
            let source = text as NSString
            guard let value = number(source.substring(with: amount)), value > 0,
                  let currency = self.currency(source.substring(with: currency)),
                  let money = Money(validating: value, currency: currency), money.amountMinor > 0 else { return nil }
            return BankAmount(money: money, isLabelledIncome: startsAsIncome(source.substring(to: match.range.location)),
                              range: match.range)
        }
        .sorted { $0.range.location < $1.range.location }
    }

    static func take(_ amount: String, from written: inout [BankAmount]) -> BankAmount? {
        guard let wanted = number(amount), wanted > 0 else { return nil }
        let isWhole = !amount.contains { $0 == "," || $0 == "." }
        let sameUnits = written.filter { isWhole && $0.money.decimalValue >= wanted && $0.money.decimalValue < wanted + 1 }
        guard let match = written.first(where: { $0.money.decimalValue == wanted }) ?? (sameUnits.count == 1 ? sameUnits[0] : nil)
        else { return nil }
        written.removeAll { NSIntersectionRange($0.range, match.range).length > 0 }
        return match
    }

    static func number(_ token: String) -> Decimal? {
        let pieces = token.filter { !$0.isWhitespace && $0 != "'" && $0 != "’" }
            .split(omittingEmptySubsequences: false) { $0 == "," || $0 == "." }
        guard let last = pieces.last, pieces.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) else { return nil }
        let hasFraction = pieces.count > 1 && last.count <= 2
        let units = (hasFraction ? pieces.dropLast() : pieces[...]).joined()
        return OlynRequest.decimal(hasFraction ? "\(units).\(last)" : units)
    }

    private static func currency(_ token: String) -> Currency? {
        OlynRequest.currency(aliases[token.lowercased()] ?? token)
    }

    private static func startsAsIncome(_ before: String) -> Bool {
        let sentence = before.components(separatedBy: "\n").last?.components(separatedBy: ". ").last ?? ""
        return incomeOpening.firstMatch(in: sentence, range: NSRange(sentence.startIndex..., in: sentence)) != nil
    }

    private static let aliases = ["zl": "PLN", "грн": "UAH"]
    private static let digits = #"(?<![\d.,])((?:\d{1,3}(?:[ \u00A0\u202F.,'’]\d{3})+|\d+)(?:[.,]\d{1,2})?)(?!\d)"#
    private static let token = #"((?:[A-Za-z]{3}|zł|zl|грн|Kč)(?!\p{L})|[€$£₴₺₸₾₼])"#
    private static let amountThenCurrency = regex(digits + #"\s*"# + token)
    private static let currencyThenAmount = regex(#"(?<!\p{L})"# + token + #"\s*"# + digits)
    private static let incomeOpening = regex(
        #"^\s*(?:\p{L}+:\s*)?(?:zwrot|wpływ|wplyw|wpłynęł|wplynel|uznanie|refund|cashback|возврат|зачислен|поступлен|зарахуван|повернен|надходжен)"#
    )

    private static func regex(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }
}

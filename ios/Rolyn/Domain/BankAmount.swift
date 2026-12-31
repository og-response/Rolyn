import Foundation

struct BankAmount: Equatable {
    private(set) var money: Money
    let sentence: String
    let isIncome: Bool?
    private(set) var converted: Money?
    let place: String
    private let endings: [Decimal]
    private let wordBefore: String
    private let line: Int
    private let range: NSRange

    static func written(in text: String) -> [BankAmount] {
        let source = text as NSString
        let sentences = BankMessageWords.sentences(of: text)
        var amounts: [BankAmount] = []
        for reading in readings(of: text) {
            guard let value = number(source.substring(with: reading.digits)), value > 0,
                  let currency = self.currency(source.substring(with: reading.currency)),
                  let money = Money(validating: value, currency: currency), money.amountMinor > 0,
                  let sentence = sentences.first(where: { NSLocationInRange(reading.digits.location, $0) }) else { continue }
            let isFirst = !amounts.contains { NSLocationInRange($0.range.location, sentence) }
            let before = NSRange(location: sentence.location, length: max(0, reading.whole.location - sentence.location))
            let hasPlus = source.substring(with: before).trimmingCharacters(in: .whitespaces).hasSuffix("+")
                || source.substring(with: reading.whole).contains("+")
            let words = source.substring(with: sentence)
            let after = NSRange(location: reading.whole.upperBound, length: max(0, sentence.upperBound - reading.whole.upperBound))
            let groups = source.substring(with: reading.digits).split(whereSeparator: \.isWhitespace)
            var amount = BankAmount(money: money, sentence: words,
                                    isIncome: isFirst ? BankMessageWords.isIncome(words) ?? (hasPlus ? true : nil) : nil,
                                    place: place.firstMatch(in: text, range: after).map { source.substring(with: $0.range(at: 1)) } ?? "",
                                    endings: groups.indices.dropFirst().compactMap { number(groups[$0...].joined()) },
                                    wordBefore: wordAtEnd(of: source.substring(with: before)),
                                    line: source.substring(to: sentence.location).components(separatedBy: "\n").count,
                                    range: reading.whole)
            if let last = amounts.last, last.converted == nil, last.money.currency != currency, last.range.upperBound <= reading.whole.location,
               source.substring(with: NSRange(location: last.range.upperBound, length: reading.whole.location - last.range.upperBound))
                .allSatisfy({ $0.isWhitespace || "(/=".contains($0) }) {
                amounts[amounts.count - 1].converted = money
                amount.converted = last.money
            }
            amounts.append(amount)
        }
        return amounts
    }

    static func take(_ amount: String, at merchant: String = "", from written: inout [BankAmount]) -> BankAmount? {
        guard let wanted = number(amount), wanted > 0 else { return nil }
        let isWhole = !amount.contains { $0 == "," || $0 == "." }
        let isWanted = { (value: Decimal) in value == wanted || (isWhole && value >= wanted && value < wanted + 1) }
        let only = { (found: [BankAmount]) in found.count == 1 ? found[0] : nil }
        guard let match = written.first(where: { $0.money.decimalValue == wanted })
                ?? only(written.filter { isWanted($0.money.decimalValue) })
                ?? only(written.compactMap { amount in amount.endings.first(where: isWanted).flatMap { amount.read(as: $0, at: merchant) } })
        else { return nil }
        written.removeAll {
            NSIntersectionRange($0.range, match.range).length > 0 || ($0.money == match.converted && $0.converted == match.money)
        }
        return match
    }

    static func takeRepeats(of amount: BankAmount, at merchant: String, from written: inout [BankAmount]) -> Int {
        let isRepeat = { (other: BankAmount) in
            other.money == amount.money && other.line == amount.line && other.isIncome == amount.isIncome
                && (other.words == amount.words || (amount.names(merchant) && other.names(merchant)))
        }
        defer { written.removeAll(where: isRepeat) }
        return written.filter(isRepeat).count
    }

    static func number(_ token: String) -> Decimal? {
        guard let first = token.firstIndex(where: \.isNumber), let end = token.lastIndex(where: \.isNumber) else { return nil }
        let pieces = token[first...end].filter { !$0.isWhitespace && $0 != "'" && $0 != "’" }
            .split(omittingEmptySubsequences: false) { $0 == "," || $0 == "." }
        guard let last = pieces.last, pieces.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) else { return nil }
        let hasFraction = pieces.count > 1 && last.count <= 2
        let units = (hasFraction ? pieces.dropLast() : pieces[...]).joined()
        return OlynRequest.decimal(hasFraction ? "\(units).\(last)" : units)
    }

    private func read(as ending: Decimal, at merchant: String) -> BankAmount? {
        if wordBefore.isEmpty || BankMessageWords.introducesAmount(wordBefore) { return self }
        guard !MerchantWords.significant(in: wordBefore).isDisjoint(with: MerchantWords.significant(in: merchant)),
              let money = Money(validating: ending, currency: money.currency) else { return nil }
        var amount = self
        amount.money = money
        return amount
    }

    private static func wordAtEnd(of text: String) -> String {
        guard text.last?.isWhitespace == true, let word = text.split(whereSeparator: \.isWhitespace).last,
              word.last?.isLetter == true else { return "" }
        return String(word)
    }

    private var words: String { sentence.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters)) }

    private func names(_ merchant: String) -> Bool {
        !MerchantWords.significant(in: sentence).isDisjoint(with: MerchantWords.significant(in: merchant))
    }

    private struct Reading {
        let whole: NSRange
        let digits: NSRange
        let currency: NSRange
    }

    private static func readings(of text: String) -> [Reading] {
        let whole = NSRange(text.startIndex..., in: text)
        let scanned = Set(leftToRight.matches(in: text, range: whole).map(\.range))
        let all = amountThenCurrency.matches(in: text, range: whole)
            .map { Reading(whole: $0.range, digits: $0.range(at: 1), currency: $0.range(at: 2)) }
            + currencyThenAmount.matches(in: text, range: whole)
            .map { Reading(whole: $0.range, digits: $0.range(at: 2), currency: $0.range(at: 1)) }
        return all.filter { reading in
            scanned.contains(reading.whole) || !all.contains { $0.digits == reading.digits && scanned.contains($0.whole) }
        }
        .sorted { $0.whole.location < $1.whole.location }
    }

    private static func currency(_ token: String) -> Currency? {
        OlynRequest.currency(aliases[token.lowercased()] ?? token)
    }

    private static let place = try! NSRegularExpression(
        pattern: #"(?:^\s+|[,;]\s*|(?<!\p{L})(?:w|do|dla|od|at|to|by|from|в|у|від|от|для)\s+)(\p{Lu}[\p{Lu}\d&'’*\-]{2,}(?:\s+(?!\d+[.:/])[\p{Lu}\d][\p{Lu}\d&'’*\-]*(?!\p{L}))*)(?!\p{L})"#
    )
    private static let aliases = ["zl": "PLN", "грн": "UAH", "us$": "USD"]
    private static let sign = #"\s*[+\-−]?\s*"#
    private static let digits = #"(?<![\d.,*])(?<!\d[:/\-])((?>(?:(?<!(?i:\b(?:nr|no|numer|number|номер)\.?\s))\d{1,3}(?:[ \u00A0\u202F.,'’]\d{3}(?!\d))+|\d+)(?:[.,]\d{1,2})?))(?!\d)"#
    private static let token = {
        let everyday = CurrencyCatalog.quickPicks.entries.map(\.code)
        let others = CurrencyCatalog.all.map(\.code).filter { !everyday.contains($0) }
        return "(?:(?:(?i:\((everyday + ["zł", "zl", "грн", "kč", "lei"]).joined(separator: "|")))|\(others.joined(separator: "|")))(?!\\p{L})"
            + #"|US\$|(?<!\p{L})\$|[€£₴₺₸₾₼])"#
    }()
    private static let amountFirst = digits + #"\s*("# + token + ")"
    private static let currencyFirst = #"(?<!\p{L})("# + token + ")" + sign + digits + #"(?!\s*"# + token + "(?!" + sign + #"\d))"#
    private static let amountThenCurrency = try! NSRegularExpression(pattern: amountFirst)
    private static let currencyThenAmount = try! NSRegularExpression(pattern: currencyFirst)
    private static let leftToRight = try! NSRegularExpression(pattern: amountFirst + "|" + currencyFirst)
}

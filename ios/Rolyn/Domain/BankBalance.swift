import Foundation

enum BankBalance {
    private static let keyword = #"(?<!\p{L})(?<!new )(?:dost[eę]pne(?:\s+[sś]rodki)?|saldo|available|balance|остаток|баланс|доступно|залишок)(?!\p{L})"#
    private static let amount = #"\d[\d  ]*(?:[.,]\d{1,2})?"#
    private static let currency = #"(?:[A-Za-z]{3}\b|zł|€|\$|£)"#

    private static let afterKeyword = regex(
        "(?:\(keyword))(?:\\s+\\p{L}+){0,2}\\s*:?\\s*(?:\(currency)\\s*)?(\(amount)(?:\\s*\(currency))?)"
    )
    private static let beforeKeyword = regex("(\(amount)(?:\\s*\(currency))?)\\s*(?:\(keyword))")
    private static let amounts = regex(amount)
    private static let sentenceEnd = regex("\\n|[.!?]\\s+")

    static func removed(from text: String) -> String {
        let withoutBeforeWords = sentences(of: text).map { sentence in
            amounts.numberOfMatches(in: sentence, range: NSRange(sentence.startIndex..., in: sentence)) == 1
                ? remove(beforeKeyword, in: sentence)
                : sentence
        }.joined()
        return remove(afterKeyword, in: withoutBeforeWords)
    }

    private static func remove(_ expression: NSRegularExpression, in text: String) -> String {
        let result = NSMutableString(string: text)
        let matches = expression.matches(in: text, range: NSRange(text.startIndex..., in: text))
        for match in matches.reversed() {
            result.replaceCharacters(in: match.range(at: 1), with: "")
        }
        return result as String
    }

    private static func sentences(of text: String) -> [String] {
        let source = text as NSString
        var result: [String] = []
        var start = 0
        for match in sentenceEnd.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            let end = match.range.location + match.range.length
            result.append(source.substring(with: NSRange(location: start, length: end - start)))
            start = end
        }
        if start < source.length {
            result.append(source.substring(from: start))
        }
        return result
    }

    private static func regex(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }
}

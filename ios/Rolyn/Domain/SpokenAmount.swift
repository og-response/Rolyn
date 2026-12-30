import Foundation

enum SpokenAmount {
    private static let smallNumbers: [String: String] = [
        "jeden": "1", "dwa": "2", "trzy": "3", "cztery": "4", "pięć": "5",
        "sześć": "6", "siedem": "7", "osiem": "8", "dziewięć": "9",
    ]

    private static let numberWords: [String: Int] = [
        "jeden": 1, "dwa": 2, "trzy": 3, "cztery": 4, "pięć": 5, "sześć": 6, "siedem": 7, "osiem": 8, "dziewięć": 9,
        "dziesięć": 10, "jedenaście": 11, "dwanaście": 12, "trzynaście": 13, "czternaście": 14, "piętnaście": 15,
        "szesnaście": 16, "siedemnaście": 17, "osiemnaście": 18, "dziewiętnaście": 19,
        "dwadzieścia": 20, "trzydzieści": 30, "czterdzieści": 40, "pięćdziesiąt": 50, "sześćdziesiąt": 60,
        "siedemdziesiąt": 70, "osiemdziesiąt": 80, "dziewięćdziesiąt": 90,
        "sto": 100, "dwieście": 200, "trzysta": 300, "czterysta": 400, "pięćset": 500, "sześćset": 600,
        "siedemset": 700, "osiemset": 800, "dziewięćset": 900,
        "один": 1, "два": 2, "дві": 2, "три": 3, "чотири": 4, "п'ять": 5, "шість": 6, "сім": 7, "вісім": 8, "дев'ять": 9,
        "десять": 10, "одинадцять": 11, "дванадцять": 12, "тринадцять": 13, "чотирнадцять": 14, "п'ятнадцять": 15,
        "шістнадцять": 16, "сімнадцять": 17, "вісімнадцять": 18, "дев'ятнадцять": 19,
        "двадцять": 20, "тридцять": 30, "сорок": 40, "п'ятдесят": 50, "шістдесят": 60, "сімдесят": 70,
        "вісімдесят": 80, "дев'яносто": 90,
        "сто": 100, "двісті": 200, "триста": 300, "чотириста": 400, "п'ятсот": 500, "шістсот": 600,
        "сімсот": 700, "вісімсот": 800, "дев'ятсот": 900,
    ]
    private static let thousands: Set<String> = ["tysiąc", "tysiące", "tysięcy", "тисяча", "тисячу", "тисячі", "тисяч"]

    static func corrected(_ transcript: String) -> String {
        var text = digits(transcript.precomposedStringWithCanonicalMapping)
        text = text.replacing(#/(\d) (?:золот|[вг]лот)(?:их|і|ий)(?!\p{L})/#) { "\($0.1) злотих" }
        text = text.replacing(#/(\d)(?:['’]?s)? s?lott?y(?!\p{L})/#.ignoresCase()) { "\($0.1) zloty" }
        text = text.replacing(#/(\d), (?=(?:zł|злот))/#) { "\($0.1) " }
        text = text.replacing(#/(\d (?:zł|złoty|złote|złotych|злотий|злоті|злотих)), (?=\d{1,2} (?:gr|гр))/#) { "\($0.1) " }
        return text.replacing(#/(^|\s)(\d{1,3})(?::|, )(\d{2})(?=[.!…]?$)/#) { "\($0.1)\($0.2),\($0.3)" }
    }

    private static func digits(_ text: String) -> String {
        var output: [String] = []
        var run: [String] = []
        func flush(before next: String?) {
            defer { run = [] }
            let words = run.map(plain)
            let endsInDigits = words.last.flatMap { Int($0) } != nil
            let isAmount = next.map { !endsInDigits && $0.contains(#/^(?:zł|злот|золот|[вг]лот)/#) } ?? true
            guard words.contains(where: { Int($0) == nil }), isAmount || words.contains(where: thousands.contains) else {
                output += run
                return
            }
            output += numbers(words).map(String.init)
            if let last = run.last { output[output.count - 1] += last.drop { $0.isLetter || $0.isNumber || $0 == "'" || $0 == "’" } }
        }
        for word in text.split(separator: " ").map(String.init) {
            let value = plain(word)
            if numberWords[value] != nil || thousands.contains(value) || (Int(value) != nil && value.count <= 6) {
                run.append(word)
                if word.last?.isPunctuation == true { flush(before: nil) }
            } else {
                flush(before: value)
                output.append(word)
            }
        }
        flush(before: nil)
        return output.joined(separator: " ")
    }

    private static func plain(_ word: String) -> String {
        word.lowercased().replacing("’", with: "'").trimmingCharacters(in: CharacterSet(charactersIn: ".,!?…"))
    }

    private static func numbers(_ words: [String]) -> [Int] {
        var result: [Int] = []
        var total = 0
        var part = 0
        var room = 1000
        var open = false
        func close() {
            if open { result.append(total + part) }
            (total, part, room, open) = (0, 0, 1000, false)
        }
        for word in words {
            if thousands.contains(word) {
                if total > 0 { close() }
                (total, part, room, open) = (max(part, 1) * 1000, 0, 1000, true)
                continue
            }
            let spoken = numberWords[word]
            let value = spoken ?? Int(word) ?? 0
            if open, value >= room || value == 0 { close() }
            part += value
            open = true
            room = spoken == nil ? 1 : value >= 100 ? 100 : value >= 20 ? 10 : 1
        }
        close()
        return result
    }

    static func normalized(_ transcript: String) -> String {
        var text = transcript.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        text = text.replacing(#/(^|\s)(\d{1,3}) 1000(?: (\d{1,3}))?(?=\s|$)/#) { match in
            let total = (Int(match.2) ?? 0) * 1000 + (match.3.flatMap { Int($0) } ?? 0)
            return "\(match.1)\(total)"
        }
        text = text.replacing(
            #/(^|\s)(\d+) (zł|złoty|złote|złotych|злотий|злоті|злотих) (\d{1,2}) (?:gr|grosz|grosze|groszy|гріш|гроші|грошів)(?=[\s.,]|$)/#
        ) { match in
            "\(match.1)\(match.2),\(match.4.count == 1 ? "0" : "")\(match.4) \(match.3)"
        }
        text = text.replacing(#/(\p{L})\.(?=\s\d)/#) { "\($0.1)" }
        text = text.replacing(
            #/(^|\s)(\d{1,3}|jeden|dwa|trzy|cztery|pięć|sześć|siedem|osiem|dziewięć) (\d{2})(?=[.!…]?$)/#.ignoresCase()
        ) { match in
            let whole = smallNumbers[match.2.lowercased()] ?? String(match.2)
            return "\(match.1)\(whole),\(match.3)"
        }
        return text
    }
}

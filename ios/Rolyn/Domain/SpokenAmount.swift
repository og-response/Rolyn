import Foundation

enum SpokenAmount {
    private static let smallNumbers: [String: String] = [
        "jeden": "1", "dwa": "2", "trzy": "3", "cztery": "4", "pięć": "5",
        "sześć": "6", "siedem": "7", "osiem": "8", "dziewięć": "9",
    ]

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

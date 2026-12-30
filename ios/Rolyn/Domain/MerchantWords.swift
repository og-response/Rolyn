import Foundation

enum MerchantWords {
    static func significant(in text: String) -> Set<String> {
        Set(MerchantNormalizer().normalize(text)
            .replacingOccurrences(of: "ł", with: "l")
            .split(separator: " ")
            .map(String.init)
            .filter { $0.count >= 3 })
    }
}

import Foundation

/// Public metadata shared with the logo service; bank descriptions are matched locally.
enum BrandRegistry {
    struct Brand: Decodable, Sendable {
        let id: String
        let name: String
        let domain: String
        let aliases: [String]
        let version: Int
        let assetKey: String
    }

    static let brands: [Brand] = {
        guard let url = Bundle.main.url(forResource: "BrandRegistry", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Brand].self, from: data)) ?? []
    }()

    private static let candidates: [(String, Brand)] = brands.flatMap { brand in
        ([brand.name] + brand.aliases).map { (key($0), brand) }
    }.filter { !$0.0.isEmpty }.sorted { $0.0.count > $1.0.count }

    static func exact(_ name: String) -> Brand? {
        let value = key(name)
        return candidates.first { $0.0 == value }?.1
    }

    static func match(_ description: String) -> Brand? {
        let value = key(description)
        return candidates.first { value == $0.0 || value.hasPrefix($0.0 + "-") }?.1
    }

    private static func key(_ name: String) -> String {
        name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }.joined(separator: "-")
    }
}

import Foundation

enum BrandDomainGuesser {

    private static let stopWords: Set<String> = [
        "food", "drinks", "groceries", "transport", "car", "housing", "home",
        "utilities", "health", "clothes", "entertainment", "sport", "education",
        "travel", "gifts", "subscriptions", "salary", "other", "misc", "cash",
    ]

    private static let knownDomains: [String: String] = [
        "glovo": "glovoapp.com",
        "mango": "mango.com",
        "uber": "uber.com",
        "ubereats": "ubereats.com",
        "biedronka": "biedronka.pl",
        "zabka": "zabka.pl",
        "żabka": "zabka.pl",
        "zappka": "zabka.pl",
        "mbank": "mbank.pl",
        "revolut": "revolut.com",
        "koleo": "koleo.pl",
        "jakdojade": "jakdojade.pl",
        "mpkkrakow": "mpk.krakow.pl",
        "mpkkraków": "mpk.krakow.pl",
        "mkpkrakow": "mpk.krakow.pl",
        "mkpkraków": "mpk.krakow.pl",
        "allegro": "allegro.pl",
        "lidl": "lidl.com",
        "ikea": "ikea.com",
        "apple": "apple.com",
        "google": "google.com",
        "netflix": "netflix.com",
        "spotify": "spotify.com",
        "amazon": "amazon.com",
        "booking": "booking.com",
        "airbnb": "airbnb.com",
        "mcdonalds": "mcdonalds.com",
        "starbucks": "starbucks.com",
        "nike": "nike.com",
        "adidas": "adidas.com",
        "zara": "zara.com",
        "hm": "hm.com",
        "bolt": "bolt.eu",
        "wolt": "wolt.com",
        "orlen": "orlen.pl",
        "rossmann": "rossmann.pl",
        "decathlon": "decathlon.com",
    ]

    /// A category name is never a company name. The hand-written stop list plus
    /// the generated one behind the icon table: if a word is an everyday
    /// category, nothing should go looking for a logo behind it.
    private static func isCategoryName(_ value: String) -> Bool {
        stopWords.contains(value)
            || EmojiKeywordIndex.namesACategory(value)
            || EmojiKeywordIndex.isEverydayWord(value)
    }

    private static let catalogDomains = Dictionary(
        BrandCatalog.groups.flatMap(\.brands).map { (compactSlug($0.name), $0.domain) },
        uniquingKeysWith: { first, _ in first }
    )

    static func knownDomain(for rawName: String) -> String? {
        let slug = compactSlug(rawName)
        guard slug.count >= 2 else { return nil }
        return BrandRegistry.exact(rawName)?.domain ?? knownDomains[slug] ?? catalogDomains[slug]
    }

    static func domain(for rawName: String) -> String? {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard trimmed.count >= 2 else { return nil }

        if let explicit = domainFromURLLike(trimmed) { return explicit }

        let slug = compactSlug(trimmed)
        guard slug.count >= 2 else { return nil }

        // A brand we know outranks the dictionary: "Apple" is a company here,
        // not fruit. Only then does the everyday-word check get a say.
        if let known = knownDomains[slug] { return known }
        guard !isCategoryName(trimmed), !isCategoryName(slug) else { return nil }

        guard slug.rangeOfCharacter(from: CharacterSet.letters) != nil else { return nil }
        let ascii = asciiSlug(slug)
        guard ascii.count >= 2 else { return nil }
        return "\(ascii).com"
    }

    private static func compactSlug(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "&", with: "and")
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .joined()
    }

    private static let asciiSlugCharacters =
        CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789")

    static func asciiSlug(_ value: String) -> String {
        guard value.rangeOfCharacter(from: asciiSlugCharacters.inverted) != nil else { return value }
        let latin = value.applyingTransform(.toLatin, reverse: false) ?? value
        return latin
            .folding(
                options: [.diacriticInsensitive, .caseInsensitive],
                locale: Locale(identifier: "en_US_POSIX")
            )
            .lowercased()
            .components(separatedBy: asciiSlugCharacters.inverted)
            .joined()
    }

    static func candidates(for rawName: String) -> [String] {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard trimmed.count >= 2 else { return [] }
        if let explicit = domainFromURLLike(trimmed) { return [explicit] }

        let slug = compactSlug(trimmed)
        guard slug.count >= 2 else { return [] }
        if let known = knownDomains[slug] ?? knownDomains[trimmed] {
            return [known]
        }
        guard !isCategoryName(trimmed), !isCategoryName(slug) else { return [] }

        let folded = trimmed.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        let words = folded
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .map(asciiSlug)
            .filter { !$0.isEmpty }
        let compact = asciiSlug(slug)
        guard compact.count >= 2,
              compact.rangeOfCharacter(from: .letters) != nil else { return [] }

        var result: [String] = []
        if words.count >= 2, let abbreviation = words.first, let place = words.last,
           abbreviation.count <= 5 {
            result.append("\(abbreviation).\(place).pl")
            result.append("\(words.joined(separator: "-")).pl")
        }
        result.append("\(compact).pl")
        result.append("\(compact).com")
        return unique(result.filter(isSafeDomain))
    }

    static func cacheKey(for rawName: String) -> String? {
        let value = rawName
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: "-")
        return value.count >= 2 ? String(value.prefix(120)) : nil
    }

    static func isSafeDomain(_ rawDomain: String) -> Bool {
        let domain = rawDomain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard domain.count <= 253,
              !domain.hasPrefix("localhost"),
              !domain.hasSuffix(".local"),
              domain.rangeOfCharacter(from: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-." ).inverted) == nil else {
            return false
        }
        let labels = domain.split(separator: ".")
        guard labels.count >= 2,
              let tld = labels.last,
              tld.count >= 2,
              tld.allSatisfy({ $0.isLetter }) else { return false }
        return labels.allSatisfy { label in
            !label.isEmpty && label.count <= 63 && !label.hasPrefix("-") && !label.hasSuffix("-")
        }
    }

    private static func unique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0).inserted }
    }

    /// A merchant string we can look a logo up for. Category names ("Groceries")
    /// and unknown shops return nil so we do not invent a `.com`.
    static func logoQuery(for rawName: String?) -> String? {
        let trimmed = rawName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let brand = BrandRegistry.match(trimmed) { return brand.name }
        guard !trimmed.isEmpty, knownDomain(for: trimmed) != nil else { return nil }
        return trimmed
    }

    private static func domainFromURLLike(_ value: String) -> String? {
        var candidate = value
        for prefix in ["https://", "http://", "www."] where candidate.hasPrefix(prefix) {
            candidate = String(candidate.dropFirst(prefix.count))
        }
        candidate = candidate.components(separatedBy: "/").first ?? candidate
        guard candidate.contains("."),
              !candidate.hasPrefix("."), !candidate.hasSuffix("."),
              candidate.components(separatedBy: ".").allSatisfy({ !$0.isEmpty })
        else { return nil }
        return isSafeDomain(candidate) ? candidate : nil
    }
}

protocol LogoProvider: Sendable {
    func logo(forBrand name: String) async -> Data?
}

extension Category {
    /// Imported categories often use a generic tag icon. Give those categories
    /// a recognizable symbol while respecting artwork and icons chosen in Rolyn.
    var operationIcon: String {
        guard icon == "tag" || icon == "tag.fill" else { return icon }
        if let template = CatalogPresets.categoryTemplates.first(where: {
            $0.kind == kind && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
        }) {
            return template.icon
        }
        switch name.lowercased() {
        case "alkohol": return "wineglass"
        case "żywność i chemia domowa": return "basket.fill"
        case "tv, internet, telefon": return "phone.fill"
        case "elektronika": return "desktopcomputer"
        case "akcesoria i wyposażenie": return "shippingbox.fill"
        case "jedzenie poza domem": return "fork.knife"
        default: return "square.grid.2x2"
        }
    }
}

/// Curated brand artwork takes precedence over old category thumbnails.
enum BundledBrandLogos {
    static func data(for name: String) -> Data? {
        let resourceName = BrandRegistry.exact(name)?.assetKey ?? (name.lowercased() == "mcdonald's" ? "McDonalds" : name)
        guard let key = BrandDomainGuesser.cacheKey(for: resourceName),
              let url = Bundle.main.url(forResource: "BrandLogo-" + key, withExtension: "png")
        else { return nil }
        return try? Data(contentsOf: url)
    }
}

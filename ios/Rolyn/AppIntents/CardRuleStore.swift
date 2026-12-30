import Foundation

/// Per-card override: force a card to a category (and optionally an account).
/// Merchant-based categorization is still the default.
struct CardRule: Codable, Sendable, Equatable {
    var categoryId: UUID?
    var subcategoryId: UUID?
    var accountId: UUID?

    var isEmpty: Bool { categoryId == nil && accountId == nil }

    func presetCategory(in categories: [Category]) -> (categoryId: UUID, subcategoryId: UUID?)? {
        guard let categoryId, categories.contains(where: { $0.id == categoryId }) else { return nil }
        return (categoryId, subcategoryId)
    }

    func account(in accounts: [Account]) -> Account? {
        guard let accountId else { return nil }
        return accounts.first { $0.id == accountId }
    }
}

/// Card rules + the cards payments have arrived from. In the App Group (not
/// SwiftData) so the background intent can read/record while the device is locked.
enum CardRuleStore {
    enum ReadError: Error {
        case conflictingCardAliases(String)
    }

    private static let rulesKey = "applepay.cardRules.v1"
    private static let seenKey = "applepay.seenCards.v1"
    static func erase(defaults: UserDefaults = AppGroup.defaults) {
        defaults.removeObject(forKey: rulesKey)
        defaults.removeObject(forKey: seenKey)
    }

    private static func load<T: Codable>(_ type: T.Type, key: String, defaults: UserDefaults) -> T? {
        try? SecureStorage.getEncryptedThrowing(type, forKey: key, defaults: defaults)
    }

    static func normalize(_ card: String) -> String {
        ApplePayCardIdentity.normalized(card) ?? ""
    }

    // MARK: Rules

    static func allRules(defaults: UserDefaults = AppGroup.defaults) -> [String: CardRule] {
        (try? allRulesThrowing(defaults: defaults)) ?? [:]
    }

    static func allRulesThrowing(defaults: UserDefaults = AppGroup.defaults) throws -> [String: CardRule] {
        canonicalRules(try storedRulesThrowing(defaults: defaults)).rules
    }

    /// These cards need an explicit account/default choice. Other cards remain
    /// usable while ambiguous legacy aliases wait for that choice.
    static func conflictingCardsThrowing(defaults: UserDefaults = AppGroup.defaults) throws -> Set<String> {
        canonicalRules(try storedRulesThrowing(defaults: defaults)).conflicts
    }

    private static func storedRulesThrowing(defaults: UserDefaults) throws -> [String: CardRule] {
        try SecureStorage.getEncryptedThrowing([String: CardRule].self, forKey: rulesKey, defaults: defaults) ?? [:]
    }

    private static func canonicalRules(_ stored: [String: CardRule]) -> (rules: [String: CardRule], conflicts: Set<String>) {
        var canonical: [String: CardRule] = [:]
        var conflicts = Set<String>()
        for (card, rule) in stored {
            let key = normalize(card)
            guard !key.isEmpty, !conflicts.contains(key) else { continue }
            if let existing = canonical[key], existing != rule {
                canonical.removeValue(forKey: key)
                conflicts.insert(key)
            } else {
                canonical[key] = rule
            }
        }
        return (canonical, conflicts)
    }

    static func rule(for card: String, defaults: UserDefaults = AppGroup.defaults) -> CardRule? {
        try? ruleThrowing(for: card, defaults: defaults)
    }

    static func ruleThrowing(for card: String, defaults: UserDefaults = AppGroup.defaults) throws -> CardRule? {
        let key = normalize(card)
        guard !key.isEmpty else { return nil }
        let snapshot = canonicalRules(try storedRulesThrowing(defaults: defaults))
        if snapshot.conflicts.contains(key) { throw ReadError.conflictingCardAliases(key) }
        return snapshot.rules[key]
    }

    static func setRule(_ rule: CardRule?, for card: String, defaults: UserDefaults = AppGroup.defaults) throws {
        let key = normalize(card)
        guard !key.isEmpty else { return }
        var stored = try storedRulesThrowing(defaults: defaults)
        // Choosing this card's destination resolves all its old spellings,
        // without discarding unresolved aliases belonging to other cards.
        for alias in stored.keys.filter({ normalize($0) == key }) { stored.removeValue(forKey: alias) }
        if let rule, !rule.isEmpty { stored[key] = rule }
        if stored.isEmpty { defaults.removeObject(forKey: rulesKey); return }
        try SecureStorage.setEncryptedThrowing(stored, forKey: rulesKey, defaults: defaults)
    }

    // MARK: Seen cards (original display casing preserved)

    static func seenCards(defaults: UserDefaults = AppGroup.defaults) -> [String] {
        load([String].self, key: seenKey, defaults: defaults) ?? []
    }

    static func recordSeen(_ card: String, defaults: UserDefaults = AppGroup.defaults) {
        let trimmed = card.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard var cards = try? SecureStorage.getEncryptedThrowing([String].self, forKey: seenKey, defaults: defaults) ?? [] else {
            return
        }
        let key = normalize(trimmed)
        guard !cards.contains(where: { normalize($0) == key }) else { return }
        cards.append(trimmed)
        try? SecureStorage.setEncryptedThrowing(cards, forKey: seenKey, defaults: defaults)
    }
}

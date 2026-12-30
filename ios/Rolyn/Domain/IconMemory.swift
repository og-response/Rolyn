import Foundation

/// What this person picked for a name they have typed before.
///
/// The keyword table says what a word means in general; this says what the user
/// meant by it. Rolynne who answers "gym" with 💪 rather than 🏋️ should be
/// answered 💪 from then on — a choice made in the picker outranks the table.
///
/// A capped value, not a store: the list is short, the tail is dead weight, and
/// the oldest choices are the ones nobody misses.
struct IconMemory: Codable, Equatable {

    struct Choice: Codable, Equatable {
        let query: String
        let emoji: String
    }

    /// Most recent first.
    private(set) var choices: [Choice]

    static let capacity = 200

    /// Below this a name is still being typed, and remembering a prefix would
    /// answer the wrong word later.
    static let minimumName = 3

    init(choices: [Choice] = []) {
        self.choices = Array(choices.prefix(Self.capacity))
    }

    static func key(for name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    mutating func remember(_ emoji: String, for name: String) {
        let key = Self.key(for: name)
        // SF Symbols stay out: suggestions are emoji-only, so a symbol pick
        // says nothing about what the word means.
        guard key.count >= Self.minimumName, IconCatalog.isEmoji(emoji) else { return }

        choices.removeAll { $0.query == key }
        choices.insert(Choice(query: key, emoji: emoji), at: 0)
        if choices.count > Self.capacity {
            choices.removeLast(choices.count - Self.capacity)
        }
    }

    func recall(for name: String) -> String? {
        let key = Self.key(for: name)
        return choices.first(where: { $0.query == key })?.emoji
    }

    /// The remembered choice leads; everything else keeps the table's order.
    func ranked(
        _ suggestions: [String],
        for name: String,
        limit: Int = IconSuggestion.limit
    ) -> [String] {
        guard let remembered = recall(for: name) else { return Array(suggestions.prefix(limit)) }
        return Array(([remembered] + suggestions.filter { $0 != remembered }).prefix(limit))
    }
}

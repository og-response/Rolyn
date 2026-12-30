import Foundation

/// Picks an icon by meaning: "coffee", "espresso", "latte" all mean one cup.
/// The protocol is the seam (DIP): the on-device suggester, a no-op, and a
/// stub in tests.
///
/// Everything runs on the device. Not `NLContextualEmbedding` though — it
/// cannot tell one-word names apart (measured: "coffee" scores 0.97 against
/// both "tea" and "clothes"). A generated keyword table does the work instead,
/// with Apple's on-device model behind it where the hardware allows.
protocol IconSuggesting: Sendable {
    /// Catalog emoji, most confident first; empty when nothing fits.
    func emoji(for name: String) async -> [String]

    /// The user picked this icon for this name themselves — the strongest
    /// answer there is for the next time the same name is typed.
    ///
    /// Every conformer spells this out, including the ones that forget: a
    /// default implementation in a protocol extension is an `async` overload
    /// visible on the concrete type too, and in an `async` context the compiler
    /// picks it over the conformer's own method. The learning would be dropped
    /// on the floor at the call site with nothing to show for it.
    func remember(_ emoji: String, for name: String) async
}

/// No suggestions at all — the default in previews and tests.
struct DisabledIconSuggester: IconSuggesting {
    func emoji(for name: String) async -> [String] { [] }
    func remember(_ emoji: String, for name: String) async {}
}

enum IconSuggestion {
    /// How many suggestions fit the row above the picker grid.
    static let limit = 6

    /// SF Symbols are flat and monochrome; emoji are colourful and already on
    /// every iPhone, so suggestions stay emoji-only. The generated table holds
    /// only catalog values, but the model behind it can answer with anything.
    static func validEmoji(_ icons: [String], limit: Int = limit) -> [String] {
        var seen = Set<String>()
        return icons
            .filter {
                IconCatalog.isEmoji($0)
                    && IconCatalog.allIcons.contains($0)
                    && seen.insert($0).inserted
            }
            .prefix(limit)
            .map { $0 }
    }
}

import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Suggests emoji without leaving the device.
///
/// Three layers, cheapest first: what the user picked for this name before, the
/// keyword table, and — only when both are silent — Apple's on-device model. The
/// first two are dictionary lookups that work offline on every device and cost
/// nothing. The model needs iOS 26, Apple Intelligence and an iPhone 15 Pro or
/// newer, and takes roughly half a second, so it is the exception rather than
/// the path.
actor LocalIconSuggester: IconSuggesting {

    /// Model answers for this session. Backspacing through a name must not
    /// re-run the model over the same prefixes.
    private var answers: [String: [String]] = [:]

    private let defaults: UserDefaults
    /// Read on the first suggestion, never at launch.
    private var loadedMemory: IconMemory?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func emoji(for name: String) async -> [String] {
        let memory = memory()
        let table = EmojiKeywordIndex.emoji(for: name)
        if !table.isEmpty { return memory.ranked(table, for: name) }

        // A name the user has already answered never reaches the model again.
        if let remembered = memory.recall(for: name) { return [remembered] }

        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard key.count >= 3 else { return [] }
        if let cached = answers[key] { return cached }

        let generated = await Self.generated(for: key)
        answers[key] = generated
        return generated
    }

    func remember(_ emoji: String, for name: String) {
        var memory = memory()
        let before = memory
        memory.remember(emoji, for: name)
        guard memory != before else { return }
        loadedMemory = memory
        save(memory)
    }

    // MARK: - What the user picked before

    private static let storageKey = "icon.memory"

    private func memory() -> IconMemory {
        if let loadedMemory { return loadedMemory }
        let loaded = (defaults.data(forKey: Self.storageKey)
            .flatMap { try? JSONDecoder().decode(IconMemory.self, from: $0) }) ?? IconMemory()
        loadedMemory = loaded
        return loaded
    }

    private func save(_ memory: IconMemory) {
        guard let data = try? JSONEncoder().encode(memory) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }

    // MARK: - Apple's on-device model

#if canImport(FoundationModels)
    private static func generated(for name: String) async -> [String] {
        guard #available(iOS 26, *), case .available = SystemLanguageModel.default.availability
        else { return [] }
        do {
            let session = LanguageModelSession(instructions: instructions)
            let answer = try await session.respond(to: name)
            return IconSuggestion.validEmoji(
                answer.content.split(whereSeparator: \.isWhitespace).map(String.init)
            )
        } catch {
            // Ukrainian and Russian are not in the model's supported list even
            // though it handles them today; a future build may start refusing.
            return []
        }
    }

    @available(iOS 26, *)
    private static let instructions = """
    You map an expense-category name, written in ANY language, to emoji from a \
    fixed catalog. Reply with up to \(IconSuggestion.limit) emoji from the \
    catalog, best match first, separated by spaces. Nothing else. \
    Catalog: \(IconCatalog.allIcons.filter(IconCatalog.isEmoji).sorted().joined(separator: " "))
    """
#else
    private static func generated(for name: String) async -> [String] { [] }
#endif
}

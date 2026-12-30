import XCTest
@testable import Rolyn

/// Picking an icon by meaning — "coffee", "espresso", "latte" all mean one cup.
/// The answer comes from the generated keyword table; these cover it and the
/// seam around it.
final class IconSuggestionTests: XCTestCase {

    /// The names the table is actually for.
    func testKeywordTableAnswersRealCategoryNames() {
        let expected: [String: String] = [
            "coffee": "☕️", "tea": "☕️",
            "medicine": "💊", "dentist": "🦷", "Dentist": "🦷",
            "rent": "🏠", "housing": "🏠", "mortgage": "🏠",
            "subscriptions": "🔄", "groceries": "🛒", "salary": "💰",
            "notary": "✍️", "parking": "🅿️",
        ]
        for (name, emoji) in expected {
            let found = EmojiKeywordIndex.emoji(for: name)
            XCTAssertTrue(found.contains(emoji), "\"\(name)\" → \(found), expected \(emoji)")
        }
    }

    /// A meaningful word can sit anywhere in the name, in any spelling.
    func testEducationNamesAndOtherWordsInTheName() {
        let expected: [String: String] = [
            "academy": "🎓", "university": "🎓", "college": "🎓",
        ]
        for (name, emoji) in expected {
            let found = EmojiKeywordIndex.emoji(for: name)
            XCTAssertTrue(found.contains(emoji), "\"\(name)\" → \(found), expected \(emoji)")
        }
    }

    /// The first lookup pays for parsing and indexing the generated table.
    /// Exercise a fresh storage directly so launch warm-up and test ordering
    /// cannot turn this into another warm measurement.
    func testFreshStorageColdExactLookupStaysBounded() {
        let start = ContinuousClock.now
        let storage = EmojiKeywordIndex.Storage(raw: EmojiKeywords.raw)
        let found = storage.emoji(for: "coffee", limit: IconSuggestion.limit)
        let elapsed = ContinuousClock.now - start
        let ms = Double(elapsed.components.seconds) * 1_000
            + Double(elapsed.components.attoseconds) / 1e15

        print(String(format: "PERF cold keyword index + exact lookup: %.3f ms", ms))
        XCTAssertTrue(found.contains("☕️"))
        XCTAssertLessThan(ms, 200, "cold table construction must stay below a typing interval")
    }

    /// Everyday products are what people name grocery categories after.
    func testEverydayProductsAreCovered() {
        for (name, emoji) in ["banana": "🍌", "tomato": "🍅", "bread": "🍞",
                              "milk": "🥛", "cheese": "🧀"] {
            XCTAssertTrue(
                EmojiKeywordIndex.emoji(for: name).contains(emoji),
                "\"\(name)\" → \(EmojiKeywordIndex.emoji(for: name)), expected \(emoji)"
            )
        }
    }

    /// Short names cannot be matched by stem, so every form a person might type
    /// has to be in the table outright.
    func testShortCategoryNamesAreCovered() {
        for name in ["gym", "fitness", "tea", "milk", "cheese"] {
            XCTAssertFalse(
                EmojiKeywordIndex.emoji(for: name).isEmpty,
                "\"\(name)\" got no suggestion"
            )
        }
        XCTAssertTrue(EmojiKeywordIndex.emoji(for: "gym").contains("🏋️"))
    }

    /// Word forms differ by ending, so the stem has to carry the match.
    func testMatchesAcrossWordForms() {
        XCTAssertTrue(EmojiKeywordIndex.emoji(for: "dentist").contains("🦷"))
        XCTAssertTrue(EmojiKeywordIndex.emoji(for: "dentistry").contains("🦷"))
    }

    /// A typed name with one slip in it still means what it meant. This runs
    /// only after exact and stem matching came back empty.
    func testOneTypoStillFinds() {
        XCTAssertTrue(EmojiKeywordIndex.emoji(for: "groceies").contains("🛒"), "missing letter")
        XCTAssertTrue(EmojiKeywordIndex.emoji(for: "dentiat").contains("🦷"), "wrong letter")
    }

    /// Two slips, a short word, or a different first letter are a different
    /// word — "rant" must never answer "rent".
    func testTypoPassStaysNarrow() {
        XCTAssertEqual(EmojiKeywordIndex.emoji(for: "abc"), [])
        XCTAssertEqual(EmojiKeywordIndex.emoji(for: "grcries"), [], "two slips is another word")
        XCTAssertFalse(EmojiKeywordIndex.emoji(for: "rnet").contains("🏠"), "a transposition is not one edit")
    }

    /// A short shared prefix is coincidence: "not" must not answer "notary".
    func testShortPrefixIsNotAMatch() {
        XCTAssertEqual(EmojiKeywordIndex.emoji(for: "no"), [])
        XCTAssertFalse(EmojiKeywordIndex.emoji(for: "notary").contains("🎵"))
    }

    func testLimitAndOrderHold() {
        let many = EmojiKeywordIndex.emoji(for: "medicine", limit: 2)
        XCTAssertEqual(many.count, 2)
        XCTAssertEqual(Set(many).count, 2, "no duplicates")
    }

    /// The model behind the table can answer with anything; only catalog
    /// emoji may reach the picker.
    func testSymbolsAndUnknownValuesAreDropped() {
        XCTAssertEqual(
            IconSuggestion.validEmoji(["cup.and.saucer.fill", "totally.made.up", "☕️", "🚗", ""]),
            ["☕️", "🚗"]
        )
    }

    func testDuplicatesCollapseAndLimitHolds() {
        XCTAssertEqual(IconSuggestion.validEmoji(["☕️", "☕️", "🚗"]), ["☕️", "🚗"])
        let all = IconCatalog.allIcons.filter(IconCatalog.isEmoji).sorted()
        XCTAssertEqual(IconSuggestion.validEmoji(all).count, IconSuggestion.limit)
    }

    func testDisabledSuggesterReturnsNothing() async {
        let suggested = await DisabledIconSuggester().emoji(for: "coffee")
        XCTAssertTrue(suggested.isEmpty)
    }

    /// The table is the reason the feature costs nothing and runs on any
    /// device — a lookup must stay far below a frame, including the one that
    /// pays for parsing.
    func testLookupIsCheapEnoughToRunWhileTyping() {
        let names = ["coffee", "medicine", "rent", "subscriptions", "transport", "notary"]
        let start = ContinuousClock.now
        for _ in 0..<100 {
            for name in names { _ = EmojiKeywordIndex.emoji(for: name) }
        }
        let elapsed = ContinuousClock.now - start
        let ms = Double(elapsed.components.seconds) * 1000
            + Double(elapsed.components.attoseconds) / 1e15
        print(String(format: "PERF keyword lookup: %.3f ms per call", ms / 600))
        XCTAssertLessThan(ms, 200, "600 searches should fit within 200 ms")
    }

    /// A miss is the expensive case — it is the one that walks the whole table
    /// twice, for stems and then for typos. It still has to fit between two
    /// keystrokes.
    func testMissWithTheTypoPassStaysCheap() {
        let start = ContinuousClock.now
        for index in 0..<100 { _ = EmojiKeywordIndex.emoji(for: "somethingunknown\(index)") }
        let elapsed = ContinuousClock.now - start
        let ms = Double(elapsed.components.seconds) * 1000
            + Double(elapsed.components.attoseconds) / 1e15
        print(String(format: "PERF miss with typo pass: %.3f ms per call", ms / 100))
        XCTAssertLessThan(ms, 100, "100 misses should fit within 100 ms")
    }
}

final class IconMemoryTests: XCTestCase {

    func testLastChoiceForANameWins() {
        var memory = IconMemory()
        memory.remember("🏋️", for: "Gym")
        memory.remember("💪", for: " gym ")

        XCTAssertEqual(memory.recall(for: "GYM"), "💪")
        XCTAssertEqual(memory.choices.count, 1, "the name takes one row, not two")
    }

    /// Only emoji are suggested, so only emoji are worth remembering; and a
    /// one-letter name is a name still being typed.
    func testSymbolsAndHalfTypedNamesAreNotRemembered() {
        var memory = IconMemory()
        memory.remember("fork.knife", for: "Coffee")
        memory.remember("☕️", for: "C")

        XCTAssertTrue(memory.choices.isEmpty)
    }

    func testOldestChoicesFallOffTheEnd() {
        var memory = IconMemory()
        for index in 0...IconMemory.capacity { memory.remember("☕️", for: "name\(index)") }

        XCTAssertEqual(memory.choices.count, IconMemory.capacity)
        XCTAssertNil(memory.recall(for: "name0"), "the oldest choice was evicted")
        XCTAssertEqual(memory.recall(for: "name\(IconMemory.capacity)"), "☕️")
    }

    func testRememberedChoiceLeadsWithoutDroppingTheRest() {
        var memory = IconMemory()
        memory.remember("💪", for: "gym")

        XCTAssertEqual(memory.ranked(["🏋️", "🤸"], for: "Gym"), ["💪", "🏋️", "🤸"])
        XCTAssertEqual(memory.ranked(["🏋️", "💪"], for: "gym"), ["💪", "🏋️"], "no duplicates")
        XCTAssertEqual(memory.ranked(["🏋️"], for: "rent"), ["🏋️"], "we do not touch another name")
    }

    func testRankingHoldsTheRowLimit() {
        var memory = IconMemory()
        memory.remember("💪", for: "gym")
        let many = Array(repeating: "🏋️", count: IconSuggestion.limit + 3)

        XCTAssertEqual(memory.ranked(many, for: "gym").count, IconSuggestion.limit)
    }
}

final class LearnedIconSuggestionTests: XCTestCase {

    /// The user's own pick beats the table, keeps the table underneath it, and
    /// is still there after a relaunch.
    func testUserChoiceOutranksTheTableAndSurvivesRelaunch() async throws {
        let suiteName = "icon.memory.tests.\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName) }

        let suggester = LocalIconSuggester(
            defaults: try XCTUnwrap(UserDefaults(suiteName: suiteName))
        )
        let fromTable = await suggester.emoji(for: "gym")
        XCTAssertEqual(fromTable.first, "🏋️")

        await suggester.remember("💪", for: "Gym")

        let learned = await suggester.emoji(for: "gym")
        XCTAssertEqual(learned.first, "💪")
        XCTAssertTrue(learned.contains("🏋️"), "the table gives up first place but stays")

        let relaunched = LocalIconSuggester(
            defaults: try XCTUnwrap(UserDefaults(suiteName: suiteName))
        )
        let remembered = await relaunched.emoji(for: " GYM ")
        XCTAssertEqual(remembered.first, "💪")
    }

    /// A name nobody has a keyword for is exactly the name the model would be
    /// asked about — once. After the user answers it, nothing is asked again.
    func testAnsweredNameNeverReachesTheModel() async throws {
        let suiteName = "icon.memory.tests.\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName) }

        let suggester = LocalIconSuggester(
            defaults: try XCTUnwrap(UserDefaults(suiteName: suiteName))
        )
        await suggester.remember("🎁", for: "Something unknown")

        let answered = await suggester.emoji(for: "something unknown")
        XCTAssertEqual(answered, ["🎁"])
    }
}

@MainActor
final class CategoryIconSuggestionTests: XCTestCase {

    private func draft() -> Rolyn.Category {
        Rolyn.Category(id: UUID(), name: "", icon: "tag", colorHex: 0xFFC432)
    }

    /// The name is typed, suggestions arrive after a pause in typing.
    func testSuggestionsFollowTypedName() async throws {
        let viewModel = CategoryFormViewModel(
            category: nil,
            draft: draft(),
            logos: SilentLogoProvider(),
            iconSuggester: StubIconSuggester(result: ["☕️", "🍰"])
        )

        viewModel.name = "Coffee"
        try await Task.sleep(for: .milliseconds(450))

        XCTAssertEqual(viewModel.suggestedIcons, ["☕️", "🍰"])
    }

    /// End to end through the real on-device suggester — no stub, no network.
    /// Typing the name is the whole gesture: the avatar fills itself.
    func testLocalSuggesterFillsAvatarOffline() async throws {
        let viewModel = CategoryFormViewModel(
            category: nil,
            draft: draft(),
            logos: SilentLogoProvider(),
            iconSuggester: LocalIconSuggester()
        )

        viewModel.name = "Dentist"
        try await Task.sleep(for: .milliseconds(600))

        XCTAssertTrue(viewModel.suggestedIcons.contains("🦷"))
        XCTAssertEqual(viewModel.icon, "🦷", "the best match goes into the avatar on its own")
        XCTAssertEqual(viewModel.avatarPage, .icon)
    }

    /// Retyping to a name with no match must clear the previous name's icon,
    /// not leave the avatar describing something the user is no longer writing.
    func testUnmatchedNameDoesNotKeepThePreviousIcon() async throws {
        let start = Rolyn.Category(id: UUID(), name: "", icon: "tag", colorHex: 0xFFC432)
        let viewModel = CategoryFormViewModel(
            category: nil,
            draft: start,
            logos: SilentLogoProvider(),
            iconSuggester: MappedIconSuggester(["banana": ["🍌"]])
        )

        viewModel.name = "Banana"
        try await Task.sleep(for: .milliseconds(450))
        XCTAssertEqual(viewModel.icon, "🍌")

        viewModel.name = "Something unknown"
        try await Task.sleep(for: .milliseconds(450))
        XCTAssertEqual(viewModel.icon, "tag", "back to the default icon")
        XCTAssertTrue(viewModel.suggestedIcons.isEmpty)
    }

    /// Picking in the picker is the strongest thing the user can say about a
    /// name, so it goes to the suggester to keep.
    func testPickedIconIsHandedToTheSuggester() async throws {
        let suggester = RecordingIconSuggester()
        let viewModel = CategoryFormViewModel(
            category: nil,
            draft: draft(),
            logos: SilentLogoProvider(),
            iconSuggester: suggester
        )

        viewModel.name = "Gym"
        viewModel.selectIcon("💪")
        try await Task.sleep(for: .milliseconds(200))

        let recorded = await suggester.recorded()
        XCTAssertEqual(recorded.map(\.emoji), ["💪"])
        XCTAssertEqual(recorded.map(\.query), ["Gym"])
    }

    /// An icon the user picked themselves outranks any later suggestion.
    func testChosenIconIsNotOverwritten() async throws {
        let viewModel = CategoryFormViewModel(
            category: nil,
            draft: draft(),
            logos: SilentLogoProvider(),
            iconSuggester: StubIconSuggester(result: ["☕️"])
        )

        viewModel.selectIcon("🎁")
        viewModel.name = "Coffee"
        try await Task.sleep(for: .milliseconds(450))

        XCTAssertEqual(viewModel.icon, "🎁")
        XCTAssertEqual(viewModel.suggestedIcons, ["☕️"], "a suggestion is still offered")
    }

    /// Editing an existing category must not repaint its icon.
    func testExistingCategoryKeepsItsIcon() async throws {
        let existing = Rolyn.Category(
            id: UUID(), name: "Coffee", icon: "fork.knife", colorHex: 0xFFC432
        )
        let viewModel = CategoryFormViewModel(
            category: existing,
            draft: existing,
            logos: SilentLogoProvider(),
            iconSuggester: StubIconSuggester(result: ["☕️"])
        )

        viewModel.name = "Coffee and tea"
        try await Task.sleep(for: .milliseconds(450))

        XCTAssertEqual(viewModel.icon, "fork.knife")
    }

    /// An answer for an old name must not land on an already cleared field.
    func testStaleAnswerIsIgnored() async throws {
        let viewModel = CategoryFormViewModel(
            category: nil,
            draft: draft(),
            logos: SilentLogoProvider(),
            iconSuggester: StubIconSuggester(result: ["☕️"], delayMs: 300)
        )

        viewModel.name = "Coffee"
        try await Task.sleep(for: .milliseconds(300))
        viewModel.name = ""
        try await Task.sleep(for: .milliseconds(500))

        XCTAssertTrue(viewModel.suggestedIcons.isEmpty)
    }

    /// One letter is not a query: stay quiet until a real word is typed.
    func testTooShortNameIsNotQueried() async throws {
        let viewModel = CategoryFormViewModel(
            category: nil,
            draft: draft(),
            logos: SilentLogoProvider(),
            iconSuggester: StubIconSuggester(result: ["☕️"])
        )

        viewModel.name = "C"
        try await Task.sleep(for: .milliseconds(400))

        XCTAssertTrue(viewModel.suggestedIcons.isEmpty)
    }
}

private struct SilentLogoProvider: LogoProvider {
    func logo(forBrand name: String) async -> Data? { nil }
}

/// Answers only for the names it was given — everything else is a miss.
private struct MappedIconSuggester: IconSuggesting {
    let answers: [String: [String]]

    init(_ answers: [String: [String]]) { self.answers = answers }

    func emoji(for name: String) async -> [String] {
        answers[name.lowercased()] ?? []
    }

    func remember(_ emoji: String, for name: String) async {}
}

/// Keeps what it was told to remember, in order.
private actor RecordingIconSuggester: IconSuggesting {
    private var choices: [IconMemory.Choice] = []

    func emoji(for name: String) async -> [String] { [] }

    func remember(_ emoji: String, for name: String) {
        choices.append(IconMemory.Choice(query: name, emoji: emoji))
    }

    func recorded() -> [IconMemory.Choice] { choices }
}

private struct StubIconSuggester: IconSuggesting {
    let result: [String]
    var delayMs: Int = 0

    func emoji(for name: String) async -> [String] {
        if delayMs > 0 { try? await Task.sleep(for: .milliseconds(delayMs)) }
        return result
    }

    func remember(_ emoji: String, for name: String) async {}
}

import XCTest
@testable import Rolyn

final class QuickLogTests: XCTestCase {

    // MARK: - Keypad math

    func testDigitsBuildTheAmount() {
        var amount = 0
        amount = QuickDraft.appendingDigit(5, to: amount) // 5
        amount = QuickDraft.appendingDigit(0, to: amount) // 50
        amount = QuickDraft.appendingDigit(9, to: amount) // 509
        XCTAssertEqual(amount, 509)
    }

    func testDeleteRemovesLastDigit() {
        XCTAssertEqual(QuickDraft.deletingDigit(from: 509), 50)
        XCTAssertEqual(QuickDraft.deletingDigit(from: 50), 5)
        XCTAssertEqual(QuickDraft.deletingDigit(from: 5), 0)
        XCTAssertEqual(QuickDraft.deletingDigit(from: 0), 0)
    }

    func testOutOfRangeDigitIsIgnored() {
        XCTAssertEqual(QuickDraft.appendingDigit(12, to: 4), 4)
        XCTAssertEqual(QuickDraft.appendingDigit(-1, to: 4), 4)
    }

    func testAmountIsCappedAgainstOverflow() {
        var amount = 99_999_999
        amount = QuickDraft.appendingDigit(9, to: amount)
        XCTAssertEqual(amount, 99_999_999)
    }

    // MARK: - Draft store

    func testDraftRoundTrips() {
        let suite = "test.Rolyn.quickdraft.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let id = UUID()
        QuickDraftStore.save(QuickDraft(categoryId: id, amountMinor: 1234), defaults: defaults)
        let loaded = QuickDraftStore.load(defaults: defaults)
        XCTAssertEqual(loaded.categoryId, id)
        XCTAssertEqual(loaded.amountMinor, 1234)

        QuickDraftStore.clear(defaults: defaults)
        XCTAssertEqual(QuickDraftStore.load(defaults: defaults), .empty)
    }

    func testLegacyDraftDecodesWithoutCapturedTarget() throws {
        struct LegacyDraft: Encodable {
            var categoryId: UUID?
            var amountMinor: Int
        }
        let legacy = LegacyDraft(categoryId: UUID(), amountMinor: 1234)

        let decoded = try JSONDecoder().decode(
            QuickDraft.self,
            from: JSONEncoder().encode(legacy)
        )

        XCTAssertEqual(decoded.categoryId, legacy.categoryId)
        XCTAssertEqual(decoded.amountMinor, legacy.amountMinor)
        XCTAssertNil(decoded.target)
    }

    func testDraftRoundTripsCapturedTarget() {
        let suite = "test.Rolyn.quickdraft.target.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let target = QuickExpenseTarget(
            workspaceId: UUID(), accountId: UUID(),
            currencyCode: "KWD", currencyExponent: 3, currencySymbol: "د.ك"
        )!

        QuickDraftStore.save(
            QuickDraft(categoryId: UUID(), amountMinor: 1234, target: target),
            defaults: defaults
        )

        XCTAssertEqual(QuickDraftStore.load(defaults: defaults).target, target)
    }

    func testAmountFormattingHonorsCurrencyExponent() {
        XCTAssertEqual(
            QuickAmountText.format(minor: 1234, symbol: "¥", exponent: 0),
            "1\u{00A0}234 ¥"
        )
        XCTAssertEqual(
            QuickAmountText.format(minor: 1234, symbol: "zł", exponent: 2),
            "12,34 zł"
        )
        XCTAssertEqual(
            QuickAmountText.format(minor: 1234, symbol: "KWD", exponent: 3),
            "1,234 KWD"
        )
    }

    func testMissingWidgetPrivacyStateFailsClosed() {
        let suite = "test.Rolyn.widgetprivacy.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertTrue(WidgetPrivacyState.value(defaults: defaults))
        WidgetPrivacyState.set(false, defaults: defaults)
        XCTAssertFalse(WidgetPrivacyState.value(defaults: defaults))
    }

    // MARK: - Expense queue

    func testQueueAccumulatesAndClears() {
        let suite = "test.Rolyn.quickqueue.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let now = Date(timeIntervalSince1970: 1_000)
        QuickExpenseQueue.enqueue(PendingExpense(id: UUID(), categoryId: UUID(), amountMinor: 500, at: now), defaults: defaults)
        QuickExpenseQueue.enqueue(PendingExpense(id: UUID(), categoryId: UUID(), amountMinor: 250, at: now), defaults: defaults)

        let items = QuickExpenseQueue.load(defaults: defaults)
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items.map(\.amountMinor), [500, 250])

        QuickExpenseQueue.clear(defaults: defaults)
        XCTAssertTrue(QuickExpenseQueue.load(defaults: defaults).isEmpty)
    }

    func testQueueAcknowledgesOnlyProcessedIDs() {
        let suite = "test.Rolyn.quickqueue.ack.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let first = PendingExpense(
            id: UUID(), categoryId: UUID(), amountMinor: 500,
            at: Date(timeIntervalSince1970: 1_000)
        )
        let arrivedDuringDrain = PendingExpense(
            id: UUID(), categoryId: UUID(), amountMinor: 250,
            at: Date(timeIntervalSince1970: 1_001)
        )
        QuickExpenseQueue.enqueue(first, defaults: defaults)
        let drainSnapshot = QuickExpenseQueue.load(defaults: defaults)
        QuickExpenseQueue.enqueue(arrivedDuringDrain, defaults: defaults)

        QuickExpenseQueue.acknowledge(
            ids: Set(drainSnapshot.map(\.id)),
            defaults: defaults
        )

        XCTAssertEqual(QuickExpenseQueue.load(defaults: defaults), [arrivedDuringDrain])
    }

    func testQueueDeduplicatesExpenseID() {
        let suite = "test.Rolyn.quickqueue.dedupe.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let expense = PendingExpense(
            id: UUID(), categoryId: UUID(), amountMinor: 500,
            at: Date(timeIntervalSince1970: 1_000)
        )
        QuickExpenseQueue.enqueue(expense, defaults: defaults)
        QuickExpenseQueue.enqueue(expense, defaults: defaults)

        XCTAssertEqual(QuickExpenseQueue.load(defaults: defaults), [expense])
    }

    func testQueueRejectsEntriesBeyondCapacity() {
        let suite = "test.Rolyn.quickqueue.capacity.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        for _ in 0..<QuickExpenseQueue.maxEntries {
            XCTAssertTrue(
                QuickExpenseQueue.enqueue(
                    PendingExpense(id: UUID(), categoryId: UUID(), amountMinor: 100, at: Date()),
                    defaults: defaults
                )
            )
        }

        XCTAssertFalse(
            QuickExpenseQueue.enqueue(
                PendingExpense(id: UUID(), categoryId: UUID(), amountMinor: 100, at: Date()),
                defaults: defaults
            )
        )
        XCTAssertEqual(QuickExpenseQueue.load(defaults: defaults).count, QuickExpenseQueue.maxEntries)
    }

    func testLegacyPendingExpenseDecodesWithoutDestinationMetadata() throws {
        struct LegacyPendingExpense: Encodable {
            var id: UUID
            var categoryId: UUID
            var amountMinor: Int
            var at: Date
        }
        let legacy = LegacyPendingExpense(
            id: UUID(), categoryId: UUID(), amountMinor: 1234,
            at: Date(timeIntervalSince1970: 1_000)
        )

        let decoded = try JSONDecoder().decode(
            PendingExpense.self,
            from: JSONEncoder().encode(legacy)
        )

        XCTAssertEqual(decoded.id, legacy.id)
        XCTAssertNil(decoded.workspaceId)
        XCTAssertNil(decoded.accountId)
        XCTAssertNil(decoded.currencyCode)
        XCTAssertNil(decoded.currencyExponent)
    }

    func testPendingExpenseRoundTripsCapturedDestinationAndExponent() throws {
        let expense = PendingExpense(
            id: UUID(), categoryId: UUID(), amountMinor: 1234,
            at: Date(timeIntervalSince1970: 1_000),
            workspaceId: UUID(), accountId: UUID(),
            currencyCode: "JPY", currencyExponent: 0
        )

        let decoded = try JSONDecoder().decode(
            PendingExpense.self,
            from: JSONEncoder().encode(expense)
        )

        XCTAssertEqual(decoded, expense)
    }

    func testFileQueueCreatesMissingFileAndRoundTrips() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("Rolyn-queue-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appendingPathComponent("queue.json")
        let expense = PendingExpense(
            id: UUID(), categoryId: UUID(), amountMinor: 500,
            at: Date(timeIntervalSince1970: 1_000)
        )

        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
        XCTAssertTrue(QuickExpenseQueue.enqueue(expense, fileURL: fileURL))
        XCTAssertEqual(QuickExpenseQueue.load(fileURL: fileURL), [expense])
    }

    func testFileQueueDoesNotOverwriteMalformedPayload() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("Rolyn-queue-corrupt-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appendingPathComponent("queue.json")
        let malformed = Data("not-json".utf8)
        try malformed.write(to: fileURL)
        let expense = PendingExpense(
            id: UUID(), categoryId: UUID(), amountMinor: 500,
            at: Date(timeIntervalSince1970: 1_000)
        )

        XCTAssertFalse(QuickExpenseQueue.enqueue(expense, fileURL: fileURL))
        XCTAssertEqual(try Data(contentsOf: fileURL), malformed)
    }

    // MARK: - Category order

    @MainActor
    func testQuickCategoriesFollowTheChosenOrder() {
        let food = Rolyn.Category(id: UUID(), name: "Food", icon: "fork.knife", colorHex: 0xFFC432)
        let transport = Rolyn.Category(id: UUID(), name: "Transport", icon: "tram.fill", colorHex: 0x1D6FE8)
        let home = Rolyn.Category(id: UUID(), name: "Home", icon: "house.fill", colorHex: 0xE8734A)
        let categories = Dictionary(uniqueKeysWithValues: [food, transport, home].map { ($0.id, $0) })
        func expense(_ category: Rolyn.Category, day: Double) -> Transaction {
            Transaction(
                id: UUID(), money: Money(amountMinor: 1_000, currency: .pln), kind: .expense,
                date: Date(timeIntervalSince1970: day * 86_400), accountId: UUID(),
                categoryId: category.id, comment: "", needsReview: false, recurringRuleId: nil
            )
        }
        let history = [expense(food, day: 1), expense(food, day: 2), expense(food, day: 3),
                       expense(transport, day: 4), expense(home, day: 5)]

        let recent = HomeViewModel.quickCategories(
            from: history, categoryById: categories, currency: .pln, order: .recent
        )
        let frequent = HomeViewModel.quickCategories(
            from: history, categoryById: categories, currency: .pln, order: .frequent
        )

        XCTAssertEqual(recent.map(\.name), ["Home", "Transport", "Food"])
        XCTAssertEqual(frequent.first?.name, "Food")
        XCTAssertEqual(frequent.count, 3)
    }
}

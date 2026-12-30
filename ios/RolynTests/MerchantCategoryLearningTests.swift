import XCTest
@testable import Rolyn

final class MerchantCategoryLearningTests: XCTestCase {
    private let food = Rolyn.Category(id: UUID(), name: "Food", icon: "fork.knife", colorHex: 0xFFC432)
    private lazy var coffee = Rolyn.Category(id: UUID(), name: "Coffee", icon: "cup.and.saucer.fill", colorHex: 0x8B5A2B, parentId: food.id)
    private let fun = Rolyn.Category(id: UUID(), name: "Fun", icon: "star.fill", colorHex: 0x00FF00)
    private var categories: [Rolyn.Category] { [food, coffee, fun] }
    private let accountId = UUID()

    private func past(
        _ merchant: String,
        _ category: Rolyn.Category,
        daysAgo: Int,
        needsReview: Bool = false,
        original: Bool = true
    ) -> Transaction {
        Transaction(
            id: UUID(),
            money: Money(amountMinor: 1_000, currency: .pln),
            kind: .expense,
            date: Date().addingTimeInterval(TimeInterval(-daysAgo * 86_400)),
            accountId: accountId,
            categoryId: category.parentId ?? category.id,
            subcategoryId: category.parentId == nil ? nil : category.id,
            originalMerchantName: original ? merchant : nil,
            comment: merchant,
            needsReview: needsReview,
            recurringRuleId: nil
        )
    }

    private func account() -> Account {
        Account(id: accountId, workspaceId: Workspace.defaultId, name: "Main", iconAsset: "creditcard",
                currency: .pln, initialBalance: Money(amountMinor: 0, currency: .pln), sortOrder: 0, isMain: true)
    }

    private func draft(_ merchant: String, history: [Transaction]) throws -> ApplePayEntry.Draft {
        try XCTUnwrap(ApplePayEntry.makeDraft(
            amount: 9, merchant: merchant, account: account(), categories: categories,
            rules: [], now: Date(), history: history
        ))
    }

    func testTwoMatchingConfirmationsSettleAndSkipReview() throws {
        let result = try draft("ZABKA Z1234 #5678", history: [
            past("Żabka Z1234", coffee, daysAgo: 1),
            past("zabka z1234 #91", coffee, daysAgo: 9),
            past("Żabka Z1234", fun, daysAgo: 30),
        ])
        XCTAssertEqual(result.transaction.categoryId, food.id)
        XCTAssertEqual(result.transaction.subcategoryId, coffee.id)
        XCTAssertFalse(result.transaction.needsReview)
        XCTAssertEqual(result.transaction.categorizationConfidence, CategorizationConfidence.high)
        XCTAssertEqual(result.categoryName, "Coffee")
    }

    func testMerchantNamedWorkspaceCategorySkipsReviewWithSettledHistory() throws {
        let child = Rolyn.Category(id: UUID(), workspaceId: Workspace.defaultId, name: "Żabka",
                                   icon: "cart.fill", colorHex: 0, parentId: food.id)
        let categoryList = [food, child]
        let history = [past("Żabka", child, daysAgo: 1), past("Żabka", child, daysAgo: 2)]
        let learned = try XCTUnwrap(MerchantCategoryHistory.learned(for: "Żabka", from: history, categories: categoryList))
        XCTAssertTrue(learned.isSettled)
        let result = try XCTUnwrap(ApplePayEntry.makeDraft(amount: 9, merchant: "Żabka", account: account(),
            categories: categoryList, rules: [], now: Date(), history: history))
        XCTAssertEqual(result.transaction.categoryId, food.id)
        XCTAssertEqual(result.transaction.subcategoryId, child.id)
        XCTAssertFalse(result.transaction.needsReview)
        XCTAssertEqual(result.transaction.categorizationConfidence, .high)
    }

    func testOneConfirmationSuggestsButKeepsReview() throws {
        let result = try draft("Corner Bakery", history: [past("Corner Bakery", fun, daysAgo: 2)])
        XCTAssertEqual(result.transaction.categoryId, fun.id)
        XCTAssertTrue(result.transaction.needsReview)
        XCTAssertEqual(result.transaction.categorizationConfidence, CategorizationConfidence.medium)
    }

    func testSettledIncomeCategoryIsNotUsedForApplePayExpense() throws {
        let income = Rolyn.Category(id: UUID(), name: "Salary", icon: "banknote.fill", colorHex: 0, kind: .income)
        let result = try XCTUnwrap(ApplePayEntry.makeDraft(amount: 9, merchant: "Qqq Corner Kiosk", account: account(),
            categories: [income], rules: [], now: Date(),
            history: [past("Qqq Corner Kiosk", income, daysAgo: 1), past("Qqq Corner Kiosk", income, daysAgo: 2)]))
        XCTAssertEqual(result.transaction.categoryId, Category.uncategorizedId)
        XCTAssertTrue(result.transaction.needsReview)
    }

    func testLatestPickWinsWhenRecentPicksDisagree() throws {
        let result = try draft("Corner Bakery", history: [
            past("Corner Bakery", fun, daysAgo: 20),
            past("Corner Bakery", coffee, daysAgo: 1),
        ])
        XCTAssertEqual(result.transaction.subcategoryId, coffee.id)
        XCTAssertTrue(result.transaction.needsReview)
    }

    func testIgnoresUnreviewedUncategorizedOtherMerchantsAndDeletedCategories() throws {
        let gone = Rolyn.Category(id: UUID(), name: "Gone", icon: "trash", colorHex: 0)
        var uncategorized = past("Corner Bakery", fun, daysAgo: 1)
        uncategorized.categoryId = Category.uncategorizedId
        let result = try draft("Corner Bakery", history: [
            past("Corner Bakery", fun, daysAgo: 1, needsReview: true),
            uncategorized,
            past("Corner Bakery Two", fun, daysAgo: 1),
            past("Corner Bakery", gone, daysAgo: 1),
        ])
        XCTAssertEqual(result.transaction.categoryId, Category.uncategorizedId)
        XCTAssertTrue(result.transaction.needsReview)
    }

    func testManualEntriesTeachThroughTheirComment() throws {
        let result = try draft("Corner Bakery", history: [
            past("corner bakery", fun, daysAgo: 1, original: false),
            past("Corner Bakery", fun, daysAgo: 3, original: false),
        ])
        XCTAssertEqual(result.transaction.categoryId, fun.id)
        XCTAssertFalse(result.transaction.needsReview)
    }

    func testGuesserFillsOnlyWhatNothingElseKnows() async throws {
        let asked = Counter()
        let coffee = coffee
        let guesser = MerchantCategoryGuesser { _, _ in
            await asked.increment()
            return coffee
        }
        let guessDraft = await ApplePayLogger.draft(
            amount: 9, merchant: "Qqq Unknown", date: Date(), account: account(), cardRule: nil,
            categories: categories, rules: [], history: [], guesser: guesser
        )
        let guessed = try XCTUnwrap(guessDraft)
        XCTAssertEqual(guessed.transaction.categoryId, food.id)
        XCTAssertEqual(guessed.transaction.subcategoryId, coffee.id)
        XCTAssertTrue(guessed.transaction.needsReview)
        XCTAssertEqual(guessed.transaction.categorizationConfidence, CategorizationConfidence.low)

        let learnedDraft = await ApplePayLogger.draft(
            amount: 9, merchant: "Corner Bakery", date: Date(), account: account(), cardRule: nil,
            categories: categories, rules: [], history: [past("Corner Bakery", fun, daysAgo: 1)], guesser: guesser
        )
        let learned = try XCTUnwrap(learnedDraft)
        XCTAssertEqual(learned.transaction.categoryId, fun.id)
        let calls = await asked.value
        XCTAssertEqual(calls, 1)
    }

    #if canImport(FoundationModels)
    @available(iOS 26.0, *)
    func testPickerOffersOnlyExpenseCategoriesWithTheirParents() {
        let salary = Rolyn.Category(id: UUID(), name: "Salary", icon: "banknote", colorHex: 0, kind: .income)
        let system = Rolyn.Category(id: Category.uncategorizedId, name: "Uncategorized", icon: "questionmark", colorHex: 0, isSystem: true)
        let labels = AppleCategoryPicker.choices(categories + [salary, system])
        XCTAssertEqual(Set(labels.keys), ["Food", "Food › Coffee", "Fun"])
        XCTAssertEqual(labels["Food › Coffee"], coffee)
    }
    #endif

    @MainActor
    func testSettledMerchantIsSavedWithoutAskingForReview() async throws {
        let store = RolynStore(modelContainer: try DataStack.makeContainer(inMemory: true))
        var reviews: [UUID] = []
        let service = ApplePayIntentService(
            requestReview: { reviews.append($0) },
            preferencesProvider: { ApplePayRoutingPreferences(workspaceId: Workspace.defaultId, selectedAccountId: nil) },
            notifier: SilentNotifier(), pendingQueue: SilentQueue(), captures: try isolatedLedger(), guesser: .off, storeFactory: { store }
        )
        try await store.seedIfNeeded()
        let categoryPort: any CategoryStore = store
        let seeded = try await categoryPort.all(workspaceId: Workspace.defaultId)
        let pick = try XCTUnwrap(seeded.first { !$0.isSystem && $0.parentId == nil && $0.kind == .expense })

        for amount in [Decimal(7), 8] {
            try await service.log(amount: amount, currencyCode: "PLN", merchant: "Qqq Corner Kiosk", card: "")
            let latest = try await store.recent(limit: 1)
            let purchase = try XCTUnwrap(latest.first)
            let reviewed = try XCTUnwrap(ApplePayEntry.categorized(purchase, categoryId: pick.id, subcategoryId: nil, categories: seeded))
            try await store.save(reviewed)
        }
        XCTAssertEqual(reviews.count, 2)

        try await service.log(amount: 9, currencyCode: "PLN", merchant: "QQQ CORNER KIOSK", card: "")
        let latest = try await store.recent(limit: 1)
        let third = try XCTUnwrap(latest.first)
        XCTAssertEqual(third.categoryId, pick.id)
        XCTAssertFalse(third.needsReview)
        XCTAssertEqual(reviews.count, 2)
    }

    private actor Counter {
        private(set) var value = 0
        func increment() { value += 1 }
    }

    @MainActor
    private final class SilentNotifier: ApplePayNotificationSending {
        func expenseSaved(amountText: String, detail: String, transactionId: UUID) async {}
        func expenseQueued(amount: Decimal, currencyCode: String, merchant: String) async {}
    }

    @MainActor
    private final class SilentQueue: ApplePayPendingQueueing {
        func enqueue(amount: Decimal, currencyCode: String, merchant: String, card: String, date: Date) throws {}
    }

    private func isolatedLedger() throws -> ApplePayCaptureLedger {
        let suite = "MerchantCategoryLearningTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return ApplePayCaptureLedger(defaults: defaults)
    }
}

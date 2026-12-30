import XCTest
@testable import Rolyn

@MainActor
final class ApplePayCategoryReviewTests: XCTestCase {
    func testRetrySavesTheFailedSelectionWithoutAnotherCharge() async throws {
        let fixture = try await makeFixture()
        let transactions = RetryingTransactionStore(base: fixture.store, saveFailures: 1)
        let balancesBefore = try await fixture.store.balancesByAccount()
        var savedCount = 0
        var finishedCount = 0
        let model = ApplePayCategoryReviewModel(
            transactionId: fixture.purchase.id,
            stores: { (transactions, fixture.store, fixture.store) },
            onSave: { savedCount += 1 }, onFinish: { finishedCount += 1 }
        )
        await model.load()
        await model.save(categoryId: fixture.root.id, subcategoryId: fixture.child.id)

        XCTAssertNotNil(model.errorText)
        XCTAssertEqual(model.selectedCategoryId, fixture.child.id)
        XCTAssertFalse(model.isBusy)
        XCTAssertEqual(savedCount, 0)
        XCTAssertEqual(finishedCount, 0)
        let failedRows = try await fixture.store.recent(limit: 10)
        XCTAssertEqual(failedRows, [fixture.purchase])

        await model.retry()
        await model.retry()

        let savedRows = try await fixture.store.recent(limit: 10)
        let saved = try XCTUnwrap(savedRows.first)
        let balancesAfter = try await fixture.store.balancesByAccount()
        let attempts = await transactions.saveAttempts
        XCTAssertNil(model.errorText)
        XCTAssertEqual(savedRows.count, 1)
        XCTAssertEqual(saved.id, fixture.purchase.id)
        XCTAssertEqual(saved.money, fixture.purchase.money)
        XCTAssertEqual(saved.date, fixture.purchase.date)
        XCTAssertEqual(saved.originalMerchantName, fixture.purchase.originalMerchantName)
        XCTAssertEqual(saved.categoryId, fixture.root.id)
        XCTAssertEqual(saved.subcategoryId, fixture.child.id)
        XCTAssertEqual(saved.categorizationSource, .userTransactionOverride)
        XCTAssertFalse(saved.needsReview)
        XCTAssertEqual(balancesAfter, balancesBefore)
        XCTAssertEqual(attempts, 2)
        XCTAssertEqual(savedCount, 1)
        XCTAssertEqual(finishedCount, 1)
    }

    func testRetryAfterLoadFailureOnlyReloadsThePurchase() async throws {
        let fixture = try await makeFixture()
        let transactions = RetryingTransactionStore(base: fixture.store, reviewFailures: 1)
        var finishedCount = 0
        let model = ApplePayCategoryReviewModel(
            transactionId: fixture.purchase.id,
            stores: { (transactions, fixture.store, fixture.store) },
            onFinish: { finishedCount += 1 }
        )
        await model.load()
        XCTAssertNotNil(model.errorText)
        XCTAssertNil(model.transaction)

        await model.retry()

        let attempts = await transactions.saveAttempts
        let reads = await transactions.reviewReads
        XCTAssertNil(model.errorText)
        XCTAssertEqual(model.transaction, fixture.purchase)
        XCTAssertTrue(model.groups.contains { $0.children.contains { $0.id == fixture.child.id } })
        XCTAssertEqual(attempts, 0)
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(finishedCount, 0)
    }

    func testRetryRereadsTheSavedPurchaseBeforeUpdatingItsCategory() async throws {
        let fixture = try await makeFixture()
        let transactions = RetryingTransactionStore(base: fixture.store, saveFailures: 1)
        let model = ApplePayCategoryReviewModel(
            transactionId: fixture.purchase.id,
            stores: { (transactions, fixture.store, fixture.store) }, onFinish: {}
        )
        await model.load()
        await model.save(categoryId: fixture.root.id, subcategoryId: fixture.child.id)
        var changed = fixture.purchase
        changed.comment = "Updated on another screen"
        changed.money = Money(amountMinor: 1_900, currency: .pln)
        try await fixture.store.save(changed)
        let balancesBefore = try await fixture.store.balancesByAccount()

        await model.retry()

        let savedRows = try await fixture.store.recent(limit: 10)
        let saved = try XCTUnwrap(savedRows.first)
        let balancesAfter = try await fixture.store.balancesByAccount()
        XCTAssertEqual(saved.comment, changed.comment)
        XCTAssertEqual(saved.money, changed.money)
        XCTAssertEqual(saved.subcategoryId, fixture.child.id)
        XCTAssertEqual(balancesAfter, balancesBefore)
    }

    func testRetryDoesNotSaveACategoryDeletedAfterTheFailure() async throws {
        let fixture = try await makeFixture()
        let transactions = RetryingTransactionStore(base: fixture.store, saveFailures: 1)
        var finishedCount = 0
        let model = ApplePayCategoryReviewModel(
            transactionId: fixture.purchase.id,
            stores: { (transactions, fixture.store, fixture.store) },
            onFinish: { finishedCount += 1 }
        )
        await model.load()
        await model.save(categoryId: fixture.root.id, subcategoryId: fixture.child.id)
        try await fixture.store.deleteCategory(id: fixture.child.id)

        await model.retry()

        let savedRows = try await fixture.store.recent(limit: 10)
        let attempts = await transactions.saveAttempts
        XCTAssertNotNil(model.errorText)
        XCTAssertEqual(model.selectedCategoryId, fixture.child.id)
        XCTAssertFalse(model.groups.contains { $0.children.contains { $0.id == fixture.child.id } })
        XCTAssertEqual(savedRows, [fixture.purchase])
        XCTAssertEqual(attempts, 1)
        XCTAssertEqual(finishedCount, 0)
    }

    func testLaterKeepsThePurchaseAndPreventsALateRetry() async throws {
        let fixture = try await makeFixture()
        let transactions = RetryingTransactionStore(base: fixture.store, saveFailures: 1)
        var finishedCount = 0
        let model = ApplePayCategoryReviewModel(
            transactionId: fixture.purchase.id,
            stores: { (transactions, fixture.store, fixture.store) },
            onFinish: { finishedCount += 1 }
        )
        await model.load()
        await model.save(categoryId: fixture.root.id, subcategoryId: fixture.child.id)

        model.finish()
        await model.retry()
        model.finish()

        let savedRows = try await fixture.store.recent(limit: 10)
        let attempts = await transactions.saveAttempts
        XCTAssertEqual(savedRows, [fixture.purchase])
        XCTAssertEqual(attempts, 1)
        XCTAssertEqual(finishedCount, 1)
    }

    func testConcurrentSelectionAndRetryCannotWriteTwice() async throws {
        let fixture = try await makeFixture()
        let saveEntered = expectation(description: "Category save is suspended")
        let transactions = RetryingTransactionStore(base: fixture.store, suspendSave: true, saveEntered: saveEntered)
        var finishedCount = 0
        let model = ApplePayCategoryReviewModel(
            transactionId: fixture.purchase.id,
            stores: { (transactions, fixture.store, fixture.store) },
            onFinish: { finishedCount += 1 }
        )
        await model.load()
        let first = Task { await model.save(categoryId: fixture.root.id, subcategoryId: fixture.child.id) }
        await fulfillment(of: [saveEntered], timeout: 5)
        let isSuspended = await transactions.isSaveSuspended
        guard isSuspended else {
            await first.value
            XCTFail("The category save did not reach the transaction store")
            return
        }

        await model.save(categoryId: CategorySeed.ID.shopping, subcategoryId: nil)
        await model.retry()
        model.finish()
        XCTAssertTrue(model.isBusy)
        XCTAssertEqual(model.selectedCategoryId, fixture.child.id)
        XCTAssertEqual(finishedCount, 0)
        await transactions.resumeSave()
        await first.value
        await model.save(categoryId: CategorySeed.ID.shopping, subcategoryId: nil)

        let savedRows = try await fixture.store.recent(limit: 10)
        let attempts = await transactions.saveAttempts
        XCTAssertEqual(savedRows.count, 1)
        XCTAssertEqual(savedRows.first?.subcategoryId, fixture.child.id)
        XCTAssertEqual(attempts, 1)
        XCTAssertEqual(finishedCount, 1)
    }

    func testRetryFinishesWithoutOverwritingAPurchaseAlreadyReviewedElsewhere() async throws {
        let fixture = try await makeFixture()
        let transactions = RetryingTransactionStore(base: fixture.store, saveFailures: 1)
        var finishedCount = 0
        let model = ApplePayCategoryReviewModel(
            transactionId: fixture.purchase.id,
            stores: { (transactions, fixture.store, fixture.store) },
            onFinish: { finishedCount += 1 }
        )
        await model.load()
        await model.save(categoryId: fixture.root.id, subcategoryId: fixture.child.id)
        var changed = fixture.purchase
        changed.categoryId = CategorySeed.ID.shopping
        changed.needsReview = false
        try await fixture.store.save(changed)

        await model.retry()

        let savedRows = try await fixture.store.recent(limit: 10)
        let attempts = await transactions.saveAttempts
        XCTAssertNil(model.errorText)
        XCTAssertEqual(savedRows, [changed])
        XCTAssertEqual(attempts, 1)
        XCTAssertEqual(finishedCount, 1)
    }

    private func makeFixture() async throws -> (store: RolynStore, purchase: Transaction, root: Rolyn.Category, child: Rolyn.Category) {
        let store = RolynStore(modelContainer: try DataStack.makeContainer(inMemory: true))
        try await store.seedIfNeeded()
        let accounts: [Account] = try await store.all(workspaceId: Workspace.defaultId)
        let account = try XCTUnwrap(accounts.first)
        let categories: [Rolyn.Category] = try await store.all(workspaceId: account.workspaceId)
        let root = try XCTUnwrap(categories.first { $0.id == CategorySeed.ID.food })
        let child = Rolyn.Category(id: UUID(), workspaceId: account.workspaceId, name: "Corner shop",
                                   icon: "basket.fill", colorHex: 0xFFC432, parentId: root.id)
        try await store.save(child)
        let purchase = Transaction(
            id: UUID(), money: Money(amountMinor: 1_234, currency: .pln), kind: .expense,
            date: Date(timeIntervalSince1970: 1_790_000_000), accountId: account.id,
            categoryId: Category.uncategorizedId, originalMerchantName: "Corner shop",
            categorizationSource: .automatic, categorizationConfidence: .low,
            comment: "Corner shop", needsReview: true, recurringRuleId: nil
        )
        try await store.save(purchase)
        return (store, purchase, root, child)
    }
}

private actor RetryingTransactionStore: TransactionStore {
    private let base: RolynStore
    private var saveFailures: Int
    private var reviewFailures: Int
    private var suspendSave: Bool
    private let saveEntered: XCTestExpectation?
    private var saveContinuation: CheckedContinuation<Void, Never>?
    private(set) var saveAttempts = 0
    private(set) var reviewReads = 0
    var isSaveSuspended: Bool { saveContinuation != nil }

    init(base: RolynStore, saveFailures: Int = 0, reviewFailures: Int = 0,
         suspendSave: Bool = false, saveEntered: XCTestExpectation? = nil) {
        self.base = base
        self.saveFailures = saveFailures
        self.reviewFailures = reviewFailures
        self.suspendSave = suspendSave
        self.saveEntered = saveEntered
    }

    func save(_ tx: Transaction) async throws {
        saveAttempts += 1
        if saveFailures > 0 {
            saveFailures -= 1
            throw CocoaError(.fileWriteUnknown)
        }
        if suspendSave {
            suspendSave = false
            await withCheckedContinuation { continuation in
                saveContinuation = continuation
                saveEntered?.fulfill()
            }
        }
        try await base.save(tx)
    }

    func transactions(ids: Set<UUID>) async throws -> [Transaction] { try await base.transactions(ids: ids) }

    func replace(deleting ids: Set<UUID>, saving transactions: [Transaction]) async throws -> [UUID: UUID] {
        try await base.replace(deleting: ids, saving: transactions)
    }

    func resumeSave() {
        saveContinuation?.resume()
        saveContinuation = nil
    }

    func reviewTransactions(accountIds: [UUID]?) async throws -> [Transaction] {
        reviewReads += 1
        if reviewFailures > 0 {
            reviewFailures -= 1
            throw CocoaError(.fileReadUnknown)
        }
        return try await base.reviewTransactions(accountIds: accountIds)
    }

    func save(_ transactions: [Transaction]) async throws { try await base.save(transactions) }
    func delete(id: UUID) async throws { try await base.delete(id: id) }
    func recent(limit: Int, accountIds: [UUID]?) async throws -> [Transaction] {
        try await base.recent(limit: limit, accountIds: accountIds)
    }
    func page(limit: Int, offset: Int, accountIds: [UUID]?) async throws -> [Transaction] {
        try await base.page(limit: limit, offset: offset, accountIds: accountIds)
    }
    func inRange(_ range: ClosedRange<Date>, accountIds: [UUID]?) async throws -> [Transaction] {
        try await base.inRange(range, accountIds: accountIds)
    }
    func reviewSummary(accountIds: [UUID]?) async throws -> ReviewSummary {
        try await base.reviewSummary(accountIds: accountIds)
    }
    func summaries(in range: ClosedRange<Date>, accountIds: [UUID]?) async throws -> [DailySummary] {
        try await base.summaries(in: range, accountIds: accountIds)
    }
    func balancesByAccount(accountIds: [UUID]?) async throws -> [UUID: Int] {
        try await base.balancesByAccount(accountIds: accountIds)
    }
    func dateBounds(accountIds: [UUID]?) async throws -> ClosedRange<Date>? {
        try await base.dateBounds(accountIds: accountIds)
    }
}

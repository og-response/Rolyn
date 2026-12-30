import XCTest
import SwiftData
@testable import Rolyn

final class DataStoreTests: XCTestCase {

    private func makeStore() throws -> RolynStore {
        let container = try DataStack.makeContainer(inMemory: true)
        return RolynStore(modelContainer: container)
    }

    private func expense(_ minor: Int, account: UUID, date: Date, review: Bool = false) -> Transaction {
        Transaction(
            id: UUID(), money: Money(amountMinor: minor, currency: .pln), kind: .expense,
            date: date, accountId: account, categoryId: nil, comment: "",
            needsReview: review, recurringRuleId: nil
        )
    }

    func testSaveUpdatesSummaries() async throws {
        let store = try makeStore()
        let account = UUID()
        let day = Date(timeIntervalSince1970: 1_753_000_000)

        try await store.save(expense(4_567, account: account, date: day))
        try await store.save(expense(6_555, account: account, date: day.addingTimeInterval(3600)))

        let range = Calendar.current.startOfDay(for: day)...day.addingTimeInterval(86_400)
        let summaries = try await store.summaries(in: range)
        XCTAssertEqual(summaries.count, 1)
        XCTAssertEqual(summaries[0].expenseMinor, 11_122)
    }

    func testAggregateOverflowRejectsWholeBatch() async throws {
        let store = try makeStore()
        let account = UUID()
        let day = Date(timeIntervalSince1970: 1_753_000_000)
        let first = expense(.max, account: account, date: day)
        let overflowing = expense(1, account: account, date: day.addingTimeInterval(1))

        do {
            try await store.save([first, overflowing])
            XCTFail("expected numericOverflow")
        } catch let error as StoreError {
            XCTAssertEqual(error, .numericOverflow)
        }

        let recent = try await store.recent(limit: 10)
        XCTAssertTrue(recent.isEmpty)
        let range = Calendar.current.startOfDay(for: day)...day.addingTimeInterval(86_400)
        let summaries = try await store.summaries(in: range)
        XCTAssertTrue(summaries.isEmpty)
    }

    func testBatchSavePersistsEverySplitAndItsCombinedSummary() async throws {
        let store = try makeStore()
        let account = UUID()
        let day = Date(timeIntervalSince1970: 1_753_000_000)
        let split = [
            expense(1_200, account: account, date: day),
            expense(3_400, account: account, date: day.addingTimeInterval(60)),
        ]

        try await store.save(split)

        let recent = try await store.recent(limit: 10, accountIds: [account])
        XCTAssertEqual(Set(recent.map(\.id)), Set(split.map(\.id)))
        let range = Calendar.current.startOfDay(for: day)...day.addingTimeInterval(86_400)
        let summaries = try await store.summaries(in: range, accountIds: [account])
        XCTAssertEqual(summaries.count, 1)
        XCTAssertEqual(summaries[0].expenseMinor, 4_600)
    }

    func testResaveIsIdempotentForSummaries() async throws {
        let store = try makeStore()
        let account = UUID()
        let day = Date(timeIntervalSince1970: 1_753_000_000)
        var tx = expense(4_567, account: account, date: day)

        try await store.save(tx)
        tx.money = Money(amountMinor: 9_900, currency: .pln)
        try await store.save(tx)

        let range = Calendar.current.startOfDay(for: day)...day.addingTimeInterval(86_400)
        let summaries = try await store.summaries(in: range)
        XCTAssertEqual(summaries[0].expenseMinor, 9_900, "the old amount should roll back")
    }

    func testDeleteRevertsSummary() async throws {
        let store = try makeStore()
        let account = UUID()
        let day = Date(timeIntervalSince1970: 1_753_000_000)
        let tx = expense(4_567, account: account, date: day)

        try await store.save(tx)
        try await store.delete(id: tx.id)

        let range = Calendar.current.startOfDay(for: day)...day.addingTimeInterval(86_400)
        let summaries = try await store.summaries(in: range)
        XCTAssertTrue(summaries.isEmpty, "a zero aggregate is deleted")
    }

    func testRestoreAfterDeleteBringsBackRowAndSummary() async throws {
        let store = try makeStore()
        let account = UUID()
        let day = Date(timeIntervalSince1970: 1_753_000_000)
        let tx = expense(4_567, account: account, date: day)
        let range = Calendar.current.startOfDay(for: day)...day.addingTimeInterval(86_400)

        try await store.save(tx)
        try await store.delete(id: tx.id)
        try await store.save(tx) // Undo

        let recent = try await store.recent(limit: 10)
        XCTAssertEqual(recent.count, 1)
        XCTAssertEqual(recent[0].id, tx.id)

        let summaries = try await store.summaries(in: range)
        XCTAssertEqual(summaries.count, 1)
        XCTAssertEqual(summaries[0].expenseMinor, 4_567, "the aggregate is neither double-counted nor lost")
    }

    func testEraseAllDataResetsToFreshInstall() async throws {
        let store = try makeStore()
        try await store.seedIfNeeded()
        let seeded: [Account] = try await store.all()
        let day = Date(timeIntervalSince1970: 1_753_000_000)
        try await store.save(expense(4_567, account: seeded[0].id, date: day))
        try await store.save(
            Account(id: UUID(), name: "Bank", iconAsset: "creditcard.fill", iconColorHex: 0x2E7BF6,
                    currency: .pln, initialBalance: Money(amountMinor: 0, currency: .pln),
                    sortOrder: 1, includeInBalance: true)
        )

        try await store.eraseAllData()

        let remaining = try await store.recent(limit: 10)
        XCTAssertTrue(remaining.isEmpty)
        let range = Calendar.current.startOfDay(for: day)...day.addingTimeInterval(86_400)
        let summaries = try await store.summaries(in: range)
        XCTAssertTrue(summaries.isEmpty)

        let accounts: [Account] = try await store.all()
        XCTAssertEqual(accounts.count, 1, "only the default account remains")
        XCTAssertEqual(accounts[0].name, "Cash")

        let categories: [Rolyn.Category] = try await store.all()
        XCTAssertTrue(categories.contains { $0.id == Rolyn.Category.uncategorizedId })
        XCTAssertTrue(categories.contains { $0.id == CategorySeed.ID.shopping })
        XCTAssertTrue(categories.contains { $0.id == CategorySeed.ID.clothing })
    }

    func testReviewSummary() async throws {
        let store = try makeStore()
        let account = UUID()
        let day = Date(timeIntervalSince1970: 1_753_000_000)

        try await store.save(expense(100, account: account, date: day, review: true))
        try await store.save(expense(250, account: account, date: day, review: true))
        try await store.save(expense(999, account: account, date: day, review: false))

        let summary = try await store.reviewSummary()
        XCTAssertEqual(summary.count, 2)
        XCTAssertEqual(summary.totalsByCurrency["PLN"], 350)
    }

    func testRecentLimitAndOrder() async throws {
        let store = try makeStore()
        let account = UUID()
        let base = Date(timeIntervalSince1970: 1_753_000_000)
        for i in 0..<5 {
            try await store.save(expense(100 + i, account: account, date: base.addingTimeInterval(Double(i) * 60)))
        }
        let recent = try await store.recent(limit: 3)
        XCTAssertEqual(recent.count, 3)
        XCTAssertEqual(recent[0].money.amountMinor, 104, "newest first")
    }

    func testAccountScopedQueriesOnlyReturnThatAccountData() async throws {
        let store = try makeStore()
        let personal = UUID()
        let business = UUID()
        let day = Date(timeIntervalSince1970: 1_753_000_000)

        try await store.save(expense(100, account: personal, date: day, review: true))
        try await store.save(expense(250, account: business, date: day, review: true))
        let range = Calendar.current.startOfDay(for: day)...day.addingTimeInterval(86_400)

        let personalRecent = try await store.recent(limit: 10, accountId: personal)
        XCTAssertEqual(personalRecent.map(\.money.amountMinor), [100])

        let businessPage = try await store.page(limit: 10, offset: 0, accountId: business)
        XCTAssertEqual(businessPage.map(\.money.amountMinor), [250])

        let personalRange = try await store.inRange(range, accountId: personal)
        XCTAssertEqual(personalRange.map(\.money.amountMinor), [100])

        let personalReview = try await store.reviewSummary(accountId: personal)
        XCTAssertEqual(personalReview.count, 1)
        XCTAssertEqual(personalReview.totalsByCurrency["PLN"], 100)

        let businessSummaries = try await store.summaries(in: range, accountId: business)
        XCTAssertEqual(businessSummaries.count, 1)
        XCTAssertEqual(businessSummaries[0].expenseMinor, 250)
    }

    func testBalances() async throws {
        let store = try makeStore()
        let account = Account(
            id: UUID(), name: "Test", iconAsset: "", currency: .pln,
            initialBalance: Money(amountMinor: 10_000, currency: .pln), sortOrder: 0
        )
        try await store.save(account)
        let day = Date(timeIntervalSince1970: 1_753_000_000)
        try await store.save(expense(3_000, account: account.id, date: day))

        let balances = try await store.balancesByAccount()
        XCTAssertEqual(balances[account.id], 7_000)
    }

    /// Statistics asks for the span before it has anything to draw. An empty
    /// store has to say "no data" instead of handing back an invented range.
    func testDateBoundsAreNilWhenNothingHasBeenRecorded() async throws {
        let store = try makeStore()

        let bounds = try await store.dateBounds()

        XCTAssertNil(bounds, "an empty database has no date range")
    }

    /// "All time" is exactly this range, so the edges must be the real first
    /// and last operation — not the order the rows were written in.
    func testDateBoundsSpanTheOldestAndNewestTransaction() async throws {
        let store = try makeStore()
        let account = UUID()
        let base = Date(timeIntervalSince1970: 1_753_000_000)
        let oldest = base.addingTimeInterval(-86_400 * 30)
        let newest = base.addingTimeInterval(86_400 * 5)

        try await store.save(expense(100, account: account, date: base))
        try await store.save(expense(200, account: account, date: newest))
        try await store.save(expense(300, account: account, date: oldest))

        let bounds = try await store.dateBounds()

        XCTAssertEqual(bounds?.lowerBound, oldest, "the lower bound is the earliest transaction")
        XCTAssertEqual(bounds?.upperBound, newest, "the upper bound is the latest transaction")
    }

    /// A workspace must not inherit Rolynne else's history: a range widened by
    /// a foreign account stretches every chart on the screen.
    func testDateBoundsIgnoreTransactionsOfOtherAccounts() async throws {
        let store = try makeStore()
        let personal = UUID()
        let business = UUID()
        let day = Date(timeIntervalSince1970: 1_753_000_000)

        try await store.save(expense(100, account: personal, date: day))
        try await store.save(expense(200, account: business, date: day.addingTimeInterval(-86_400 * 100)))
        try await store.save(expense(300, account: business, date: day.addingTimeInterval(86_400 * 100)))

        let bounds = try await store.dateBounds(accountId: personal)

        XCTAssertEqual(bounds, day...day, "other accounts do not widen the range")
    }

    /// One transaction is still a valid span. Both edges come from separate
    /// fetches, so the degenerate case is worth pinning: swapped bounds would
    /// trap when the range is built.
    func testDateBoundsCollapseToOnePointForASingleTransaction() async throws {
        let store = try makeStore()
        let day = Date(timeIntervalSince1970: 1_753_000_000)

        try await store.save(expense(100, account: UUID(), date: day))

        let bounds = try await store.dateBounds()

        XCTAssertEqual(bounds?.lowerBound, day, "a single transaction sets both bounds")
        XCTAssertEqual(bounds?.lowerBound, bounds?.upperBound, "the bounds are equal")
    }

    func testSeedIdempotent() async throws {
        let store = try makeStore()
        try await store.seedIfNeeded()
        try await store.seedIfNeeded()
        let categories: [Rolyn.Category] = try await store.all()
        XCTAssertEqual(Set(categories.map(\.id)).count, categories.count)
        XCTAssertTrue(categories.contains { $0.id == Rolyn.Category.uncategorizedId })
        XCTAssertTrue(categories.contains { $0.id == CategorySeed.ID.shopping })
        let accounts: [Account] = try await store.all()
        XCTAssertEqual(accounts.count, 1)
        XCTAssertEqual(accounts[0].id, Account.defaultCashId)
    }

    func testDeletedSeedCategoryIsNotReseeded() async throws {
        let store = try makeStore()
        try await store.seedIfNeeded()
        try await store.deleteCategory(id: CategorySeed.ID.shopping)
        try await store.seedIfNeeded()

        let categories: [Rolyn.Category] = try await store.all()
        XCTAssertFalse(categories.contains { $0.id == CategorySeed.ID.shopping })
        XCTAssertFalse(categories.contains { $0.parentId == CategorySeed.ID.shopping })
    }

    func testReconcileCollapsesDuplicateIds() async throws {
        let container = try DataStack.makeContainer(inMemory: true, cloudKit: false)
        let store = RolynStore(modelContainer: container)
        let duplicateId = UUID()
        let context = ModelContext(container)
        context.insert(WorkspaceRecord(
            id: duplicateId, name: "One", icon: "person.fill", colorHex: 0x2FA84C, sortOrder: 0
        ))
        context.insert(WorkspaceRecord(
            id: duplicateId, name: "Two", icon: "briefcase.fill", colorHex: 0x1D6FE8, sortOrder: 1
        ))
        try context.save()

        try await store.reconcileAfterRemoteChange()

        let workspaces: [Workspace] = try await store.all()
        XCTAssertEqual(workspaces.filter { $0.id == duplicateId }.count, 1)
    }

    func testReconcileRebuildsSummariesFromOperations() async throws {
        let container = try DataStack.makeContainer(inMemory: true, cloudKit: false)
        let store = RolynStore(modelContainer: container)
        let account = UUID()
        let day = Date(timeIntervalSince1970: 1_753_000_000)
        try await store.save(expense(1_000, account: account, date: day))
        try await store.save(expense(2_500, account: account, date: day.addingTimeInterval(60)))

        let context = ModelContext(container)
        try context.delete(model: DailySummaryRecord.self)
        try context.save()

        try await store.reconcileAfterRemoteChange()

        let range = Calendar.current.startOfDay(for: day)...day.addingTimeInterval(86_400)
        let summaries = try await store.summaries(in: range, accountIds: [account])
        XCTAssertEqual(summaries.count, 1)
        XCTAssertEqual(summaries[0].expenseMinor, 3_500)
    }
}

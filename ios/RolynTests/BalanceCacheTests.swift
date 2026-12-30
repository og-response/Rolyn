import XCTest
@testable import Rolyn

/// Balances are folded once and kept until the next write. A cache that
/// outlives its data is worse than no cache, so every kind of write that can
/// move a balance is checked here.
final class BalanceCacheTests: XCTestCase {

    private func makeStore() throws -> RolynStore {
        RolynStore(modelContainer: try DataStack.makeContainer(inMemory: true))
    }

    private func account(_ name: String, workspaceId: UUID, initialMinor: Int = 0) -> Account {
        Account(
            id: UUID(),
            workspaceId: workspaceId,
            name: name,
            iconAsset: "creditcard.fill",
            currency: .pln,
            initialBalance: Money(amountMinor: initialMinor, currency: .pln),
            sortOrder: 0
        )
    }

    private func expense(_ minor: Int, account: Account) -> Transaction {
        Transaction(
            id: UUID(),
            money: Money(amountMinor: minor, currency: .pln),
            kind: .expense,
            date: Date(timeIntervalSince1970: 1_753_000_000),
            accountId: account.id,
            categoryId: nil,
            comment: "",
            needsReview: false,
            recurringRuleId: nil
        )
    }

    func testSavingATransactionIsVisibleToTheNextRead() async throws {
        let store = try makeStore()
        let workspace = Workspace(id: UUID(), name: "Personal")
        try await store.save(workspace)
        let card = account("Card", workspaceId: workspace.id, initialMinor: 500_00)
        try await store.save(card)

        let opening = try await store.balancesByAccount()
        XCTAssertEqual(opening[card.id], 500_00)

        try await store.save(expense(120_00, account: card))

        let afterWrite = try await store.balancesByAccount()
        XCTAssertEqual(afterWrite[card.id], 380_00, "cache survived the write")
    }

    func testDeletingATransactionIsVisibleToTheNextRead() async throws {
        let store = try makeStore()
        let workspace = Workspace(id: UUID(), name: "Personal")
        try await store.save(workspace)
        let card = account("Card", workspaceId: workspace.id, initialMinor: 500_00)
        try await store.save(card)
        let spend = expense(120_00, account: card)
        try await store.save(spend)
        _ = try await store.balancesByAccount()

        try await store.delete(id: spend.id)

        let afterDelete = try await store.balancesByAccount()
        XCTAssertEqual(afterDelete[card.id], 500_00)
    }

    /// A new account has to appear in the table even though no transaction was
    /// written — this is the case a transaction-only invalidation would miss.
    func testANewAccountAppearsWithoutAnyTransaction() async throws {
        let store = try makeStore()
        let workspace = Workspace(id: UUID(), name: "Personal")
        try await store.save(workspace)
        let first = account("Card", workspaceId: workspace.id, initialMinor: 100_00)
        try await store.save(first)
        _ = try await store.balancesByAccount()

        let second = account("Cash", workspaceId: workspace.id, initialMinor: 40_00)
        try await store.save(second)

        let afterAccount = try await store.balancesByAccount()
        XCTAssertEqual(afterAccount[second.id], 40_00)
    }

    func testScopingReturnsOnlyTheAccountsAsked() async throws {
        let store = try makeStore()
        let workspace = Workspace(id: UUID(), name: "Personal")
        try await store.save(workspace)
        let mine = account("Card", workspaceId: workspace.id, initialMinor: 100_00)
        let other = account("Cash", workspaceId: workspace.id, initialMinor: 40_00)
        try await store.save(mine)
        try await store.save(other)

        let scoped = try await store.balancesByAccount(accountIds: [mine.id])

        XCTAssertEqual(scoped, [mine.id: 100_00])
    }
}

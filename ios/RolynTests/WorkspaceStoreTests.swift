import XCTest
import SwiftData
@testable import Rolyn

final class WorkspaceStoreTests: XCTestCase {

    private func makeStore() throws -> RolynStore {
        let container = try DataStack.makeContainer(inMemory: true)
        return RolynStore(modelContainer: container)
    }

    private func makeSeededStore() async throws -> RolynStore {
        let store = try makeStore()
        try await store.seedIfNeeded()
        return store
    }

    private func workspaces(_ store: RolynStore) async throws -> [Workspace] {
        let workspaceStore: any WorkspaceStore = store
        return try await workspaceStore.all()
    }

    private func accounts(_ store: RolynStore, in workspaceId: UUID?) async throws -> [Account] {
        let accountStore: any AccountStore = store
        return try await accountStore.all(workspaceId: workspaceId)
    }

    private func categories(
        _ store: RolynStore,
        in workspaceId: UUID?
    ) async throws -> [Rolyn.Category] {
        let categoryStore: any CategoryStore = store
        return try await categoryStore.all(workspaceId: workspaceId)
    }

    private func account(
        _ name: String,
        workspaceId: UUID,
        sortOrder: Int = 0,
        isMain: Bool = false
    ) -> Account {
        Account(
            id: UUID(), workspaceId: workspaceId, name: name, iconAsset: "creditcard.fill",
            currency: .pln, initialBalance: Money(amountMinor: 0, currency: .pln),
            sortOrder: sortOrder, isMain: isMain
        )
    }

    private func expense(_ minor: Int, account: UUID, date: Date) -> Transaction {
        Transaction(
            id: UUID(), money: Money(amountMinor: minor, currency: .pln), kind: .expense,
            date: date, accountId: account, categoryId: nil, comment: "",
            needsReview: false, recurringRuleId: nil
        )
    }

    private let day = Date(timeIntervalSince1970: 1_753_000_000)
    private var dayRange: ClosedRange<Date> {
        Calendar.current.startOfDay(for: day)...day.addingTimeInterval(86_400)
    }

    func testSeedCreatesDefaultWorkspaceWithAccount() async throws {
        let store = try await makeSeededStore()

        let all = try await workspaces(store)
        XCTAssertEqual(all.map(\.id), [Workspace.defaultId])
        XCTAssertEqual(all.first?.name, Workspace.defaultName)

        let seeded = try await accounts(store, in: Workspace.defaultId)
        XCTAssertEqual(seeded.count, 1)
        XCTAssertTrue(seeded[0].isMain)
    }

    func testMigrationMovesUserCategoriesButKeepsSeedShared() async throws {
        let store = try makeStore()
        let custom = Rolyn.Category(
            id: UUID(), workspaceId: nil, name: "Parents", icon: "person.2.fill",
            colorHex: 0xFFC432, isSystem: false, kind: .expense
        )
        try await store.save(custom)

        try await store.seedIfNeeded()

        let all = try await categories(store, in: nil)
        XCTAssertEqual(
            all.first { $0.id == custom.id }?.workspaceId,
            Workspace.defaultId,
            "a user category belongs to the workspace"
        )
        XCTAssertNil(
            all.first { $0.id == Rolyn.Category.uncategorizedId }?.workspaceId,
            "a system category stays shared"
        )
        XCTAssertNil(
            all.first { $0.id == CategorySeed.ID.food }?.workspaceId,
            "a seeded category stays shared"
        )
    }

    func testAccountsAndTransactionsAreScopedToWorkspace() async throws {
        let store = try await makeSeededStore()
        let business = Workspace(id: UUID(), name: "Business")
        try await store.save(business)

        try await store.save(account("Business card", workspaceId: business.id, sortOrder: 1))
        let personalAccounts = try await accounts(store, in: Workspace.defaultId)
        let cash = try XCTUnwrap(personalAccounts.first)
        let businessAccounts = try await accounts(store, in: business.id)
        let card = try XCTUnwrap(businessAccounts.first { $0.name == "Business card" })

        XCTAssertEqual(
            Set(businessAccounts.map(\.name)), ["Cash", "Business card"],
            "a new workspace gets its own Cash on creation"
        )

        try await store.save(expense(100, account: cash.id, date: day))
        try await store.save(expense(250, account: card.id, date: day))

        let personalRecent = try await store.recent(
            limit: 10, accountIds: personalAccounts.map(\.id)
        )
        XCTAssertEqual(personalRecent.map(\.money.amountMinor), [100])

        let businessSummaries = try await store.summaries(
            in: dayRange, accountIds: businessAccounts.map(\.id)
        )
        XCTAssertEqual(businessSummaries.map(\.expenseMinor), [250])
    }

    func testCustomCategoriesAreScopedButSeedCatalogIsShared() async throws {
        let store = try await makeSeededStore()
        let business = Workspace(id: UUID(), name: "Business")
        try await store.save(business)

        let ads = Rolyn.Category(
            id: UUID(), workspaceId: business.id, name: "Ads", icon: "megaphone.fill",
            colorHex: 0xFF6B60, isSystem: false, kind: .expense
        )
        try await store.save(ads)

        let personal = try await categories(store, in: Workspace.defaultId)
        let inBusiness = try await categories(store, in: business.id)

        XCTAssertFalse(personal.contains { $0.id == ads.id }, "another workspace's category is not visible")
        XCTAssertTrue(inBusiness.contains { $0.id == ads.id })
        for scope in [personal, inBusiness] {
            XCTAssertTrue(scope.contains { $0.id == Rolyn.Category.uncategorizedId })
            XCTAssertTrue(scope.contains { $0.id == CategorySeed.ID.food })
        }
    }

    func testBudgetsAreScopedToWorkspace() async throws {
        let store = try await makeSeededStore()
        let business = Workspace(id: UUID(), name: "Business")
        try await store.save(business)

        try await store.saveBudget(Budget(
            id: UUID(), workspaceId: Workspace.defaultId,
            categoryId: CategorySeed.ID.food,
            limit: Money(amountMinor: 50_000, currency: .pln)
        ))
        try await store.saveBudget(Budget(
            id: UUID(), workspaceId: business.id,
            categoryId: CategorySeed.ID.transport,
            limit: Money(amountMinor: 120_000, currency: .pln)
        ))

        let personal = try await store.budgets(workspaceId: Workspace.defaultId)
        let inBusiness = try await store.budgets(workspaceId: business.id)
        let unscoped = try await store.budgets()
        XCTAssertEqual(personal.map(\.categoryId), [CategorySeed.ID.food])
        XCTAssertEqual(inBusiness.map(\.categoryId), [CategorySeed.ID.transport])
        XCTAssertEqual(unscoped.count, 2, "without a scope both are visible")
    }

    func testMainAccountIsPerWorkspace() async throws {
        let store = try await makeSeededStore()
        let business = Workspace(id: UUID(), name: "Business")
        try await store.save(business)
        try await store.save(account("Business card", workspaceId: business.id, sortOrder: 1))

        let personal = try await accounts(store, in: Workspace.defaultId)
        let inBusiness = try await accounts(store, in: business.id)
        XCTAssertEqual(personal.filter(\.isMain).count, 1)
        XCTAssertEqual(inBusiness.filter(\.isMain).count, 1)

        let card = try XCTUnwrap(inBusiness.first { !$0.isMain })
        try await store.setMainAccount(id: card.id)

        let personalAfter = try await accounts(store, in: Workspace.defaultId)
        let businessAfter = try await accounts(store, in: business.id)
        XCTAssertEqual(personalAfter.filter(\.isMain).count, 1)
        XCTAssertEqual(businessAfter.first { $0.isMain }?.id, card.id)
    }

    func testDeletingLastAccountOfWorkspaceLeavesCashInThatWorkspace() async throws {
        let store = try await makeSeededStore()
        let business = Workspace(id: UUID(), name: "Business")
        try await store.save(business)
        let businessAccounts = try await accounts(store, in: business.id)
        let seededCash = try XCTUnwrap(businessAccounts.first)

        try await store.deleteAccount(id: seededCash.id)

        let remaining = try await accounts(store, in: business.id)
        XCTAssertEqual(remaining.count, 1)
        XCTAssertEqual(remaining[0].name, "Cash")
        XCTAssertTrue(remaining[0].isMain)
        XCTAssertNotEqual(remaining[0].id, seededCash.id, "the old account was in fact deleted")

        let neighbour = try await accounts(store, in: Workspace.defaultId)
        XCTAssertEqual(neighbour.count, 1, "the neighbouring workspace is untouched")
    }

    func testDeleteWorkspaceCascadesAndSparesNeighbour() async throws {
        let store = try await makeSeededStore()
        let business = Workspace(id: UUID(), name: "Business")
        try await store.save(business)
        let businessAccounts = try await accounts(store, in: business.id)
        let personalAccounts = try await accounts(store, in: Workspace.defaultId)
        let card = try XCTUnwrap(businessAccounts.first)
        let cash = try XCTUnwrap(personalAccounts.first)

        try await store.save(expense(250, account: card.id, date: day))
        try await store.save(expense(100, account: cash.id, date: day))
        try await store.saveBudget(Budget(
            id: UUID(), workspaceId: business.id, categoryId: CategorySeed.ID.food,
            limit: Money(amountMinor: 10_000, currency: .pln)
        ))
        let ads = Rolyn.Category(
            id: UUID(), workspaceId: business.id, name: "Ads", icon: "megaphone.fill",
            colorHex: 0xFF6B60, isSystem: false, kind: .expense
        )
        try await store.save(ads)

        try await store.deleteWorkspace(id: business.id)

        let remainingWorkspaces = try await workspaces(store)
        XCTAssertEqual(remainingWorkspaces.map(\.id), [Workspace.defaultId])
        let orphanAccounts = try await accounts(store, in: business.id)
        XCTAssertTrue(orphanAccounts.isEmpty)
        let orphanBudgets = try await store.budgets(workspaceId: business.id)
        XCTAssertTrue(orphanBudgets.isEmpty)

        let allCategories = try await categories(store, in: nil)
        XCTAssertFalse(allCategories.contains { $0.id == ads.id })
        XCTAssertTrue(
            allCategories.contains { $0.id == CategorySeed.ID.food },
            "the shared catalog is not removed with the workspace"
        )

        let survivors = try await store.recent(limit: 10, accountIds: [cash.id])
        XCTAssertEqual(survivors.map(\.money.amountMinor), [100])
        let survivorSummaries = try await store.summaries(in: dayRange, accountIds: [cash.id])
        XCTAssertEqual(survivorSummaries.map(\.expenseMinor), [100])
        let goneSummaries = try await store.summaries(in: dayRange, accountIds: [card.id])
        XCTAssertTrue(goneSummaries.isEmpty, "aggregates of the deleted workspace went with it")
    }

    func testLastWorkspaceCannotBeDeleted() async throws {
        let store = try await makeSeededStore()

        do {
            try await store.deleteWorkspace(id: Workspace.defaultId)
            XCTFail("the last workspace cannot be deleted")
        } catch StoreError.lastWorkspace {
        }

        let remaining = try await workspaces(store)
        XCTAssertEqual(remaining.map(\.id), [Workspace.defaultId])
    }
}

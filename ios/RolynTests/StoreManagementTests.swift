import XCTest
import SwiftData
@testable import Rolyn

final class StoreManagementTests: XCTestCase {

    private func makeStore() throws -> RolynStore {
        let container = try DataStack.makeContainer(inMemory: true)
        return RolynStore(modelContainer: container)
    }

    private let baseDate = Date(timeIntervalSince1970: 1_753_000_000)

    private func account(
        _ name: String, currency: Currency = .pln, order: Int = 0,
        includeInBalance: Bool = true, isMain: Bool = false
    ) -> Account {
        Account(id: UUID(), name: name, iconAsset: "creditcard", currency: currency,
                initialBalance: Money(amountMinor: 0, currency: currency), sortOrder: order,
                includeInBalance: includeInBalance, isMain: isMain)
    }

    private func category(_ name: String) -> Rolyn.Category {
        Rolyn.Category(id: UUID(), name: name, icon: "tag", colorHex: 0xFF0000,
                           parentId: nil, isSystem: false)
    }

    private func expense(_ minor: Int, account: UUID, category: UUID? = nil, offsetDays: Int = 0) -> Transaction {
        Transaction(
            id: UUID(), money: Money(amountMinor: minor, currency: .pln), kind: .expense,
            date: baseDate.addingTimeInterval(Double(offsetDays) * 86_400),
            accountId: account, categoryId: category, comment: "",
            needsReview: false, recurringRuleId: nil
        )
    }

    @MainActor
    func testConcurrentBootstrapReturnsOneStoreInstance() async throws {
        let deps = AppDependencies(inMemory: true)
        let identities = try await withThrowingTaskGroup(of: ObjectIdentifier.self) { group in
            for _ in 0..<8 {
                group.addTask {
                    ObjectIdentifier(try await deps.bootstrap())
                }
            }
            var result: [ObjectIdentifier] = []
            for try await identity in group { result.append(identity) }
            return result
        }

        XCTAssertEqual(Set(identities).count, 1)
    }

    func testPageReturnsSliceNewestFirst() async throws {
        let store = try makeStore()
        let acc = UUID()
        for i in 0..<10 {
            try await store.save(expense(100 + i, account: acc, offsetDays: i))
        }

        let firstPage = try await store.page(limit: 4, offset: 0)
        XCTAssertEqual(firstPage.count, 4)
        XCTAssertEqual(firstPage[0].money.amountMinor, 109, "newest first")

        let secondPage = try await store.page(limit: 4, offset: 4)
        XCTAssertEqual(secondPage.count, 4)
        XCTAssertEqual(secondPage[0].money.amountMinor, 105)

        let lastPage = try await store.page(limit: 4, offset: 8)
        XCTAssertEqual(lastPage.count, 2, "the tail is shorter than a page")
    }

    func testPageBeyondEndIsEmpty() async throws {
        let store = try makeStore()
        try await store.save(expense(100, account: UUID()))
        let page = try await store.page(limit: 10, offset: 50)
        XCTAssertTrue(page.isEmpty)
    }

    func testPagesDoNotOverlap() async throws {
        let store = try makeStore()
        let acc = UUID()
        for i in 0..<6 { try await store.save(expense(100 + i, account: acc, offsetDays: i)) }

        let a = try await store.page(limit: 3, offset: 0)
        let b = try await store.page(limit: 3, offset: 3)
        let idsA = Set(a.map(\.id)), idsB = Set(b.map(\.id))
        XCTAssertTrue(idsA.isDisjoint(with: idsB))
        XCTAssertEqual(idsA.count + idsB.count, 6)
    }

    func testDeleteLastAccountCreatesCleanCashFallback() async throws {
        let store = try makeStore()
        let only = account("Cash")
        try await store.save(only)
        try await store.save(expense(500, account: only.id))

        try await store.deleteAccount(id: only.id)

        let accounts: [Account] = try await store.all()
        XCTAssertEqual(accounts.count, 1)
        XCTAssertEqual(accounts[0].name, "Cash")
        XCTAssertNotEqual(accounts[0].id, only.id)
        XCTAssertTrue(accounts[0].isMain)
        let remaining = try await store.recent(limit: 10)
        XCTAssertTrue(remaining.isEmpty)
    }

    func testExactlyOneAccountCanBeMain() async throws {
        let store = try makeStore()
        let cash = account("Cash", order: 0)
        let bank = account("Bank", order: 1)
        try await store.save(cash)
        try await store.save(bank)

        var accounts: [Account] = try await store.all()
        XCTAssertEqual(accounts.filter(\.isMain).map(\.id), [cash.id])

        try await store.setMainAccount(id: bank.id)

        accounts = try await store.all()
        XCTAssertEqual(accounts.filter(\.isMain).map(\.id), [bank.id])
    }

    func testDeletingMainAccountPromotesRemainingAccount() async throws {
        let store = try makeStore()
        let main = account("Main", order: 0, isMain: true)
        let next = account("Next", order: 1)
        try await store.save(main)
        try await store.save(next)

        try await store.deleteAccount(id: main.id)

        let accounts: [Account] = try await store.all()
        XCTAssertEqual(accounts.count, 1)
        XCTAssertEqual(accounts[0].id, next.id)
        XCTAssertTrue(accounts[0].isMain)
    }

    @MainActor
    func testDeleteConfirmationKeepsTargetUntilActionRuns() async throws {
        let deps = AppDependencies(inMemory: true)
        try await deps.bootstrap()
        let bank = account("Delete me", order: 1)
        try await deps.accounts.save(bank)
        let viewModel = AccountsViewModel(deps: deps)
        await viewModel.load()

        await viewModel.requestDelete(id: bank.id)
        XCTAssertTrue(viewModel.showDeleteConfirmation)
        viewModel.showDeleteConfirmation = false
        await viewModel.confirmDelete()

        let accounts: [Account] = try await deps.accounts.all()
        XCTAssertFalse(accounts.contains(where: { $0.id == bank.id }))
    }

    func testReorderRewritesSortOrderAndSkipsUnlistedAccounts() async throws {
        let store = try makeStore()
        let cash = account("Cash", order: 0)
        let card = account("Card", order: 1)
        let savings = account("Savings", order: 2)
        var foreign = account("Till", order: 5)
        foreign.workspaceId = UUID()
        for item in [cash, card, savings, foreign] { try await store.save(item) }

        try await store.reorder(ids: [savings.id, cash.id, card.id])

        let accounts: [Account] = try await store.all()
        let reordered = accounts.filter { $0.workspaceId == cash.workspaceId }
        XCTAssertEqual(reordered.map(\.name), ["Savings", "Cash", "Card"])
        XCTAssertEqual(reordered.map(\.sortOrder), [0, 1, 2])
        XCTAssertEqual(
            accounts.first { $0.id == foreign.id }?.sortOrder, 5,
            "reordering in one workspace does not renumber other workspaces' accounts"
        )
    }

    @MainActor
    func testReorderSurvivesEditingMovedAccount() async throws {
        let deps = AppDependencies(inMemory: true)
        try await deps.bootstrap()
        let card = account("Card", order: 1)
        let savings = account("Savings", order: 2)
        try await deps.accounts.save(card)
        try await deps.accounts.save(savings)
        let viewModel = AccountsViewModel(deps: deps)
        await viewModel.load()
        let seeded = viewModel.rows[0].name

        viewModel.moveRow(from: 2, to: 0)
        await viewModel.persistOrder()
        XCTAssertEqual(viewModel.rows.map(\.name), ["Savings", seeded, "Card"])

        viewModel.startEdit(id: savings.id)
        let edited = try XCTUnwrap(viewModel.editing)
        try await deps.accounts.save(edited)
        await viewModel.load()

        XCTAssertEqual(viewModel.rows.map(\.name), ["Savings", seeded, "Card"])
    }

    func testDeleteAccountCascadesTransactionsAndSummaries() async throws {
        let store = try makeStore()
        let doomed = account("Doomed", order: 0)
        let kept = account("Kept", order: 1)
        try await store.save(doomed)
        try await store.save(kept)

        try await store.save(expense(5_000, account: doomed.id))
        try await store.save(expense(3_000, account: doomed.id, offsetDays: 1))
        try await store.save(expense(1_000, account: kept.id))

        try await store.deleteAccount(id: doomed.id)

        let accounts: [Account] = try await store.all()
        XCTAssertEqual(accounts.map(\.name), ["Kept"])

        let remaining = try await store.recent(limit: 10)
        XCTAssertEqual(remaining.count, 1, "only the kept account's transactions remain")
        XCTAssertEqual(remaining[0].accountId, kept.id)

        let summaries = try await store.summaries(
            in: baseDate.addingTimeInterval(-86_400)...baseDate.addingTimeInterval(5 * 86_400)
        )
        let total = summaries.reduce(0) { $0 + $1.expenseMinor }
        XCTAssertEqual(total, 1_000, "aggregates of the deleted account were rolled back")
    }

    func testDeleteAccountRemovesIncomingTransfers() async throws {
        let store = try makeStore()
        let source = account("Source", order: 0)
        let target = account("Target", order: 1)
        try await store.save(source)
        try await store.save(target)

        let transfer = Transaction(
            id: UUID(), money: Money(amountMinor: 2_000, currency: .pln),
            kind: .transfer(toAccountId: target.id), date: baseDate,
            accountId: source.id, categoryId: nil, comment: "",
            needsReview: false, recurringRuleId: nil
        )
        try await store.save(transfer)

        try await store.deleteAccount(id: target.id)

        let remaining = try await store.recent(limit: 10)
        XCTAssertTrue(remaining.isEmpty, "a transfer with no destination was deleted")
    }

    func testTransactionCountForAccount() async throws {
        let store = try makeStore()
        let acc = account("A", order: 0)
        let other = account("B", order: 1)
        try await store.save(acc)
        try await store.save(other)
        try await store.save(expense(100, account: acc.id))
        try await store.save(expense(200, account: acc.id, offsetDays: 1))
        try await store.save(expense(300, account: other.id))

        let count = try await store.transactionCount(accountId: acc.id)
        XCTAssertEqual(count, 2)
    }

    func testIncludeInBalanceRoundTrips() async throws {
        let store = try makeStore()
        let excluded = account("Savings", order: 0, includeInBalance: false)
        let included = account("Cash", order: 1, includeInBalance: true)
        try await store.save(excluded)
        try await store.save(included)

        let accounts: [Account] = try await store.all()
        XCTAssertEqual(accounts.first { $0.name == "Savings" }?.includeInBalance, false)
        XCTAssertEqual(accounts.first { $0.name == "Cash" }?.includeInBalance, true)
    }

    func testIncludeInBalanceDefaultsToTrue() async throws {
        let store = try makeStore()
        try await store.seedIfNeeded()
        let accounts: [Account] = try await store.all()
        XCTAssertEqual(accounts.count, 1)
        XCTAssertTrue(accounts[0].includeInBalance, "the seeded account is included in the balance")
        XCTAssertTrue(accounts[0].isMain, "the seeded account is always Main")
    }

    func testExcludedAccountStillHasBalanceComputed() async throws {
        let store = try makeStore()
        let excluded = Account(
            id: UUID(), name: "Savings", iconAsset: "banknote.fill", currency: .pln,
            initialBalance: Money(amountMinor: 50_000, currency: .pln), sortOrder: 0,
            includeInBalance: false
        )
        try await store.save(excluded)
        try await store.save(expense(10_000, account: excluded.id, offsetDays: 0))

        let balances = try await store.balancesByAccount()
        XCTAssertEqual(balances[excluded.id], 40_000)
    }

    func testIconColorRoundTrips() async throws {
        let store = try makeStore()
        let logo = Data([0x89, 0x50, 0x4E, 0x47])
        let styled = Account(
            id: UUID(), name: "Card", iconAsset: "creditcard.fill", iconColorHex: 0x1D6FE8,
            imageData: logo,
            currency: .pln, initialBalance: Money(amountMinor: 0, currency: .pln), sortOrder: 0
        )
        try await store.save(styled)
        let accounts: [Account] = try await store.all()
        XCTAssertEqual(accounts[0].iconColorHex, 0x1D6FE8)
        XCTAssertEqual(accounts[0].imageData, logo)
    }

    func testSuggestedParentCategoriesMatchExpenseAndIncomeCatalogs() {
        XCTAssertEqual(
            CatalogPresets.expenseCategoryTemplates.map(\.name),
            ["Home", "Food & Drinks", "Transport", "Financial Services", "Subscriptions", "Fashion",
             "Health & Wellness", "Family", "Pets", "Gifts & Giving"]
        )
        XCTAssertEqual(
            CatalogPresets.incomeCategoryTemplates.map(\.name),
            ["Salary & Work", "Investments", "Other Income"]
        )
        XCTAssertTrue(CatalogPresets.expenseCategoryTemplates.allSatisfy { $0.kind == .expense })
        XCTAssertTrue(CatalogPresets.incomeCategoryTemplates.allSatisfy { $0.kind == .income })
        XCTAssertEqual(
            CatalogPresets.expenseCategoryGroups.first(where: { $0.name == "Fashion" })?.children.map(\.name),
            ["Clothing", "Sneakers & Shoes", "Accessories"]
        )
        XCTAssertTrue(CatalogPresets.categoryGroups(for: .expense).flatMap(\.children).allSatisfy {
            $0.parentName != nil
        })
    }

    @MainActor
    func testSuggestedGroupCreatesParentAndReparentsExistingCategory() async throws {
        throw XCTSkip("CategoriesViewModel.suggestedGroups/addGroup were removed by the category add-existing refactor; rewrite this for the new flow.")
    }

    func testCannotNestAParentThatAlreadyHasChildren() async throws {
        let store = try makeStore()
        let root = category("Root")
        var parent = category("Parent")
        var child = category("Child")
        child.parentId = parent.id
        try await store.save(root)
        try await store.save(parent)
        try await store.save(child)
        parent.parentId = root.id
        do {
            try await store.save(parent)
            XCTFail("A parent with children must stay at the root")
        } catch let error as StoreError {
            XCTAssertEqual(error, .categoryDepth)
        }
        let saved: [Rolyn.Category] = try await store.all()
        XCTAssertNil(saved.first { $0.id == parent.id }?.parentId)
    }

    func testCannotUseSelfOrMissingCategoryAsParent() async throws {
        let store = try makeStore()
        var child = category("Child")
        try await store.save(child)
        for parentId in [child.id, UUID()] {
            child.parentId = parentId
            do {
                try await store.save(child)
                XCTFail("Invalid parent must be rejected")
            } catch let error as StoreError {
                XCTAssertEqual(error, .categoryDepth)
            }
        }
    }

    @MainActor
    func testLegacyHierarchyIsFlattenedWithoutLosingCategories() async throws {
        let container = try DataStack.makeContainer(inMemory: true)
        let context = ModelContext(container)
        let root = category("Root")
        var child = category("Child")
        child.parentId = root.id
        var grandchild = category("Grandchild")
        grandchild.parentId = child.id
        var orphan = category("Orphan")
        orphan.parentId = UUID()
        var cyclic = category("Cycle")
        cyclic.parentId = cyclic.id
        let categories = [root, child, grandchild, orphan, cyclic]
        for category in categories {
            context.insert(CategoryRecord(
                id: category.id, name: category.name, icon: category.icon,
                colorHex: Int(category.colorHex), parentId: category.parentId,
                isSystem: false
            ))
        }
        try context.save()
        let store = RolynStore(modelContainer: container)
        let repaired: [Rolyn.Category] = try await store.all()
        XCTAssertEqual(Set(repaired.map(\.id)), Set(categories.map(\.id)))
        XCTAssertEqual(repaired.first { $0.id == child.id }?.parentId, root.id)
        XCTAssertEqual(repaired.first { $0.id == grandchild.id }?.parentId, root.id)
        XCTAssertNil(repaired.first { $0.id == orphan.id }?.parentId)
        XCTAssertNil(repaired.first { $0.id == cyclic.id }?.parentId)
        let reloaded: [Rolyn.Category] = try await RolynStore(modelContainer: container).all()
        XCTAssertEqual(reloaded.first { $0.id == grandchild.id }?.parentId, root.id)
    }

    func testCannotAddGrandchild() async throws {
        let store = try makeStore()
        let root = category("Root")
        var child = category("Child")
        child.parentId = root.id
        var grandchild = category("Grandchild")
        grandchild.parentId = child.id
        try await store.save(root)
        try await store.save(child)
        do {
            try await store.save(grandchild)
            XCTFail("Third level must be rejected")
        } catch let error as StoreError {
            XCTAssertEqual(error, .categoryDepth)
        }
    }

    @MainActor
    func testNestedCategorySearchKeepsItsParentAndExpandsResults() async throws {
        let deps = AppDependencies(inMemory: true)
        _ = try await deps.bootstrap()
        let scope = try await deps.activeScope()
        var root = category("Search parent")
        root.workspaceId = scope.workspace.id
        var child = category("Unique nested result")
        child.workspaceId = scope.workspace.id
        child.parentId = root.id
        try await deps.categories.save(root)
        try await deps.categories.save(child)
        let model = CategoriesViewModel(deps: deps)
        await model.load()
        model.searchText = "nested result"
        XCTAssertEqual(model.visibleGroups.map(\.id), [root.id])
        XCTAssertEqual(model.visibleGroups.first?.children.map(\.id), [child.id])
        XCTAssertTrue(model.isExpanded(root.id))
        model.startEdit(id: root.id)
        XCTAssertTrue(model.possibleParents.isEmpty)
    }

    func testDeleteSystemCategoryThrows() async throws {
        let store = try makeStore()
        try await store.seedIfNeeded()

        do {
            try await store.deleteCategory(id: Rolyn.Category.uncategorizedId)
            XCTFail("expected a systemCategory error")
        } catch let error as StoreError {
            XCTAssertEqual(error, .systemCategory)
        }
    }

    func testDeleteCategoryReassignsTransactions() async throws {
        let store = try makeStore()
        try await store.seedIfNeeded()
        let food = category("Food")
        try await store.save(food)

        let acc = UUID()
        try await store.save(expense(5_000, account: acc, category: food.id))
        try await store.save(expense(2_000, account: acc, category: food.id, offsetDays: 1))

        try await store.deleteCategory(id: food.id)

        let categories: [Rolyn.Category] = try await store.all()
        XCTAssertFalse(categories.contains { $0.id == food.id })

        let txs = try await store.recent(limit: 10)
        XCTAssertEqual(txs.count, 2, "the transactions were kept")
        XCTAssertTrue(txs.allSatisfy { $0.categoryId == Rolyn.Category.uncategorizedId },
                      "moved to Uncategorized")
    }

    func testDeleteCategoryKeepsSummariesIntact() async throws {
        let store = try makeStore()
        try await store.seedIfNeeded()
        let food = category("Food")
        try await store.save(food)
        try await store.save(expense(5_000, account: UUID(), category: food.id))

        try await store.deleteCategory(id: food.id)

        let summaries = try await store.summaries(
            in: baseDate.addingTimeInterval(-86_400)...baseDate.addingTimeInterval(86_400)
        )
        XCTAssertEqual(summaries.reduce(0) { $0 + $1.expenseMinor }, 5_000,
                       "daily totals do not depend on the category")
    }

    func testDeleteParentCategoryPromotesChildren() async throws {
        let store = try makeStore()
        try await store.seedIfNeeded()
        let parent = category("Parent")
        try await store.save(parent)
        var child = category("Child")
        child.parentId = parent.id
        try await store.save(child)

        try await store.deleteCategory(id: parent.id)

        let categories: [Rolyn.Category] = try await store.all()
        let survivor = categories.first { $0.id == child.id }
        XCTAssertNotNil(survivor)
        XCTAssertNil(survivor?.parentId, "the child moved up to the top level")
    }

    func testTransactionCountForCategory() async throws {
        let store = try makeStore()
        try await store.seedIfNeeded()
        let food = category("Food")
        try await store.save(food)
        let acc = UUID()
        try await store.save(expense(100, account: acc, category: food.id))
        try await store.save(expense(200, account: acc, category: nil, offsetDays: 1))

        let count = try await store.transactionCount(categoryId: food.id)
        XCTAssertEqual(count, 1)
    }
}

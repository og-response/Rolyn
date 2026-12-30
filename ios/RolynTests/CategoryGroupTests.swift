import SwiftData
import XCTest
@testable import Rolyn

final class CategoryGroupTests: XCTestCase {
    private let workspace = Workspace.defaultId

    private func makeStore() async throws -> RolynStore {
        let store = RolynStore(modelContainer: try DataStack.makeContainer(inMemory: true))
        try await store.save(Workspace(id: workspace, name: "Personal"))
        return store
    }

    private func category(_ name: String, parent: UUID? = nil, group: CategoryGroup? = nil) -> Rolyn.Category {
        Rolyn.Category(id: UUID(), workspaceId: workspace, name: name, icon: "tag.fill", colorHex: 0x112233,
                       parentId: parent, group: group)
    }

    private func expense(_ minor: Int, _ category: UUID) -> Transaction {
        Transaction(id: UUID(), money: Money(amountMinor: minor, currency: .pln), kind: .expense, date: Date(),
                    accountId: UUID(), categoryId: category, comment: "", needsReview: false, recurringRuleId: nil)
    }

    private func groups(_ store: RolynStore) async throws -> [CategoryGroup] {
        CategoryGroup.all(in: try await store.all(workspaceId: workspace))
    }

    func testGroupBudgetCoversMembersAndTheirSubcategories() {
        let home = CategoryGroup(id: UUID(), name: "Home", icon: "house.fill", colorHex: 0xFF0000)
        let rent = category("Rent", group: home)
        let water = category("Water", parent: rent.id)
        let fun = category("Fun")
        let range = Date().addingTimeInterval(-86_400)...Date().addingTimeInterval(86_400)
        let budgets = [home.id, water.id, fun.id].map {
            Budget(id: UUID(), categoryId: $0, limit: Money(amountMinor: 10_000, currency: .pln))
        }
        let progress = BudgetEngine.progress(
            budgets: budgets, transactions: [expense(1_000, rent.id), expense(500, water.id), expense(300, fun.id)],
            categories: [rent, water, fun], range: range, now: Date()
        )
        let spent = Dictionary(uniqueKeysWithValues: progress.map { ($0.budget.categoryId, $0.spentMinor) })
        XCTAssertEqual(spent, [home.id: 1_500, water.id: 500, fun.id: 300])
        let summary = BudgetEngine.summary(progress)
        XCTAssertEqual(summary.spentMinor, 1_800)
        XCTAssertEqual(summary.limitMinor, 20_000)
    }

    func testStatisticsAddUpEachGroup() {
        let home = CategoryGroup(id: UUID(), name: "Home", icon: "house.fill", colorHex: 0xFF0000)
        let rent = category("Rent", group: home), power = category("Power", group: home), fun = category("Fun")
        let water = category("Water", parent: rent.id)
        let categories = [rent, power, fun, water]
        let breakdown = StatsAggregator.breakdown(
            transactions: [expense(600, water.id), expense(100, power.id), expense(300, fun.id)],
            categories: categories, kind: .expense, currency: .pln, expanded: [rent.id]
        )
        let totals = StatsAggregator.groupTotals(breakdown, categories: categories)
        XCTAssertEqual(totals.map(\.group), [home])
        XCTAssertEqual(totals.first?.amountMinor, 700)
        XCTAssertEqual(totals.first?.share ?? 0, 0.7, accuracy: 0.0001)
    }

    func testMembersMoveAndAnEmptyGroupDisappearsWithItsBudget() async throws {
        let store = try await makeStore()
        let rent = category("Rent"), power = category("Power")
        try await store.save(rent)
        try await store.save(power)
        var home = CategoryGroup(id: UUID(), name: "Home", icon: "house.fill", colorHex: 0xFF0000)
        try await store.saveGroup(home, members: [rent.id, power.id], workspaceId: workspace)
        try await store.saveBudget(Budget(id: UUID(), categoryId: home.id, limit: Money(amountMinor: 1, currency: .pln)))

        home.name = "Flat"
        try await store.saveGroup(home, members: [rent.id, power.id], workspaceId: workspace)
        var current = try await groups(store)
        XCTAssertEqual(current, [home])

        let bills = CategoryGroup(id: UUID(), name: "Bills", icon: "folder.fill", colorHex: 0x00FF00)
        try await store.saveGroup(bills, members: [power.id], workspaceId: workspace)
        current = try await groups(store)
        XCTAssertEqual(current, [bills, home])
        var budgets = try await store.budgets(workspaceId: workspace)
        XCTAssertEqual(budgets.count, 1)

        try await store.saveGroup(bills, members: [rent.id, power.id], workspaceId: workspace)
        current = try await groups(store)
        budgets = try await store.budgets(workspaceId: workspace)
        XCTAssertEqual(current, [bills])
        XCTAssertTrue(budgets.isEmpty)
    }

    func testUngroupingKeepsCategoriesAndOperations() async throws {
        let store = try await makeStore()
        let rent = category("Rent")
        try await store.save(rent)
        let cash = Account(id: UUID(), name: "Cash", iconAsset: "banknote.fill", currency: .pln,
                           initialBalance: Money(amountMinor: 0, currency: .pln), sortOrder: 0, isMain: true)
        try await store.save(cash)
        var operation = expense(900, rent.id)
        operation.accountId = cash.id
        try await store.save(operation)
        let home = CategoryGroup(id: UUID(), name: "Home", icon: "house.fill", colorHex: 0xFF0000)
        try await store.saveGroup(home, members: [rent.id], workspaceId: workspace)
        try await store.saveGroup(home, members: [], workspaceId: workspace)

        let left = try await groups(store)
        let kept = try await store.recent(limit: 5, accountIds: nil)
        let categories: [Rolyn.Category] = try await store.all(workspaceId: workspace)
        XCTAssertTrue(left.isEmpty)
        XCTAssertEqual(kept.map(\.categoryId), [rent.id])
        XCTAssertTrue(categories.contains { $0.id == rent.id })
    }

    func testDeletingACategoryPassesItsGroupToTheChildren() async throws {
        let store = try await makeStore()
        let rent = category("Rent")
        let water = category("Water", parent: rent.id)
        try await store.save(rent)
        try await store.save(water)
        let home = CategoryGroup(id: UUID(), name: "Home", icon: "house.fill", colorHex: 0xFF0000)
        try await store.saveGroup(home, members: [rent.id], workspaceId: workspace)
        try await store.saveBudget(Budget(id: UUID(), categoryId: home.id, limit: Money(amountMinor: 1, currency: .pln)))
        try await store.deleteCategory(id: rent.id)
        let current = try await groups(store)
        let budgets = try await store.budgets(workspaceId: workspace)
        XCTAssertEqual(current, [home])
        XCTAssertEqual(budgets.count, 1)
        try await store.deleteCategory(id: water.id)
        let after = try await store.budgets(workspaceId: workspace)
        XCTAssertTrue(after.isEmpty)
    }

    func testGroupsSurviveBackupAndSharing() async throws {
        let store = try await makeStore()
        let rent = category("Rent")
        try await store.save(rent)
        try await store.save(Account(id: UUID(), name: "Cash", iconAsset: "banknote.fill", currency: .pln,
                                     initialBalance: Money(amountMinor: 0, currency: .pln), sortOrder: 0, isMain: true))
        let home = CategoryGroup(id: UUID(), name: "Home", icon: "house.fill", colorHex: 0xFF0000)
        try await store.saveGroup(home, members: [rent.id], workspaceId: workspace)
        try await store.saveBudget(Budget(id: UUID(), categoryId: home.id, limit: Money(amountMinor: 1, currency: .pln)))

        let archive = try await store.makeBackupArchive(createdAt: Date())
        XCTAssertEqual(archive.version, 2)
        let restored = RolynStore(modelContainer: try DataStack.makeContainer(inMemory: true))
        try await restored.restore(from: try BackupArchive.decode(archive.encoded()))
        let copied = try await groups(restored)
        XCTAssertEqual(copied, [home])

        let descriptor = SharedWorkspaceDescriptor(id: UUID(), zoneName: "z", ownerName: "o", isOwner: true,
                                                   timeZone: "Europe/Warsaw", accountName: "a", ready: true, sourceID: workspace)
        let shared = try WorkspaceSharingService.remap(
            try await store.sharingSnapshot(workspaceID: workspace), sourceID: workspace, descriptor: descriptor
        )
        try WorkspaceSharingService.validate(shared, workspaceID: descriptor.id)
        let projected = try SharedRecordCodec.projection(shared, workspaceID: descriptor.id)
        XCTAssertEqual(projected.count, shared.count)
        let groupIDs = try SharedRecordCodec.groupIDs(in: shared)
        XCTAssertEqual(groupIDs.count, 1)
        XCTAssertFalse(groupIDs.contains(home.id))
        let budget = try JSONDecoder().decode(SharedBudgetValue.self, from: try XCTUnwrap(shared.first { $0.kind == "Budget" }).payload)
        XCTAssertEqual(groupIDs, [budget.categoryId])
    }
}

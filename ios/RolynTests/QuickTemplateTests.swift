import SwiftData
import XCTest
@testable import Rolyn

final class QuickTemplateTests: XCTestCase {
    private let workspace = Workspace.defaultId

    private func makeStore() async throws -> (RolynStore, Account, Rolyn.Category) {
        let store = RolynStore(modelContainer: try DataStack.makeContainer(inMemory: true))
        try await store.save(Workspace(id: workspace, name: "Personal"))
        let cash = Account(id: UUID(), name: "Cash", iconAsset: "banknote.fill", currency: .pln,
                           initialBalance: Money(amountMinor: 0, currency: .pln), sortOrder: 0, isMain: true)
        let food = Rolyn.Category(id: UUID(), workspaceId: workspace, name: "Food", icon: "fork.knife", colorHex: 0x112233)
        try await store.save(cash)
        try await store.save(food)
        return (store, cash, food)
    }

    private func template(_ account: Account, _ category: Rolyn.Category, name: String = "Coffee") -> QuickTemplate {
        QuickTemplate(id: UUID(), workspaceId: workspace, name: name, money: Money(amountMinor: 1_450, currency: .pln),
                      accountId: account.id, categoryId: category.id, createdAt: Date(timeIntervalSince1970: 1_000))
    }

    @MainActor
    private func tile(_ template: QuickTemplate, _ account: Account, _ category: Rolyn.Category) throws -> QuickTemplateTile {
        try XCTUnwrap(HomeViewModel.templateTiles([template], accounts: [account], categoryById: [category.id: category])?.first)
    }

    func testTemplatesFollowTheirCategoryAndAccount() async throws {
        let (store, cash, food) = try await makeStore()
        var coffee = template(cash, food)
        try await store.saveQuickTemplate(coffee)
        coffee.name = "Flat white"
        try await store.saveQuickTemplate(coffee)
        var stored = try await store.quickTemplates(workspaceId: workspace)
        XCTAssertEqual(stored, [coffee])

        try await store.deleteCategory(id: food.id)
        stored = try await store.quickTemplates(workspaceId: workspace)
        XCTAssertEqual(stored.first?.categoryId, Rolyn.Category.uncategorizedId)
        try await store.deleteAccount(id: cash.id)
        stored = try await store.quickTemplates(workspaceId: workspace)
        XCTAssertTrue(stored.isEmpty)
    }

    func testTemplatesSurviveBackupAndSharing() async throws {
        let (store, cash, food) = try await makeStore()
        let coffee = template(cash, food)
        try await store.saveQuickTemplate(coffee)
        let archive = try await store.makeBackupArchive(createdAt: Date())
        XCTAssertEqual(archive.version, 2)
        let restored = RolynStore(modelContainer: try DataStack.makeContainer(inMemory: true))
        try await restored.restore(from: try BackupArchive.decode(archive.encoded()))
        let copied = try await restored.quickTemplates(workspaceId: workspace)
        XCTAssertEqual(copied, [coffee])

        let descriptor = SharedWorkspaceDescriptor(id: UUID(), zoneName: "z", ownerName: "o", isOwner: true,
                                                   timeZone: "Europe/Warsaw", accountName: "a", ready: true, sourceID: workspace)
        let shared = try WorkspaceSharingService.remap(
            try await store.sharingSnapshot(workspaceID: workspace), sourceID: workspace, descriptor: descriptor
        )
        try WorkspaceSharingService.validate(shared, workspaceID: descriptor.id)
        let entity = try XCTUnwrap(shared.first { $0.kind == "QuickTemplate" })
        let value = try JSONDecoder().decode(QuickTemplateValue.self, from: entity.payload)
        XCTAssertTrue(shared.contains { $0.kind == "Account" && $0.id == value.accountId })
        XCTAssertTrue(shared.contains { $0.kind == "Category" && $0.id == value.categoryId })
        let projected = try SharedRecordCodec.projection(shared.filter { $0.id != value.categoryId }, workspaceID: descriptor.id)
        XCTAssertFalse(projected.contains { $0.kind == "QuickTemplate" })
    }

    @MainActor
    func testTileCarriesEverythingTheWidgetNeeds() async throws {
        let (_, cash, food) = try await makeStore()
        let tile = try tile(template(cash, food, name: ""), cash, food)
        XCTAssertEqual(tile.name, "Food")
        XCTAssertEqual(tile.icon, "fork.knife")
        XCTAssertEqual(tile.amountMinor, 1_450)
        XCTAssertNil(HomeViewModel.templateTiles([template(cash, food)], accounts: [], categoryById: [:]))
    }

    @MainActor
    func testOneTapQueuesOneExpenseThatCanBeUndone() async throws {
        let suite = "test.Rolyn.templates.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let (_, cash, food) = try await makeStore()
        let coffee = try tile(template(cash, food), cash, food)
        let now = Date(timeIntervalSince1970: 5_000)
        var queue: [PendingExpense] = []
        func tap(_ after: TimeInterval) -> Bool {
            QuickTemplateTap.log(coffee, now: now.addingTimeInterval(after), defaults: defaults) { queue.append($0); return true }
        }
        XCTAssertTrue(tap(0))
        XCTAssertTrue(tap(0.4))
        XCTAssertEqual(queue.count, 1)
        XCTAssertEqual(queue.first?.comment, "Coffee")
        XCTAssertEqual(queue.first?.accountId, cash.id)

        let undo = QuickTemplateTap.undoable(now: now.addingTimeInterval(3), pending: queue, defaults: defaults)
        XCTAssertEqual(undo?.expenseId, queue.first?.id)
        XCTAssertNil(QuickTemplateTap.undoable(now: now.addingTimeInterval(7), pending: queue, defaults: defaults))
        XCTAssertNil(QuickTemplateTap.undoable(now: now.addingTimeInterval(3), pending: [], defaults: defaults))
        XCTAssertTrue(tap(10))
        XCTAssertEqual(queue.count, 2)
        XCTAssertFalse(QuickTemplateTap.log(coffee, now: now.addingTimeInterval(20), defaults: defaults) { _ in false })
    }

    @MainActor
    func testScreenStopsAtTheLimit() async throws {
        let deps = AppDependencies(inMemory: true)
        _ = try await deps.bootstrap()
        let model = QuickTemplatesViewModel(deps: deps)
        await model.load()
        for index in 0...QuickTemplate.limit {
            var draft = try XCTUnwrap(model.draft())
            draft.name = "Item \(index)"
            draft.money.amountMinor = 100
            await model.save(draft)
        }
        XCTAssertEqual(model.templates.count, QuickTemplate.limit)
        XCTAssertFalse(model.canAdd)
        await model.delete(try XCTUnwrap(model.templates.first))
        XCTAssertTrue(model.canAdd)
        XCTAssertNil(model.errorMessage)
    }

    @MainActor
    func testControlOpensANewExpense() async throws {
        LaunchRoute.shared.url = nil
        _ = try await OpenAddExpenseIntent().perform()
        XCTAssertEqual(LaunchRoute.shared.url, WidgetLink.addExpense)
        LaunchRoute.shared.url = nil
    }

    func testOlderQueueEntriesStillDecode() throws {
        let old = Data(#"{"id":"00000000-0000-0000-0000-0000000000AA","categoryId":"00000000-0000-0000-0000-0000000000BB","amountMinor":5,"at":0}"#.utf8)
        let expense = try JSONDecoder().decode(PendingExpense.self, from: old)
        XCTAssertNil(expense.comment)
        XCTAssertNil(expense.subcategoryId)
    }
}

import XCTest
@testable import Rolyn

final class WorkspaceStoreRouterTests: XCTestCase {

    private func store() throws -> RolynStore {
        RolynStore(modelContainer: try DataStack.makeContainer(inMemory: true))
    }

    func testMergedCategoriesKeepOneRowPerId() async throws {
        let personal = try store(), shared = try store()
        let id = UUID()
        try await personal.save(Rolyn.Category(id: id, name: "Groceries", icon: "cart", colorHex: 0x18A657))
        try await shared.save(Rolyn.Category(id: id, name: "Groceries copy", icon: "cart", colorHex: 0x18A657))
        let router = WorkspaceStoreRouter(personal: personal)
        await router.register(id: UUID(), store: shared)

        let rows: [Rolyn.Category] = try await router.all(workspaceId: nil)
        let matches = rows.filter { $0.id == id }

        XCTAssertEqual(matches.map(\.name), ["Groceries"])
        XCTAssertEqual(Set(rows.map(\.id)).count, rows.count)
    }

    func testMergedWorkspacesKeepOneRowPerId() async throws {
        let personal = try store(), shared = try store()
        let id = UUID()
        try await personal.save(Workspace(id: id, name: "Personal"))
        try await shared.save(Workspace(id: id, name: "Personal copy"))
        let router = WorkspaceStoreRouter(personal: personal)
        await router.register(id: UUID(), store: shared)

        let rows: [Workspace] = try await router.all()
        let matches = rows.filter { $0.id == id }

        XCTAssertEqual(matches.map(\.name), ["Personal"])
        XCTAssertEqual(Set(rows.map(\.id)).count, rows.count)
    }
}

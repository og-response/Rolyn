import XCTest
@testable import Rolyn

final class FeatureStoreBoundaryTests: XCTestCase {

    @MainActor
    func testDependenciesExposeNarrowFeaturePersistenceCapabilities() async throws {
        let deps = AppDependencies(inMemory: true)
        try await deps.bootstrap()

        let budgetStore: any BudgetStore = deps.budgets
        let merchantStore: any MerchantStore = deps.merchants
        let _: any ImportStore = deps.imports

        let budgets = try await budgetStore.budgets(workspaceId: Workspace.defaultId)
        let merchants = try await merchantStore.allMerchants()
        XCTAssertTrue(budgets.isEmpty)
        XCTAssertFalse(merchants.isEmpty, "known merchants are seeded on bootstrap")
    }
}

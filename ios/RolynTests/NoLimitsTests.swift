import XCTest
@testable import Rolyn

@MainActor
final class NoLimitsTests: XCTestCase {
    func testStatisticsStepBackPastThirtyDays() async throws {
        let deps = AppDependencies(inMemory: true)
        _ = try await deps.bootstrap()
        let viewModel = StatisticsViewModel(deps: deps, settings: .shared)
        await viewModel.start()
        await viewModel.selectPeriod(.thisMonth)
        await viewModel.previousPeriod()
        await viewModel.previousPeriod()
        XCTAssertEqual(viewModel.periodOffset, -2)
    }

    func testASixthAccountCanBeAdded() async throws {
        let deps = AppDependencies(inMemory: true)
        let store = try await deps.bootstrap()
        let workspace = try await (store as any WorkspaceStore).all()[0]
        AppSettings.shared.selectedWorkspaceId = workspace.id
        let existing = try await (store as any AccountStore).all(workspaceId: workspace.id)
        for index in existing.count..<5 {
            let account = Account(id: UUID(), name: "Wallet \(index)", iconAsset: "creditcard", currency: .pln,
                                  initialBalance: Money(amountMinor: 0, currency: .pln), sortOrder: index)
            try await (store as any AccountStore).save(account)
        }
        let viewModel = AccountsViewModel(deps: deps)
        await viewModel.load()
        viewModel.startCreate()
        XCTAssertTrue(viewModel.showForm)
    }

    func testAThirdWorkspaceCanBeAdded() async throws {
        let deps = AppDependencies(inMemory: true)
        let store = try await deps.bootstrap()
        let workspaces = store as any WorkspaceStore
        let viewModel = WorkspacesViewModel(deps: deps)
        await viewModel.load()
        while try await workspaces.all().count < 2 {
            try await workspaces.save(viewModel.makeDraft())
            await viewModel.load()
        }
        viewModel.startCreate()
        XCTAssertTrue(viewModel.showForm)
    }
}

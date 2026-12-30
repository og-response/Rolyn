import XCTest
@testable import Rolyn

@MainActor
final class FreeTierTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: "FreeTierTests")
        defaults.removePersistentDomain(forName: "FreeTierTests")
        FreeTier.isPro = { false }
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: "FreeTierTests")
        FreeTier.isPro = { RevenueCatManager.shared.hasPro }
        FreeTier.hasSubscription = { RevenueCatManager.shared.hasSubscription }
    }

    func testLifetimeUnlocksScansButNotVoice() {
        FreeTier.isPro = { true }
        FreeTier.hasSubscription = { false }
        XCTAssertTrue(FreeTier.isUnlimited(.scan))
        XCTAssertFalse(FreeTier.isUnlimited(.voice))
        FreeTier.hasSubscription = { true }
        XCTAssertTrue(FreeTier.isUnlimited(.voice))
    }

    func testScanAndVoiceAllowFiveUsesEach() {
        for _ in 0..<5 {
            XCTAssertTrue(FreeTier.canUse(.scan, defaults: defaults))
            FreeTier.consume(.scan, defaults: defaults)
        }
        XCTAssertFalse(FreeTier.canUse(.scan, defaults: defaults))
        XCTAssertTrue(FreeTier.canUse(.voice, defaults: defaults))
    }

    func testOnlyPeriodsWithinThirtyDaysAreFree() {
        let free = StatsPeriod.allCases.filter(\.isFree)
        XCTAssertEqual(free, [.today, .yesterday, .thisWeek, .last7Days, .last30Days, .thisMonth])
        XCTAssertFalse(StatsPeriod.month(year: 2026, month: 1).isFree)
        XCTAssertFalse(StatsPeriod.custom(Date()...Date()).isFree)
    }

    func testCardRulesStopAtThreeWithoutPro() {
        XCTAssertTrue(FreeTier.canAddCardRule(activeRules: 2))
        XCTAssertFalse(FreeTier.canAddCardRule(activeRules: 3))
        FreeTier.isPro = { true }
        XCTAssertTrue(FreeTier.canAddCardRule(activeRules: 30))
    }

    func testStatisticsCannotStepBackWithoutPro() async throws {
        let deps = AppDependencies(inMemory: true)
        _ = try await deps.bootstrap()
        let viewModel = StatisticsViewModel(deps: deps, settings: .shared)
        await viewModel.start()
        await viewModel.selectPeriod(.thisMonth)
        await viewModel.previousPeriod()
        XCTAssertEqual(viewModel.periodOffset, 0)
        XCTAssertTrue(viewModel.showsPaywall)
    }

    func testAccountsStopAtFiveWithoutPro() async throws {
        let deps = AppDependencies(inMemory: true)
        let store = try await deps.bootstrap()
        let workspace = try await (store as any WorkspaceStore).all()[0]
        AppSettings.shared.selectedWorkspaceId = workspace.id
        let existing = try await (store as any AccountStore).all(workspaceId: workspace.id)
        for index in existing.count..<FreeTier.accounts {
            let account = Account(id: UUID(), name: "Wallet \(index)", iconAsset: "creditcard", currency: .pln,
                                  initialBalance: Money(amountMinor: 0, currency: .pln), sortOrder: index)
            try await (store as any AccountStore).save(account)
        }
        let viewModel = AccountsViewModel(deps: deps)
        await viewModel.load()
        viewModel.startCreate()
        XCTAssertFalse(viewModel.showForm)
        XCTAssertTrue(viewModel.showsPaywall)

        FreeTier.isPro = { true }
        viewModel.showsPaywall = false
        viewModel.startCreate()
        XCTAssertTrue(viewModel.showForm)
    }

    func testWorkspacesStopAtTwoWithoutPro() async throws {
        let deps = AppDependencies(inMemory: true)
        let store = try await deps.bootstrap()
        let workspaces = store as any WorkspaceStore
        let viewModel = WorkspacesViewModel(deps: deps)
        await viewModel.load()
        while try await workspaces.all().count < FreeTier.workspaces {
            try await workspaces.save(viewModel.makeDraft())
            await viewModel.load()
        }
        viewModel.startCreate()
        XCTAssertFalse(viewModel.showForm)
        XCTAssertTrue(viewModel.showsPaywall)
    }

    func testRepeatingEntriesShareTheRecurringLimit() async throws {
        let deps = AppDependencies(inMemory: true)
        let store = try await deps.bootstrap()
        AppSettings.shared.selectedWorkspaceId = Workspace.defaultId
        let viewModel = AddTransactionViewModel(deps: deps)
        let canAddInitially = await viewModel.canAddRecurring()
        XCTAssertTrue(canAddInitially)

        try await (store as any RecurringRuleStore).save(RecurringRule(
            id: UUID(), name: "Rent", money: Money(amountMinor: 2_000_00, currency: .pln), kind: .expense,
            accountId: Account.defaultCashId, categoryId: nil, comment: "",
            schedule: .monthly(day: 5), nextFireDate: Date()
        ))
        try await (store as any SubscriptionStore).saveSubscription(Subscription(
            name: "Music", amount: Money(amountMinor: 9_99, currency: .eur), cadence: .monthly,
            nextChargeDate: Date(), colorHex: 0x1DB954, logoData: nil
        ), workspaceId: Workspace.defaultId)
        let canAddAtLimit = await viewModel.canAddRecurring()
        XCTAssertFalse(canAddAtLimit)

        FreeTier.isPro = { true }
        let canAddWithPro = await viewModel.canAddRecurring()
        XCTAssertTrue(canAddWithPro)
    }
}

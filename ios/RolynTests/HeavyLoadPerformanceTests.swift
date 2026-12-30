import XCTest
@testable import Rolyn

/// The existing perf test runs one account and a year of data. This one is the
/// shape a real ledger reaches after a few years across several accounts, which
/// is where the per-query cost stops being a rounding error.
@MainActor
final class HeavyLoadPerformanceTests: XCTestCase {

    private func elapsed(_ label: String, _ body: () async throws -> Void) async rethrows -> Double {
        let start = ContinuousClock.now
        try await body()
        let duration = ContinuousClock.now - start
        let ms = Double(duration.components.seconds) * 1_000
            + Double(duration.components.attoseconds) / 1e15
        print(String(format: "HEAVY %@: %.1f ms", label, ms))
        return ms
    }

    func testHomeAndStatisticsUnderAThreeYearLedger() async throws {
        let deps = AppDependencies(inMemory: true)
        let store = try await deps.bootstrap()
        let accountStore: any AccountStore = store
        let workspaceStore: any WorkspaceStore = store

        let workspace = try await workspaceStore.all()[0]
        var accounts = try await accountStore.all(workspaceId: workspace.id)
        for index in 1...5 {
            let extra = Account(
                id: UUID(),
                workspaceId: workspace.id,
                name: "Account \(index)",
                iconAsset: "creditcard.fill",
                currency: accounts[0].currency,
                initialBalance: Money(amountMinor: 100_00, currency: accounts[0].currency),
                sortOrder: index
            )
            try await accountStore.save(extra)
        }
        accounts = try await accountStore.all(workspaceId: workspace.id)
        print("HEAVY accounts: \(accounts.count)")

        let categories = try await (store as any CategoryStore).all(workspaceId: workspace.id)
        let leafCategories = categories.filter { $0.parentId != nil }
        let now = Date()
        let calendar = Calendar.current

        var seeded = 0
        let seedMs = try await elapsed("seeding") {
            for dayOffset in 0..<(365 * 3) {
                guard let day = calendar.date(byAdding: .day, value: -dayOffset, to: now) else { continue }
                for slot in 0..<3 {
                    let account = accounts[(dayOffset + slot) % accounts.count]
                    let category = leafCategories.isEmpty
                        ? nil
                        : leafCategories[(dayOffset + slot) % leafCategories.count]
                    let tx = Transaction(
                        id: UUID(),
                        money: Money(
                            amountMinor: 500 + dayOffset % 900 + slot * 130,
                            currency: account.currency
                        ),
                        kind: slot == 2 && dayOffset % 15 == 0 ? .income : .expense,
                        date: day.addingTimeInterval(Double(slot) * 3_600),
                        accountId: account.id,
                        categoryId: category?.id,
                        comment: "",
                        needsReview: false,
                        recurringRuleId: nil
                    )
                    try await store.save(tx)
                    seeded += 1
                }
            }
        }
        print("HEAVY seeded \(seeded) transactions in \(Int(seedMs)) ms")

        let txStore: any TransactionStore = store
        let ids = accounts.map(\.id)
        let chartRange = (calendar.date(byAdding: .day, value: -30, to: now) ?? now)...now
        let yearRange = (calendar.date(byAdding: .day, value: -365, to: now) ?? now)...now

        _ = try await elapsed("balancesByAccount (whole database)") {
            _ = try await txStore.balancesByAccount()
        }
        _ = try await elapsed("balancesByAccount (this workspace)") {
            _ = try await txStore.balancesByAccount(accountIds: ids)
        }
        _ = try await elapsed("summaries 30d (6 accounts)") {
            _ = try await txStore.summaries(in: chartRange, accountIds: ids)
        }
        _ = try await elapsed("summaries 365d (6 accounts)") {
            _ = try await txStore.summaries(in: yearRange, accountIds: ids)
        }
        _ = try await elapsed("transactions inRange 365d") {
            _ = try await txStore.inRange(yearRange, accountIds: ids)
        }
        _ = try await elapsed("recent 4") { _ = try await txStore.recent(limit: 4, accountIds: ids) }
        _ = try await elapsed("reviewSummary") { _ = try await txStore.reviewSummary(accountIds: ids) }

        let settings = AppSettings.shared
        settings.homeShowsAllAccounts = true
        settings.selectedWorkspaceId = workspace.id
        let home = HomeViewModel(deps: deps, settings: settings)

        let cold = await elapsed("HomeViewModel.refresh() cold") { await home.refresh() }
        let warm = await elapsed("HomeViewModel.refresh() warm") { await home.refresh() }
        print("HEAVY cards: \(home.balance.cards.count)")

        let statistics = StatisticsViewModel(deps: deps, settings: settings)
        _ = await elapsed("StatisticsViewModel.reload()") { await statistics.reload() }

        // Not an assertion on the machine's speed — a ceiling far above the
        // numbers we measure, so the test only fires when something turns
        // linear work into quadratic.
        XCTAssertLessThan(cold, 2_000, "cold refresh() over \(seeded) transactions: \(cold) ms")
        XCTAssertLessThan(warm, 2_000, "warm refresh(): \(warm) ms")
        XCTAssertFalse(home.balance.cards.isEmpty)
    }
}

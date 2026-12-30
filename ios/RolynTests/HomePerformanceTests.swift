import XCTest
@testable import Rolyn

@MainActor
final class HomePerformanceTests: XCTestCase {

    private func elapsed(_ label: String, _ body: () async throws -> Void) async rethrows -> Double {
        let start = ContinuousClock.now
        try await body()
        let duration = ContinuousClock.now - start
        let ms = Double(duration.components.seconds) * 1_000
            + Double(duration.components.attoseconds) / 1e15
        print(String(format: "PERF %@: %.1f ms", label, ms))
        return ms
    }

    func testHomeRefreshPhaseBreakdown() async throws {
        let deps = AppDependencies(inMemory: true)
        let store = try await deps.bootstrap()
        let accountStore: any AccountStore = store
        let account = try await accountStore.all()[0]

        let now = Date()
        let calendar = Calendar.current
        var seeded = 0
        for dayOffset in 0..<365 {
            guard let day = calendar.date(byAdding: .day, value: -dayOffset, to: now) else { continue }
            for slot in 0..<2 {
                let tx = Transaction(
                    id: UUID(),
                    money: Money(amountMinor: 1_000 + dayOffset * 7 + slot * 300, currency: account.currency),
                    kind: slot == 0 ? .expense : (dayOffset % 30 == 0 ? .income : .expense),
                    date: day.addingTimeInterval(Double(slot) * 3600),
                    accountId: account.id,
                    categoryId: nil,
                    comment: "",
                    needsReview: false,
                    recurringRuleId: nil
                )
                try await store.save(tx)
                seeded += 1
            }
        }
        print("PERF seeded \(seeded) transactions")

        let txStore: any TransactionStore = store
        let categoryStore: any CategoryStore = store
        let rulesStore: any RecurringRuleStore = store
        let monthRange = StatsPeriod.thisMonth.range(now: now, settings: .default)
        let chartRange = (calendar.date(byAdding: .day, value: -30, to: now) ?? now)...now
        let historyEnd = monthRange.lowerBound.addingTimeInterval(-1)
        let historyStart = calendar.date(byAdding: .day, value: -364, to: historyEnd) ?? now
        let yearRange = historyStart...historyEnd

        _ = try await elapsed("accounts.all") { _ = try await accountStore.all() }
        _ = try await elapsed("categories.all") { _ = try await categoryStore.all() }
        _ = try await elapsed("balancesByAccount") { _ = try await txStore.balancesByAccount() }
        _ = try await elapsed("summaries 30d") { _ = try await txStore.summaries(in: chartRange, accountId: account.id) }
        _ = try await elapsed("reviewSummary") { _ = try await txStore.reviewSummary(accountId: account.id) }
        _ = try await elapsed("recent 4") { _ = try await txStore.recent(limit: 4, accountId: account.id) }
        _ = try await elapsed("recurring.all") { _ = try await rulesStore.all() }
        _ = try await elapsed("summaries month") { _ = try await txStore.summaries(in: monthRange, accountId: account.id) }
        _ = try await elapsed("summaries 365d") { _ = try await txStore.summaries(in: yearRange, accountId: account.id) }
        _ = try await elapsed("transactions inRange month") { _ = try await txStore.inRange(monthRange, accountId: account.id) }

        let settings = AppSettings.shared
        settings.selectedAccountId = account.id
        let viewModel = HomeViewModel(deps: deps, settings: settings)

        let total = await elapsed("refresh() TOTAL") { await viewModel.refresh() }
        print(String(format: "PERF income='%@' spent='%@'", viewModel.balance.incomeText, viewModel.balance.spentText))
        XCTAssertTrue(viewModel.isLoaded)
        XCTAssertFalse(viewModel.balance.incomeText.isEmpty, "Income is empty")
        XCTAssertFalse(viewModel.balance.spentText.isEmpty, "Spent is empty")
        XCTAssertFalse(viewModel.balance.balanceWhole.isEmpty, "Balance is empty")
        XCTAssertLessThan(total, 250, "Home must not wait on ML training")

        let predictionMs = try await elapsed("prediction catch-up") {
            let deadline = ContinuousClock.now.advanced(by: .seconds(20))
            while viewModel.forecast.isLoading, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
        }
        print(String(
            format: "PERF forecast points=%d method=%@",
            viewModel.forecast.predictionForecastPoints.count,
            viewModel.forecast.projectedSpendDetailText
        ))
        XCTAssertLessThan(predictionMs, 20_000, "prediction did not finish")
    }

    func testIncomeAndSpentCoverChartWindowNotCalendarMonth() async throws {
        let deps = AppDependencies(inMemory: true)
        let store = try await deps.bootstrap()
        let accountStore: any AccountStore = store
        let account = try await accountStore.all()[0]

        let now = Date()
        let calendar = Calendar.current
        let monthStart = StatsPeriod.thisMonth.range(now: now, settings: .default).lowerBound
        let beforeMonth = calendar.date(byAdding: .day, value: -3, to: monthStart) ?? now
        try XCTSkipUnless(
            beforeMonth > calendar.date(byAdding: .day, value: -29, to: now) ?? now,
            "at month end the chart window and the month coincide — nothing to check"
        )

        for (minor, kind) in [(12_300, TransactionKind.expense), (45_600, .income)] {
            try await store.save(Transaction(
                id: UUID(),
                money: Money(amountMinor: minor, currency: account.currency),
                kind: kind,
                date: beforeMonth,
                accountId: account.id,
                categoryId: nil,
                comment: "",
                needsReview: false,
                recurringRuleId: nil
            ))
        }

        let settings = AppSettings.shared
        settings.selectedAccountId = account.id
        let viewModel = HomeViewModel(deps: deps, settings: settings)
        await viewModel.refresh()

        XCTAssertTrue(
            viewModel.balance.spentText.contains("123"),
            "a three-day-old expense did not reach Spent: \(viewModel.balance.spentText)"
        )
        XCTAssertTrue(
            viewModel.balance.incomeText.contains("456"),
            "a three-day-old income did not reach Income: \(viewModel.balance.incomeText)"
        )
    }
}

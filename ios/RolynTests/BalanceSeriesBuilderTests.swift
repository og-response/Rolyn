import XCTest
@testable import Rolyn

final class BalanceSeriesBuilderTests: XCTestCase {

    private let calendar = Calendar(identifier: .gregorian)
    private let accountId = UUID()

    private func summary(daysAgo: Int, from end: Date, income: Int = 0, expense: Int = 0) -> DailySummary {
        let day = calendar.startOfDay(for: calendar.date(byAdding: .day, value: -daysAgo, to: end)!)
        return DailySummary(day: day, accountId: accountId, currency: .pln,
                            incomeMinor: income, expenseMinor: expense)
    }

    func testFlatWhenNoFlows() {
        let end = Date(timeIntervalSince1970: 1_753_000_000)
        let series = BalanceSeriesBuilder.series(
            currentBalanceMinor: 5_000, summaries: [], days: 7, endingAt: end, calendar: calendar
        )
        XCTAssertEqual(series.count, 7)
        XCTAssertTrue(series.allSatisfy { $0.valueMinor == 5_000 })
        XCTAssertLessThan(series.first!.day, series.last!.day, "dates ascending")
    }

    func testWalksBackwardsThroughFlows() {
        let end = Date(timeIntervalSince1970: 1_753_000_000)
        let series = BalanceSeriesBuilder.series(
            currentBalanceMinor: 10_000,
            summaries: [
                summary(daysAgo: 1, from: end, expense: 1_000),
                summary(daysAgo: 2, from: end, income: 300),
            ],
            days: 4, endingAt: end, calendar: calendar
        )
        XCTAssertEqual(series.map(\.valueMinor), [10_700, 11_000, 10_000, 10_000])
    }

    func testTodayFlowAffectsOnlyEarlierDays() {
        let end = Date(timeIntervalSince1970: 1_753_000_000)
        let series = BalanceSeriesBuilder.series(
            currentBalanceMinor: 2_000,
            summaries: [summary(daysAgo: 0, from: end, expense: 500)],
            days: 2, endingAt: end, calendar: calendar
        )
        XCTAssertEqual(series.map(\.valueMinor), [2_500, 2_000])
    }

    func testZeroDays() {
        XCTAssertTrue(BalanceSeriesBuilder.series(
            currentBalanceMinor: 0, summaries: [], days: 0, endingAt: .now, calendar: calendar
        ).isEmpty)
    }
}

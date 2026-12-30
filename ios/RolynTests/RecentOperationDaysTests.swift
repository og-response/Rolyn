import XCTest
@testable import Rolyn

final class RecentOperationDaysTests: XCTestCase {
    private let account = UUID()
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        return calendar
    }

    func testOperationsAreGroupedByTheirDay() {
        let days = RecentOperationDays.group(
            [operation(16, 20), operation(16, 9), operation(15, 12)],
            calendar: calendar
        )

        XCTAssertEqual(days.map(\.count), [2, 1])
    }

    func testItStopsOnceThereIsEnoughToRead() {
        let days = RecentOperationDays.group(
            [operation(16, 20), operation(16, 19), operation(16, 18), operation(15, 12), operation(15, 11), operation(14, 9)],
            calendar: calendar
        )

        XCTAssertEqual(days.map(\.count), [3, 2])
    }

    func testADayCutByTheFetchLimitIsNotShownHalfFull() {
        let days = RecentOperationDays.group(
            [operation(16, 20), operation(15, 12), operation(15, 11), operation(15, 10)],
            limit: 4,
            calendar: calendar
        )

        XCTAssertEqual(days.map(\.count), [1])
    }

    func testABusySingleDayStaysVisible() {
        let days = RecentOperationDays.group(
            [operation(16, 20), operation(16, 12), operation(16, 11), operation(16, 10)],
            limit: 4,
            calendar: calendar
        )

        XCTAssertEqual(days.map(\.count), [4])
        XCTAssertTrue(RecentOperationDays.group([], calendar: calendar).isEmpty)
    }

    func testTheDayTotalIsIncomeMinusSpending() {
        let summaries = [
            DailySummary(day: day(16), accountId: account, currency: .pln, incomeMinor: 0, expenseMinor: 84_00),
            DailySummary(day: day(16), accountId: UUID(), currency: .pln, incomeMinor: 10_00, expenseMinor: 0),
            DailySummary(day: day(16), accountId: account, currency: .eur, incomeMinor: 0, expenseMinor: 5_00),
            DailySummary(day: day(15), accountId: account, currency: .pln, incomeMinor: 0, expenseMinor: 0, transferMinor: 50_00),
        ]

        func net(_ number: Int) -> Int? {
            RecentOperationDays.netMinor(on: day(number), summaries: summaries, currency: .pln, calendar: calendar)
        }
        XCTAssertEqual(net(16), -74_00)
        XCTAssertNil(net(15), "a transfer alone is neither income nor spending")
        XCTAssertNil(net(14))
    }

    private func day(_ number: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: number))!
    }

    private func operation(_ dayNumber: Int, _ hour: Int) -> Transaction {
        Transaction(
            id: UUID(),
            money: Money(amountMinor: 10_00, currency: .pln),
            kind: .expense,
            date: day(dayNumber).addingTimeInterval(TimeInterval(hour) * 3600),
            accountId: account,
            categoryId: nil,
            comment: "",
            needsReview: false,
            recurringRuleId: nil
        )
    }
}

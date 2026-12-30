import XCTest
@testable import Rolyn

final class ForecastInsightsTests: XCTestCase {

    private let pln = Currency.pln
    private let account = UUID()

    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Warsaw") ?? .gmt
        return calendar
    }()

    private func date(_ day: Int, month: Int = 8, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    private var august: ClosedRange<Date> {
        calendar.startOfDay(for: date(1))...calendar.date(
            byAdding: DateComponents(day: 1, second: -1), to: calendar.startOfDay(for: date(31))
        )!
    }

    private func summary(_ day: Int, month: Int = 8, expense: Int) -> DailySummary {
        DailySummary(
            day: calendar.startOfDay(for: date(day, month: month)),
            accountId: account,
            currency: pln,
            incomeMinor: 0,
            expenseMinor: expense
        )
    }

    func testPaceComparesEqualWindows() {
        let summaries = [
            summary(1, expense: 25000), summary(3, expense: 25000),
            summary(28, month: 7, expense: 50000), summary(30, month: 7, expense: 50000),
        ]
        let pace = ForecastInsights.paceChange(
            summaries: summaries, currency: pln, range: august, now: date(5), calendar: calendar
        )

        XCTAssertEqual(pace?.change ?? 0, -0.5, accuracy: 0.001)
        XCTAssertTrue(pace?.isSlower == true)
        XCTAssertTrue(pace?.isMeaningful == true)
    }

    func testSmallDifferenceIsNoise() {
        let summaries = [summary(1, expense: 10200), summary(31, month: 7, expense: 10000)]
        let pace = ForecastInsights.paceChange(
            summaries: summaries, currency: pln, range: august, now: date(1), calendar: calendar
        )

        XCTAssertEqual(pace?.isMeaningful, false)
    }

    func testNoHistoryGivesNoComparison() {
        let pace = ForecastInsights.paceChange(
            summaries: [summary(1, expense: 25000)],
            currency: pln, range: august, now: date(5), calendar: calendar
        )
        XCTAssertNil(pace, "nothing to compare against — the row must stay hidden")
    }

    func testOtherCurrencyIsIgnored() {
        var euro = summary(30, month: 7, expense: 50000)
        euro = DailySummary(
            day: euro.day, accountId: account, currency: .eur,
            incomeMinor: 0, expenseMinor: euro.expenseMinor
        )
        let pace = ForecastInsights.paceChange(
            summaries: [summary(1, expense: 25000), euro],
            currency: pln, range: august, now: date(1), calendar: calendar
        )
        XCTAssertNil(pace)
    }

    private func rule(day: Int, amount: Int, currency: Currency = .pln) -> RecurringRule {
        RecurringRule(
            id: UUID(),
            name: "Salary",
            money: Money(amountMinor: amount, currency: currency),
            kind: .income,
            accountId: account,
            categoryId: nil,
            comment: "",
            schedule: .monthly(day: day),
            nextFireDate: calendar.startOfDay(for: date(day))
        )
    }

    func testScheduledIncomeWins() {
        let event = ForecastInsights.nextIncome(
            expected: [IncomeExpectation(dayOfMonth: 25, amountMinor: 300_000, occurrences: 4)],
            rules: [rule(day: 19, amount: 450_000)],
            accountId: account, currency: pln, in: august, from: date(9), calendar: calendar
        )

        XCTAssertEqual(event?.amountMinor, 450_000)
        XCTAssertEqual(event?.isScheduled, true)
        XCTAssertEqual(event?.day, calendar.startOfDay(for: date(19)))
    }

    func testDetectedIncomeIsUsedWhenNoRule() {
        let event = ForecastInsights.nextIncome(
            expected: [IncomeExpectation(dayOfMonth: 19, amountMinor: 450_000, occurrences: 3)],
            rules: [], accountId: account, currency: pln, in: august, from: date(9), calendar: calendar
        )

        XCTAssertEqual(event?.day, calendar.startOfDay(for: date(19)))
        XCTAssertEqual(event?.isScheduled, false)
    }

    func testPastIncomeInThisMonthIsSkipped() {
        let event = ForecastInsights.nextIncome(
            expected: [IncomeExpectation(dayOfMonth: 5, amountMinor: 450_000, occurrences: 3)],
            rules: [], accountId: account, currency: pln, in: august, from: date(9), calendar: calendar
        )
        XCTAssertNil(event, "the 5th already passed and the next one is outside the period")
    }

    func testIncomeOfAnotherAccountIsIgnored() {
        let event = ForecastInsights.nextIncome(
            expected: [], rules: [rule(day: 19, amount: 450_000)],
            accountId: UUID(), currency: pln, in: august, from: date(9), calendar: calendar
        )
        XCTAssertNil(event)
    }

    func testSafeDailyUsesFreeMoneyOnly() {
        let daily = ForecastInsights.safeDailyMinor(
            currentBalanceMinor: 325_000,
            remainingIncomeMinor: 450_000,
            scheduledSpendMinor: 200_000,
            daysLeft: 21
        )
        XCTAssertEqual(daily, (325_000 + 450_000 - 200_000) / 21)
    }

    func testSafeDailyNeverGoesNegative() {
        let daily = ForecastInsights.safeDailyMinor(
            currentBalanceMinor: 10_000,
            remainingIncomeMinor: 0,
            scheduledSpendMinor: 90_000,
            daysLeft: 10
        )
        XCTAssertEqual(daily, 0)
    }

    func testSafeDailyHandlesLastDay() {
        let daily = ForecastInsights.safeDailyMinor(
            currentBalanceMinor: 50_000, remainingIncomeMinor: 0, scheduledSpendMinor: 0, daysLeft: 0
        )
        XCTAssertEqual(daily, 50_000, "dividing by zero days must not crash the screen")
    }
}

import XCTest
@testable import Rolyn

/// Every tile on the insights screen is one of these numbers, so each one is
/// pinned here — including what it says when the period is empty.
final class SpendingInsightsTests: XCTestCase {

    private let currency = Currency.pln
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Warsaw") ?? .gmt
        return calendar
    }

    /// Monday 2026-08-10 … Sunday 2026-08-16, so the weekend is the last two days.
    private var range: ClosedRange<Date> {
        let start = calendar.date(from: DateComponents(year: 2026, month: 8, day: 10))!
        let end = calendar.date(from: DateComponents(year: 2026, month: 8, day: 16))!
        return start...end
    }

    private func day(_ dayOfMonth: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 8, day: dayOfMonth))!
    }

    /// A clock standing past the end of `range`: the period is closed, so every
    /// one of its days belongs in the daily-average divisor.
    private var afterTheRange: Date { day(20) }

    private func summary(_ dayOfMonth: Int, expense: Int) -> DailySummary {
        DailySummary(
            day: day(dayOfMonth),
            accountId: UUID(),
            currency: currency,
            incomeMinor: 0,
            expenseMinor: expense
        )
    }

    private func expense(_ minor: Int, on dayOfMonth: Int, category: UUID? = nil) -> Transaction {
        Transaction(
            id: UUID(),
            money: Money(amountMinor: minor, currency: currency),
            kind: .expense,
            date: day(dayOfMonth),
            accountId: UUID(),
            categoryId: category,
            comment: "",
            needsReview: false,
            recurringRuleId: nil
        )
    }

    /// Days without spending still count — that is what makes the number an
    /// average and not a per-transaction figure.
    func testDailyAverageSpreadsOverEveryDayOfThePeriod() {
        let insights = SpendingInsights.build(
            transactions: [],
            summaries: [summary(10, expense: 700_00)],
            range: range,
            now: afterTheRange,
            currency: currency,
            calendar: calendar
        )

        XCTAssertEqual(insights.dailyAverageMinor, 100_00, "700 zł over 7 days — a hundred a day")
    }

    /// Days that have not arrived yet are empty because they do not exist, not
    /// because nothing was spent. Dividing a month's spend by 31 on the 15th
    /// shows half the real average.
    func testDailyAverageOfAnUnfinishedPeriodDividesByElapsedDaysOnly() {
        let start = calendar.date(from: DateComponents(year: 2026, month: 8, day: 1))!
        let end = calendar.date(from: DateComponents(year: 2026, month: 8, day: 31))!
        let midMonth = calendar.date(from: DateComponents(year: 2026, month: 8, day: 15, hour: 13))!

        let insights = SpendingInsights.build(
            transactions: [],
            summaries: [summary(10, expense: 1_500_00)],
            range: start...end,
            now: midMonth,
            currency: currency,
            calendar: calendar
        )

        XCTAssertEqual(
            insights.dailyAverageMinor, 100_00,
            "1500 zł over 15 elapsed days — a hundred a day, not 48 zł divided by 31"
        )
    }

    /// The current day counts in full: nobody asked to split it by the hour, and
    /// at the period boundary the divisor must match the full count.
    func testDailyAverageCountsTheCurrentDayInFull() {
        let lastDayMorning = calendar.date(from: DateComponents(year: 2026, month: 8, day: 16, hour: 9))!

        let insights = SpendingInsights.build(
            transactions: [],
            summaries: [summary(10, expense: 700_00)],
            range: range,
            now: lastDayMorning,
            currency: currency,
            calendar: calendar
        )

        XCTAssertEqual(insights.dailyAverageMinor, 100_00, "the last day of the period is a full day")
    }

    /// A closed period is computed exactly as before — clamping to "now" must
    /// not touch the past.
    func testDailyAverageOfAFinishedPeriodIsUnchanged() {
        let insights = SpendingInsights.build(
            transactions: [],
            summaries: [summary(10, expense: 700_00)],
            range: range,
            now: calendar.date(from: DateComponents(year: 2026, month: 12, day: 31))!,
            currency: currency,
            calendar: calendar
        )

        XCTAssertEqual(insights.dailyAverageMinor, 100_00, "the week is long over — divide by all 7 days")
    }

    /// A period entirely in the future (transactions can be dated ahead): the
    /// divisor must stay positive, otherwise the average divides by zero.
    func testDailyAverageOfAPeriodThatHasNotStartedStaysFinite() {
        let insights = SpendingInsights.build(
            transactions: [],
            summaries: [summary(22, expense: 300_00)],
            range: day(20)...day(26),
            now: day(1),
            currency: currency,
            calendar: calendar
        )

        XCTAssertEqual(insights.dailyAverageMinor, 300_00, "the period has not started — count it as one day")
    }

    func testLargestExpenseIsTheBiggestSingleOne() {
        let insights = SpendingInsights.build(
            transactions: [expense(40_00, on: 11), expense(310_00, on: 12), expense(90_00, on: 13)],
            summaries: [],
            range: range,
            now: afterTheRange,
            currency: currency,
            calendar: calendar
        )

        XCTAssertEqual(insights.largest?.amountMinor, 310_00)
        XCTAssertEqual(insights.largest?.day, day(12))
    }

    func testCostliestDaySumsTheDayNotOneTransaction() {
        let insights = SpendingInsights.build(
            transactions: [],
            summaries: [
                summary(11, expense: 200_00),
                summary(12, expense: 120_00),
                summary(12, expense: 120_00),
            ],
            range: range,
            now: afterTheRange,
            currency: currency,
            calendar: calendar
        )

        XCTAssertEqual(insights.costliestDay?.day, day(12), "two transactions on the same day add up")
        XCTAssertEqual(insights.costliestDay?.amountMinor, 240_00)
    }

    func testWeekendShareCountsSaturdayAndSunday() {
        let insights = SpendingInsights.build(
            transactions: [],
            summaries: [
                summary(11, expense: 100_00),
                summary(15, expense: 200_00),
                summary(16, expense: 100_00),
            ],
            range: range,
            now: afterTheRange,
            currency: currency,
            calendar: calendar
        )

        XCTAssertEqual(insights.weekendShare, 0.75, accuracy: 0.001)
    }

    func testBusiestCategoryIsTheOneUsedMostOften() {
        let coffee = UUID()
        let rent = UUID()
        let insights = SpendingInsights.build(
            transactions: [
                expense(15_00, on: 11, category: coffee),
                expense(15_00, on: 12, category: coffee),
                expense(2_000_00, on: 13, category: rent),
            ],
            summaries: [],
            range: range,
            now: afterTheRange,
            currency: currency,
            calendar: calendar
        )

        XCTAssertEqual(insights.busiestCategory?.categoryId, coffee, "more often, not more expensive")
        XCTAssertEqual(insights.busiestCategory?.count, 2)
    }

    /// Foreign-currency rows belong to another total and must not leak in.
    func testOtherCurrenciesAreIgnored() {
        let euro = Currency(code: "EUR", minorUnitExponent: 2)
        let foreign = Transaction(
            id: UUID(),
            money: Money(amountMinor: 900_00, currency: euro),
            kind: .expense,
            date: day(12),
            accountId: UUID(),
            categoryId: nil,
            comment: "",
            needsReview: false,
            recurringRuleId: nil
        )

        let insights = SpendingInsights.build(
            transactions: [foreign, expense(50_00, on: 11)],
            summaries: [],
            range: range,
            now: afterTheRange,
            currency: currency,
            calendar: calendar
        )

        XCTAssertEqual(insights.transactionCount, 1)
        XCTAssertEqual(insights.largest?.amountMinor, 50_00)
    }

    /// An empty period has to produce a screen, not a crash: zeroes and nils.
    func testEmptyPeriodIsAllZeroes() {
        let insights = SpendingInsights.build(
            transactions: [],
            summaries: [],
            range: range,
            now: afterTheRange,
            currency: currency,
            calendar: calendar
        )

        XCTAssertEqual(insights.dailyAverageMinor, 0)
        XCTAssertEqual(insights.transactionCount, 0)
        XCTAssertEqual(insights.weekendShare, 0)
        XCTAssertNil(insights.largest)
        XCTAssertNil(insights.costliestDay)
        XCTAssertNil(insights.busiestCategory)
    }

    func testNoSpendingStreakIsTheLongestGapBetweenSpendingDays() {
        // Spent on the 10th and the 16th only, so the 11th–15th is a five-day
        // stretch with nothing spent.
        let summaries = [summary(10, expense: 500), summary(16, expense: 300)]
        let insights = SpendingInsights.build(
            transactions: [],
            summaries: summaries,
            range: range,
            now: afterTheRange,
            currency: currency,
            calendar: calendar
        )

        XCTAssertEqual(insights.noSpendingStreak?.dayCount, 5)
        XCTAssertEqual(insights.noSpendingStreak?.start, day(11))
        XCTAssertEqual(insights.noSpendingStreak?.end, day(15))
    }

    func testNoSpendingStreakStopsAtToday() {
        // Nothing spent, and the clock sits on the 13th: only the 10th–13th have
        // actually happened, so the streak is four days and not the whole seven.
        let insights = SpendingInsights.build(
            transactions: [],
            summaries: [],
            range: range,
            now: day(13),
            currency: currency,
            calendar: calendar
        )

        XCTAssertEqual(insights.noSpendingStreak?.dayCount, 4)
        XCTAssertEqual(insights.noSpendingStreak?.start, day(10))
        XCTAssertEqual(insights.noSpendingStreak?.end, day(13))
    }
}

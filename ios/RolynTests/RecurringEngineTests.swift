import XCTest
@testable import Rolyn

final class RecurringEngineTests: XCTestCase {

    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        return c
    }()

    private let accountId = UUID()

    private func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
        var comps = DateComponents()
        comps.year = y; comps.month = m; comps.day = d; comps.hour = 12
        comps.timeZone = TimeZone(identifier: "Europe/Warsaw")
        return calendar.date(from: comps)!
    }

    private func rule(day: Int, nextFire: Date) -> RecurringRule {
        RecurringRule(
            id: UUID(), name: "Rent",
            money: Money(amountMinor: 345_600, currency: .pln),
            kind: .expense, accountId: accountId, categoryId: nil, comment: "",
            schedule: .monthly(day: day), nextFireDate: nextFire
        )
    }

    // MARK: - clampedDate

    func testClampToShortMonth() {
        let d = RecurringEngine.clampedDate(year: 2025, month: 2, day: 31, calendar: calendar)
        XCTAssertEqual(calendar.component(.day, from: d), 28)
    }

    func testClampLeapFebruary() {
        let d = RecurringEngine.clampedDate(year: 2024, month: 2, day: 31, calendar: calendar)
        XCTAssertEqual(calendar.component(.day, from: d), 29)
    }

    func testClampNormalDay() {
        let d = RecurringEngine.clampedDate(year: 2025, month: 7, day: 10, calendar: calendar)
        XCTAssertEqual(calendar.component(.day, from: d), 10)
        XCTAssertEqual(calendar.component(.month, from: d), 7)
    }

    // MARK: - yearly

    func testNextYearlyAdvancesOneYear() {
        let next = RecurringEngine.nextYearly(after: date(2026, 3, 15), month: 3, day: 15, calendar: calendar)
        XCTAssertEqual(calendar.dateComponents([.year, .month, .day], from: next),
                       DateComponents(year: 2027, month: 3, day: 15))
    }

    func testNextYearlyStaysInYearWhenMonthAhead() {
        let next = RecurringEngine.nextYearly(after: date(2026, 3, 15), month: 11, day: 2, calendar: calendar)
        XCTAssertEqual(calendar.dateComponents([.year, .month, .day], from: next),
                       DateComponents(year: 2026, month: 11, day: 2))
    }

    func testFirstOccurrenceTakesCurrentMonthWhenStillAhead() {
        let occ = RecurringEngine.firstOccurrence(
            onOrAfter: date(2026, 3, 10), schedule: .monthly(day: 25), calendar: calendar
        )
        XCTAssertEqual(calendar.dateComponents([.year, .month, .day], from: occ),
                       DateComponents(year: 2026, month: 3, day: 25))
    }

    func testGenerateYearlyMaterializesOnePerYear() {
        let rule = RecurringRule(
            id: UUID(), name: "Insurance",
            money: Money(amountMinor: 120_000, currency: .pln),
            kind: .expense, accountId: accountId, categoryId: nil, comment: "",
            schedule: .yearly(month: 5, day: 20), nextFireDate: date(2024, 5, 20)
        )
        let (generated, updated) = RecurringEngine.generate(
            rule: rule, asOf: date(2026, 6, 1), calendar: calendar
        )
        XCTAssertEqual(generated.count, 3, "2024, 2025 and 2026 have all fired")
        XCTAssertEqual(calendar.dateComponents([.year, .month, .day], from: updated.nextFireDate),
                       DateComponents(year: 2027, month: 5, day: 20))
    }

    // MARK: - nextMonthly

    func testNextMonthlyAdvancesOneMonth() {
        let next = RecurringEngine.nextMonthly(after: date(2025, 7, 10), day: 10, calendar: calendar)
        XCTAssertEqual(calendar.dateComponents([.year, .month, .day], from: next),
                       DateComponents(year: 2025, month: 8, day: 10))
    }

    func testNextMonthlyClampsAcrossShortMonth() {
        let next = RecurringEngine.nextMonthly(after: date(2025, 1, 31), day: 31, calendar: calendar)
        XCTAssertEqual(calendar.component(.month, from: next), 2)
        XCTAssertEqual(calendar.component(.day, from: next), 28)
    }

    func testNextMonthlyYearRollover() {
        let next = RecurringEngine.nextMonthly(after: date(2025, 12, 15), day: 15, calendar: calendar)
        XCTAssertEqual(calendar.dateComponents([.year, .month, .day], from: next),
                       DateComponents(year: 2026, month: 1, day: 15))
    }

    // MARK: - generate

    func testNoGenerationWhenNextFireInFuture() {
        let r = rule(day: 10, nextFire: date(2025, 8, 10))
        let result = RecurringEngine.generate(rule: r, asOf: date(2025, 7, 20), calendar: calendar)
        XCTAssertTrue(result.generated.isEmpty)
        XCTAssertEqual(result.updatedRule.nextFireDate, r.nextFireDate)
    }

    func testSingleGeneration() {
        let r = rule(day: 10, nextFire: date(2025, 7, 10))
        let result = RecurringEngine.generate(rule: r, asOf: date(2025, 7, 20), calendar: calendar)
        XCTAssertEqual(result.generated.count, 1)
        XCTAssertEqual(result.generated[0].transaction.money.amountMinor, 345_600)
        XCTAssertEqual(calendar.component(.month, from: result.updatedRule.nextFireDate), 8)
    }

    func testCatchesUpMissedOccurrences() {
        let r = rule(day: 10, nextFire: date(2025, 5, 10))
        let result = RecurringEngine.generate(rule: r, asOf: date(2025, 8, 15), calendar: calendar)
        XCTAssertEqual(result.generated.count, 4)
        let months = result.generated.map { calendar.component(.month, from: $0.transaction.date) }
        XCTAssertEqual(months, [5, 6, 7, 8])
        XCTAssertEqual(calendar.component(.month, from: result.updatedRule.nextFireDate), 9)
    }

    func testIdempotentAcrossRuns() {
        let r = rule(day: 10, nextFire: date(2025, 6, 10))
        let first = RecurringEngine.generate(rule: r, asOf: date(2025, 7, 20), calendar: calendar)
        XCTAssertEqual(first.generated.count, 2)

        let second = RecurringEngine.generate(rule: first.updatedRule, asOf: date(2025, 7, 20), calendar: calendar)
        XCTAssertTrue(second.generated.isEmpty, "second run at the same moment is empty")
    }

    func testGeneratedTransactionLinksRule() {
        let r = rule(day: 10, nextFire: date(2025, 7, 10))
        let result = RecurringEngine.generate(rule: r, asOf: date(2025, 7, 10), calendar: calendar)
        XCTAssertEqual(result.generated[0].transaction.recurringRuleId, r.id)
    }

    func testCommentFallsBackToRuleName() {
        let r = rule(day: 10, nextFire: date(2025, 7, 10))
        let result = RecurringEngine.generate(rule: r, asOf: date(2025, 7, 10), calendar: calendar)
        XCTAssertEqual(result.generated[0].transaction.comment, "Rent")
    }

    func testEndOfMonthRuleStaysAtEnd() {
        let r = rule(day: 31, nextFire: date(2025, 7, 31))
        let result = RecurringEngine.generate(rule: r, asOf: date(2025, 10, 31), calendar: calendar)
        let days = result.generated.map { calendar.component(.day, from: $0.transaction.date) }
        XCTAssertEqual(days, [31, 31, 30, 31])
    }

    func testNextMonthlyYearBoundaryFrom31Dec() {
        let next = RecurringEngine.nextMonthly(after: date(2025, 12, 31), day: 31, calendar: calendar)
        XCTAssertEqual(calendar.dateComponents([.year, .month, .day], from: next),
                       DateComponents(year: 2026, month: 1, day: 31))

        let feb = RecurringEngine.nextMonthly(after: next, day: 31, calendar: calendar)
        XCTAssertEqual(calendar.dateComponents([.year, .month, .day], from: feb),
                       DateComponents(year: 2026, month: 2, day: 28))
    }

    func testNextMonthlyLeapYearFromJan31() {
        let jan31 = date(2024, 1, 31)
        let febLeap = RecurringEngine.nextMonthly(after: jan31, day: 31, calendar: calendar)
        XCTAssertEqual(calendar.dateComponents([.year, .month, .day], from: febLeap),
                       DateComponents(year: 2024, month: 2, day: 29))
    }
}

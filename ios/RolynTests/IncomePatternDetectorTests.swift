import XCTest
@testable import Rolyn

final class IncomePatternDetectorTests: XCTestCase {

    private let calendar = Calendar(identifier: .gregorian)

    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    func testDetectsSalaryRepeatingOnTheSameDayOfMonth() {
        let income = [
            (day: day(2026, 5, 18), amountMinor: 940_000),
            (day: day(2026, 6, 18), amountMinor: 940_000),
            (day: day(2026, 7, 18), amountMinor: 960_000),
        ]
        let result = IncomePatternDetector.detect(
            incomeDays: income, now: day(2026, 8, 1), calendar: calendar
        )

        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].dayOfMonth, 18)
        XCTAssertEqual(result[0].amountMinor, 940_000, "median, not the last payout")
        XCTAssertEqual(result[0].occurrences, 3)
    }

    func testTreatsNearbyDaysAsOneEvent() {
        let income = [
            (day: day(2026, 5, 18), amountMinor: 500_000),
            (day: day(2026, 6, 17), amountMinor: 500_000),
            (day: day(2026, 7, 20), amountMinor: 500_000),
        ]
        let result = IncomePatternDetector.detect(
            incomeDays: income, now: day(2026, 8, 1), calendar: calendar
        )

        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].dayOfMonth, 18)
    }

    func testSingleIncomeDoesNotInventMonthlySalary() {
        let result = IncomePatternDetector.detect(
            incomeDays: [(day: day(2026, 7, 16), amountMinor: 1_000_000)],
            now: day(2026, 8, 1),
            calendar: calendar
        )

        XCTAssertTrue(result.isEmpty, "One deposit is not evidence of a monthly salary")
    }

    func testFutureIncomeCannotTrainTheForecast() {
        let result = IncomePatternDetector.detect(
            incomeDays: [
                (day: day(2026, 8, 16), amountMinor: 100_000),
                (day: day(2026, 9, 16), amountMinor: 100_000),
            ],
            now: day(2026, 8, 1), calendar: calendar
        )
        XCTAssertTrue(result.isEmpty)
    }

    func testOneOffIncomeIsIgnoredOnLongHistory() {
        let income = [
            (day: day(2026, 2, 4), amountMinor: 800_000),
            (day: day(2026, 3, 4), amountMinor: 800_000),
            (day: day(2026, 4, 4), amountMinor: 800_000),
            (day: day(2026, 5, 4), amountMinor: 800_000),
            (day: day(2026, 6, 4), amountMinor: 800_000),
            (day: day(2026, 7, 4), amountMinor: 800_000),
            (day: day(2026, 7, 22), amountMinor: 2_500_000),
        ]
        let result = IncomePatternDetector.detect(
            incomeDays: income, now: day(2026, 8, 1), calendar: calendar
        )

        XCTAssertEqual(result.map(\.dayOfMonth), [4], "a one-off deposit does not repeat")
    }

    func testStalePatternIsDropped() {
        let income = [
            (day: day(2026, 1, 10), amountMinor: 700_000),
            (day: day(2026, 2, 10), amountMinor: 700_000),
        ]
        let result = IncomePatternDetector.detect(
            incomeDays: income, now: day(2026, 8, 1), calendar: calendar
        )

        XCTAssertTrue(result.isEmpty)
    }

    func testWildlyDifferentAmountsAreNotOnePattern() {
        let income = [
            (day: day(2026, 6, 12), amountMinor: 100_000),
            (day: day(2026, 7, 12), amountMinor: 5_000_000),
        ]
        let result = IncomePatternDetector.detect(
            incomeDays: income, now: day(2026, 8, 1), calendar: calendar
        )

        XCTAssertTrue(result.isEmpty, "a 50x spread in amounts is not one event")
    }

    func testExpectedFlowsLandOnMatchingFutureDays() {
        let expectation = IncomeExpectation(dayOfMonth: 18, amountMinor: 940_000, occurrences: 3)
        let futureDays = (2...31).map { day(2026, 8, $0) }

        let flows = IncomePatternDetector.expectedFlows(
            expectations: [expectation],
            futureDays: futureDays,
            skippedDaysOfMonth: [],
            calendar: calendar
        )

        XCTAssertEqual(flows.count, 1)
        XCTAssertEqual(flows[day(2026, 8, 18)], 940_000)
    }

    func testExpectedFlowsSkipDaysAlreadyCoveredByARule() {
        let expectation = IncomeExpectation(dayOfMonth: 18, amountMinor: 940_000, occurrences: 3)
        let flows = IncomePatternDetector.expectedFlows(
            expectations: [expectation],
            futureDays: (2...31).map { day(2026, 8, $0) },
            skippedDaysOfMonth: [17],
            calendar: calendar
        )

        XCTAssertTrue(flows.isEmpty, "a manual rule already books this salary into the balance")
    }

    func testExpectationClampsToShortMonth() {
        let expectation = IncomeExpectation(dayOfMonth: 31, amountMinor: 500_000, occurrences: 2)
        let flows = IncomePatternDetector.expectedFlows(
            expectations: [expectation],
            futureDays: (2...30).map { day(2026, 9, $0) },
            skippedDaysOfMonth: [],
            calendar: calendar
        )

        XCTAssertEqual(flows[day(2026, 9, 30)], 500_000, "September has no 31st — paid on the 30th")
    }
}

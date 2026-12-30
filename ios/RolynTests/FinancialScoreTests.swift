import XCTest
@testable import Rolyn

final class FinancialScoreTests: XCTestCase {
    func testEmptyDataDoesNotInventScore() {
        let score = FinancialScore.calculate(budgetPace: nil, activeDays: 0, elapsedDays: 15, incomeMinor: 0, subscriptionsMinor: 0)
        XCTAssertNil(score.total)
        XCTAssertEqual(score.availableMaximum, 0)
    }
    func testAvailableFactorsAreNormalized() {
        let score = FinancialScore.calculate(budgetPace: 1, activeDays: 10, elapsedDays: 10, incomeMinor: 10000, subscriptionsMinor: 2000)
        XCTAssertEqual(score.factors.map(\.points), [nil, 35, 20, 8])
        XCTAssertEqual(score.availableMaximum, 65)
        XCTAssertEqual(score.total, 97)
    }
    func testOverspendingIsBounded() {
        let score = FinancialScore.calculate(budgetPace: 3, activeDays: 1, elapsedDays: 20, incomeMinor: 100, subscriptionsMinor: 200)
        XCTAssertEqual(score.factors.map(\.points), [nil, 0, 1, 0])
        XCTAssertEqual(score.total, 2)
    }
    func testConsistencyNeedsAWeekAndIncomeIsRequired() {
        let score = FinancialScore.calculate(budgetPace: 1.5, activeDays: 1, elapsedDays: 1, incomeMinor: 0, subscriptionsMinor: 100)
        XCTAssertEqual(score.factors.map(\.points), [nil, 18, nil, nil])
        XCTAssertEqual(score.total, 51)
    }
}

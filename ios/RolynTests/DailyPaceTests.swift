import XCTest
@testable import Rolyn

final class DailyPaceTests: XCTestCase {

    func testNoSpendToday() {
        let pace = DailyPace.classify(todayMinor: 0, averageMinor: 5_000)
        XCTAssertEqual(pace, .idle)
        XCTAssertFalse(pace.hasSpend)
    }

    func testAboveAverageIsOverPace() {
        let pace = DailyPace.classify(todayMinor: 6_000, averageMinor: 5_000)
        XCTAssertTrue(pace.hasSpend)
        XCTAssertTrue(pace.overPace)
        XCTAssertEqual(pace.percent, 20)
    }

    func testBelowAverageIsUnderPace() {
        let pace = DailyPace.classify(todayMinor: 4_000, averageMinor: 5_000)
        XCTAssertTrue(pace.hasSpend)
        XCTAssertFalse(pace.overPace)
        XCTAssertEqual(pace.percent, 20)
    }

    func testExactlyOnAverageIsNotOver() {
        let pace = DailyPace.classify(todayMinor: 5_000, averageMinor: 5_000)
        XCTAssertFalse(pace.overPace)
        XCTAssertEqual(pace.percent, 0)
    }

    func testNoBaselineDropsThePercent() {
        let pace = DailyPace.classify(todayMinor: 3_000, averageMinor: 0)
        XCTAssertTrue(pace.hasSpend)
        XCTAssertTrue(pace.overPace)
        XCTAssertNil(pace.percent)
    }

    func testPercentRounds() {
        // 5_750 vs 5_000 = 15%
        XCTAssertEqual(DailyPace.classify(todayMinor: 5_750, averageMinor: 5_000).percent, 15)
        // 5_333 vs 5_000 = 6.66% -> 7
        XCTAssertEqual(DailyPace.classify(todayMinor: 5_333, averageMinor: 5_000).percent, 7)
    }
}

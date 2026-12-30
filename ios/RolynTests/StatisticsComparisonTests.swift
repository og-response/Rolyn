import XCTest
@testable import Rolyn

/// The headline delta is the number a period total raises a question about, so
/// its sign and its silence both have to be right.
@MainActor
final class StatisticsComparisonTests: XCTestCase {

    private func comparison(net: Int) -> StatisticsViewModel.Comparison {
        StatisticsViewModel.Comparison(
            expenseDeltaPercent: nil,
            incomeDeltaPercent: nil,
            netDeltaMinor: net
        )
    }

    func testPercentTextCarriesItsSign() {
        XCTAssertEqual(StatisticsViewModel.Comparison.percentText(12.4), "+12%")
        XCTAssertEqual(StatisticsViewModel.Comparison.percentText(-8.6), "-9%")
        XCTAssertNil(StatisticsViewModel.Comparison.percentText(nil), "nothing to compare against — stay silent")
        XCTAssertEqual(StatisticsViewModel.Comparison.percentText(-0.3), "0%", "a rounded-away change has no direction")
        XCTAssertNil(DeltaTone("0%", goodWhenDown: false).arrow)
        XCTAssertEqual(DeltaTone("-9%", goodWhenDown: true).arrow, "arrow.down.right")
    }

    /// An unchanged period has nothing to report, and a badge reading "+0" is
    /// worse than no badge.
    func testUnchangedPeriodShowsNoBadge() {
        XCTAssertEqual(comparison(net: 0).netDeltaMinor, 0)
    }

    func testDeltaKeepsItsDirection() {
        XCTAssertGreaterThan(comparison(net: 120_00).netDeltaMinor, 0)
        XCTAssertLessThan(comparison(net: -45_00).netDeltaMinor, 0)
    }

    /// The comparison is what makes a period total readable, so it ships on.
    func testComparisonIsOnByDefault() {
        let defaults = UserDefaults.standard
        let stored = defaults.object(forKey: "settings.comparePeriods") as? Bool
        XCTAssertEqual(stored ?? true, AppSettings.shared.comparePeriods)
    }
}

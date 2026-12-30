import XCTest
@testable import Rolyn

/// Appearance choices are stored settings, so what is worth pinning is how they
/// are kept: the fresh-install default, the relaunch round-trip, and where an
/// unreadable value falls back to.
@MainActor
final class AppSettingsTests: XCTestCase {

    func testAFreshInstallOpensWithGroupedActivity() {
        XCTAssertEqual(
            AppSettings.ActivityListStyle(stored: nil),
            .grouped,
            "with no stored value the Home list should be grouped"
        )
    }

    func testActivityListStoredNamesAreTheOnesWeShipped() {
        XCTAssertEqual(AppSettings.ActivityListStyle.bars.rawValue, "bars")
        XCTAssertEqual(AppSettings.ActivityListStyle.grouped.rawValue, "grouped")
    }

    func testEveryActivityListStyleSurvivesTheRoundTrip() {
        for style in AppSettings.ActivityListStyle.allCases {
            XCTAssertEqual(
                AppSettings.ActivityListStyle(stored: style.rawValue),
                style,
                "style \"\(style.rawValue)\" did not survive write and read"
            )
        }
    }

    func testAnUnknownActivityListStyleFallsBackToGrouped() {
        XCTAssertEqual(AppSettings.ActivityListStyle(stored: "timeline"), .grouped)
        XCTAssertEqual(AppSettings.ActivityListStyle(stored: ""), .grouped)
    }

    func testChoosingAnActivityListStyleWritesItThroughToDefaults() {
        let settings = AppSettings.shared
        let original = settings.activityListStyle
        defer { settings.activityListStyle = original }

        settings.activityListStyle = .bars
        XCTAssertEqual(
            UserDefaults.standard.string(forKey: "settings.activityListStyle"),
            "bars"
        )

        settings.activityListStyle = .grouped
        XCTAssertEqual(
            UserDefaults.standard.string(forKey: "settings.activityListStyle"),
            "grouped"
        )
    }

    func testTheBudgetChartIsRememberedAndStartsAsALine() {
        let settings = AppSettings.shared
        let original = settings.budgetChart
        defer { settings.budgetChart = original }

        XCTAssertEqual(AppSettings.BudgetChart(stored: nil), .line)
        XCTAssertEqual(AppSettings.BudgetChart(stored: "bars"), .line)
        settings.budgetChart = .ring
        XCTAssertEqual(AppSettings.BudgetChart(stored: UserDefaults.standard.string(forKey: "settings.budgetChart")), .ring)
    }

    func testTextSizeDefaultsToStandardAndUnknownValuesFallBack() {
        XCTAssertEqual(AppSettings.TextSize(stored: nil), .standard)
        XCTAssertEqual(AppSettings.TextSize(stored: "not-a-size"), .standard)
        XCTAssertEqual(AppSettings.TextSize(stored: ""), .standard)
    }

    func testTextSizeStoredNamesAndScalesAreStable() {
        XCTAssertEqual(AppSettings.TextSize.small.rawValue, "small")
        XCTAssertEqual(AppSettings.TextSize.standard.rawValue, "standard")
        XCTAssertEqual(AppSettings.TextSize.large.rawValue, "large")
        XCTAssertEqual(AppSettings.TextSize.small.scale, 0.90)
        XCTAssertEqual(AppSettings.TextSize.standard.scale, 1.0)
        XCTAssertEqual(AppSettings.TextSize.large.scale, 1.15)

        for size in AppSettings.TextSize.allCases {
            XCTAssertEqual(AppSettings.TextSize(stored: size.rawValue), size)
        }
    }

    func testChoosingTextSizeWritesItThroughToDefaults() {
        let settings = AppSettings.shared
        let original = settings.textSize
        defer { settings.textSize = original }

        settings.textSize = .large
        XCTAssertEqual(
            UserDefaults.standard.string(forKey: "settings.textSize"),
            "large"
        )

        settings.textSize = .standard
        XCTAssertEqual(
            UserDefaults.standard.string(forKey: "settings.textSize"),
            "standard"
        )
    }
}

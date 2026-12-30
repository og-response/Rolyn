import XCTest
@testable import Rolyn

final class WidgetSnapshotTests: XCTestCase {

    func testIdentifiersFollowTheBundleID() throws {
        let bundleID = try XCTUnwrap(Bundle.main.bundleIdentifier)
        XCTAssertEqual(AppIdentity.bundleID, bundleID)
        XCTAssertEqual(AppIdentity.appGroup, "group.\(bundleID)")
        let containers = Bundle.main.object(forInfoDictionaryKey: "NSUbiquitousContainers") as? [String: Any]
        XCTAssertEqual(containers.map { Array($0.keys) }, [AppIdentity.cloudContainer])
    }

    func testRoundTripThroughAppGroupDefaults() {
        let suite = "test.Rolyn.widget.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let snapshot = WidgetSnapshot.placeholder
        WidgetSnapshotStore.save(snapshot, defaults: defaults)

        let loaded = WidgetSnapshotStore.load(defaults: defaults)
        XCTAssertEqual(loaded?.title, snapshot.title)
        XCTAssertEqual(loaded?.balanceText, snapshot.balanceText)
        XCTAssertEqual(loaded?.incomeText, snapshot.incomeText)
        XCTAssertEqual(loaded?.chartValues, snapshot.chartValues)
        XCTAssertEqual(loaded?.todaySpentText, snapshot.todaySpentText)
        XCTAssertEqual(loaded?.todayOverPace, snapshot.todayOverPace)
        XCTAssertEqual(loaded?.budget?.percentText, snapshot.budget?.percentText)
        XCTAssertEqual(loaded?.budget?.status, snapshot.budget?.status)
    }

    func testBudgetlessSnapshotRoundTrips() {
        let suite = "test.Rolyn.widget.nobudget.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        var snapshot = WidgetSnapshot.placeholder
        snapshot.budget = nil
        WidgetSnapshotStore.save(snapshot, defaults: defaults)

        let loaded = WidgetSnapshotStore.load(defaults: defaults)
        XCTAssertNotNil(loaded)
        XCTAssertNil(loaded?.budget)
    }

    func testClearRemovesThePayload() {
        let suite = "test.Rolyn.widget.clear.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        WidgetSnapshotStore.save(.placeholder, defaults: defaults)
        WidgetSnapshotStore.clear(defaults: defaults)
        XCTAssertNil(WidgetSnapshotStore.load(defaults: defaults))
    }
}

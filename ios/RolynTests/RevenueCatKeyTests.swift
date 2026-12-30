import XCTest
@testable import Rolyn

final class RevenueCatKeyTests: XCTestCase {

    func testReleaseTakesOnlyAnAppStoreKey() {
        XCTAssertNil(RevenueCatManager.releaseAPIKey(nil))
        XCTAssertNil(RevenueCatManager.releaseAPIKey(""))
        XCTAssertNil(RevenueCatManager.releaseAPIKey("$(REVENUECAT_API_KEY)"))
        XCTAssertNil(RevenueCatManager.releaseAPIKey("test_abc"))
        XCTAssertEqual(RevenueCatManager.releaseAPIKey("appl_abc"), "appl_abc")
    }

    func testDebugTakesOnlyATestStoreKey() {
        XCTAssertNil(RevenueCatManager.testAPIKey(nil))
        XCTAssertNil(RevenueCatManager.testAPIKey(""))
        XCTAssertNil(RevenueCatManager.testAPIKey("appl_abc"))
        XCTAssertEqual(RevenueCatManager.testAPIKey("test_abc"), "test_abc")
    }
}

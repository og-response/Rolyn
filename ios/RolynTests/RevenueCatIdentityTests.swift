import CloudKit
import XCTest
@testable import Rolyn

final class RevenueCatIdentityTests: XCTestCase {

    func testSignedInICloudUserKeepsOneCustomerIDAcrossReinstalls() async {
        let id = await RevenueCatManager.iCloudUserID(status: { .available }, recordName: { "_a1b2c3" })
        XCTAssertEqual(id, "_a1b2c3")
    }

    func testWithoutICloudTheCustomerStaysAnonymous() async {
        for status: CKAccountStatus in [.noAccount, .restricted, .temporarilyUnavailable, .couldNotDetermine] {
            let id = await RevenueCatManager.iCloudUserID(status: { status }, recordName: { "_a1b2c3" })
            XCTAssertNil(id)
        }
    }

    func testICloudErrorsKeepTheCustomerAnonymous() async {
        struct Offline: Error {}
        let failedStatus = await RevenueCatManager.iCloudUserID(status: { throw Offline() }, recordName: { "_a1b2c3" })
        let failedRecord = await RevenueCatManager.iCloudUserID(status: { .available }, recordName: { throw Offline() })
        XCTAssertNil(failedStatus)
        XCTAssertNil(failedRecord)
    }
}

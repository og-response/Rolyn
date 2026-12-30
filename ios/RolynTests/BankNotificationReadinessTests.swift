import XCTest
import FoundationModels
@testable import Rolyn

@available(iOS 26.0, *)
final class BankNotificationReadinessTests: XCTestCase {
    func testOnlyAnAvailableModelAllowsSetup() {
        XCTAssertEqual(BankNotificationReadiness(.available), .ready)
        XCTAssertEqual(BankNotificationReadiness(.unavailable(.appleIntelligenceNotEnabled)), .turnOnAppleIntelligence)
        XCTAssertEqual(BankNotificationReadiness(.unavailable(.deviceNotEligible)), .unsupportedDevice)
        XCTAssertEqual(BankNotificationReadiness(.unavailable(.modelNotReady)), .preparing)
    }

    func testBankShortcutShipsSignedInTheApp() throws {
        let url = try ApplePayShortcutPackage.exportURL(for: .bank)
        XCTAssertEqual(url.lastPathComponent, "Rolyn Bank.shortcut")
    }
}

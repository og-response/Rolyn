import XCTest
@testable import Rolyn

final class ExportPasswordPolicyTests: XCTestCase {
    func testRejectsShortAndSingleClassPasswords() {
        XCTAssertNotNil(ExportPasswordPolicy.validationMessage(for: "Short1!"))
        XCTAssertNotNil(ExportPasswordPolicy.validationMessage(for: "abcdefghijkl"))
        XCTAssertNotNil(ExportPasswordPolicy.validationMessage(for: String(repeating: "a", count: 24)))
    }

    func testAcceptsMixedPasswordAtMinimumLength() {
        XCTAssertNil(ExportPasswordPolicy.validationMessage(for: "correct-horse7"))
    }

    func testAcceptsLongPassphraseWithoutForcedDigits() {
        XCTAssertNil(
            ExportPasswordPolicy.validationMessage(for: "correct horse battery staple")
        )
    }

    func testRejectsExcessivelyLongPassword() {
        XCTAssertNotNil(
            ExportPasswordPolicy.validationMessage(
                for: String(repeating: "a", count: ExportPasswordPolicy.maximumLength + 1) + "1"
            )
        )
    }
}

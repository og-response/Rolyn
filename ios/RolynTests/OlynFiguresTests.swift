import XCTest
@testable import Rolyn

final class OlynFiguresTests: XCTestCase {
    private let outputs = [#"{"accounts":[{"name":"Test","currency":"PLN","balance":"1234.5"}],"spent":"683.5","income":"8000","date":"2026-12-31"}"#]

    private func isGrounded(_ reply: String, outputs: [String]? = nil, asked: String = "") -> Bool {
        OlynFigures.areGrounded(reply, toolOutputs: outputs ?? self.outputs, userTexts: [asked])
    }

    func testFiguresFromToolsPassInEveryNotation() {
        for reply in ["You have **1,234.50 PLN**.", "Masz 1 234,50 zł.", "У тебя 1\u{00A0}234,5 PLN.", "€683.50 this month", "You spent 684 PLN.",
                      "Du hast 1.234,50 PLN.", "You have 1235 PLN", "Nothing was recorded.", "In December 2026 you had 3 payments."] {
            XCTAssertTrue(isGrounded(reply), reply)
        }
    }

    func testAnInventedFigureIsCaught() {
        for reply in ["W tym miesiącu **6800** złotych wydałeś.", "Wydano **683,60 EUR**.", "You spent 15 PLN.", "Around $40", "It grew by 37%.", "12 zł"] {
            XCTAssertFalse(isGrounded(reply), reply)
        }
    }

    func testDifferencesAndSharesOfToolFiguresPass() {
        XCTAssertTrue(isGrounded("You kept 7316.50 PLN."))
        XCTAssertTrue(isGrounded("You spent 8.5% of your income."))
        XCTAssertTrue(isGrounded("You spent about 9% of your income."))
    }

    func testFiguresNeedAToolButTheUsersOwnAmountDoesNot() {
        XCTAssertFalse(isGrounded("You spent 0 PLN.", outputs: []))
        XCTAssertTrue(isGrounded("You spent 0 PLN."))
        XCTAssertTrue(isGrounded("Saved 45.99 PLN.", outputs: [], asked: "BLIK 45,99 PLN"))
        XCTAssertTrue(isGrounded("Nothing to report.", outputs: []))
    }
}

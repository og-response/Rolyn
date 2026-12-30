import XCTest
@testable import Rolyn

@MainActor
final class FormattersTests: XCTestCase {

    func testPolishGroupingStartsAtFourDigits() {
        XCTAssertEqual(Formatters.money(minor: 823_456, currency: .pln), "8\u{00A0}234,56 zł")
        XCTAssertEqual(Formatters.money(minor: 500_000, currency: .pln), "5\u{00A0}000,00 zł")
        XCTAssertEqual(Formatters.money(minor: 325_000, currency: .pln), "3\u{00A0}250,00 zł")
    }

    func testSmallAmountsHaveNoSeparator() {
        XCTAssertEqual(Formatters.money(minor: 4567, currency: .pln), "45,67 zł")
    }

    func testNegativeKeepsSign() {
        XCTAssertEqual(Formatters.money(minor: -823_456, currency: .pln), "-8\u{00A0}234,56 zł")
    }

    func testForcedSign() {
        XCTAssertEqual(Formatters.money(minor: 823_456, currency: .pln, forceSign: true), "+8\u{00A0}234,56 zł")
    }

    func testADailyAmountIsRoundedDownSoItNeverPromisesTooMuch() {
        XCTAssertEqual(Formatters.wholeMoneyDown(minor: 653, currency: .pln), "6 zł")
        XCTAssertEqual(Formatters.wholeMoneyDown(minor: 125_099, currency: .pln), "1\u{00A0}250 zł")
        XCTAssertEqual(Formatters.wholeMoneyDown(minor: 45, currency: .pln), "0,45 zł")
    }
}

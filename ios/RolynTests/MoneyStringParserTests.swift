import XCTest
@testable import Rolyn

final class MoneyStringParserTests: XCTestCase {

    // MARK: - decimalMagnitude (gated rule: receipt OCR + voice)

    func testSeparatorDisambiguation() {
        XCTAssertEqual(MoneyStringParser.decimalMagnitude(from: "1.234,56"), Decimal(string: "1234.56"))
        XCTAssertEqual(MoneyStringParser.decimalMagnitude(from: "1,234.56"), Decimal(string: "1234.56"))
        XCTAssertEqual(MoneyStringParser.decimalMagnitude(from: "12,34"), Decimal(string: "12.34"))
        XCTAssertEqual(MoneyStringParser.decimalMagnitude(from: "12.34"), Decimal(string: "12.34"))
        XCTAssertEqual(MoneyStringParser.decimalMagnitude(from: "1 234,56"), Decimal(string: "1234.56"))
        XCTAssertEqual(MoneyStringParser.decimalMagnitude(from: "1234"), Decimal(string: "1234"))
    }

    func testTrailingDigitGate() {
        // One trailing digit is still a decimal point.
        XCTAssertEqual(MoneyStringParser.decimalMagnitude(from: "12,3"), Decimal(string: "12.3"))
        // Two trailing digits — decimal point.
        XCTAssertEqual(MoneyStringParser.decimalMagnitude(from: "1.23"), Decimal(string: "1.23"))
        // Three trailing digits — the separator is grouping, not a decimal point.
        XCTAssertEqual(MoneyStringParser.decimalMagnitude(from: "1.234"), Decimal(string: "1234"))
    }

    func testMagnitudeIsUnsigned() {
        // A leading sign is not [0-9.,], so it is ignored — magnitude only.
        XCTAssertEqual(MoneyStringParser.decimalMagnitude(from: "-800"), Decimal(string: "800"))
    }

    func testEmptyAndGarbageReturnNil() {
        XCTAssertNil(MoneyStringParser.decimalMagnitude(from: ""))
        XCTAssertNil(MoneyStringParser.decimalMagnitude(from: "abc"))
        XCTAssertNil(MoneyStringParser.decimalMagnitude(from: ".,"))
        XCTAssertNil(MoneyStringParser.decimalMagnitude(from: "zł"))
    }

    // MARK: - signedDecimal (ungated + sign-aware rule: CSV/XLSX importer)

    func testSignedDecimalKeepsSignAndValue() {
        XCTAssertEqual(MoneyStringParser.signedDecimal(from: "-800"), Decimal(-800))
        XCTAssertEqual(MoneyStringParser.signedDecimal(from: "70"), Decimal(70))
        XCTAssertEqual(MoneyStringParser.signedDecimal(from: "1.234,56"), Decimal(string: "1234.56"))
        XCTAssertEqual(MoneyStringParser.signedDecimal(from: "1,234.56"), Decimal(string: "1234.56"))
    }

    func testSignedDecimalReadsAccountingNegatives() {
        XCTAssertEqual(MoneyStringParser.signedDecimal(from: "(12.50)"), Decimal(string: "-12.50"))
        XCTAssertEqual(MoneyStringParser.signedDecimal(from: "12.50-"), Decimal(string: "-12.50"))
        XCTAssertEqual(MoneyStringParser.signedDecimal(from: "\u{2212}3"), Decimal(-3))
        XCTAssertEqual(MoneyStringParser.signedDecimal(from: "-"), nil)
    }

    func testSignedDecimalRejectsEmptyAndGarbage() {
        XCTAssertNil(MoneyStringParser.signedDecimal(from: ""))
        XCTAssertNil(MoneyStringParser.signedDecimal(from: "abc"))
        XCTAssertNil(MoneyStringParser.signedDecimal(from: "-"))
    }

    /// The two rules are intentionally different and must not be merged: the
    /// importer treats a lone separator as the decimal point (no trailing-digit
    /// gate), while the magnitude rule reads 3 trailing digits as grouping.
    func testTheTwoRulesDivergeOnLoneSeparator() {
        XCTAssertEqual(MoneyStringParser.decimalMagnitude(from: "1.234"), Decimal(string: "1234"))
        XCTAssertEqual(MoneyStringParser.signedDecimal(from: "1.234"), Decimal(string: "1.234"))
    }

    func testCurrencyAwareSpreadsheetGroupingDoesNotShrinkCommonAmounts() {
        XCTAssertEqual(
            MoneyStringParser.signedDecimal(from: "1,234", minorUnitExponent: 2),
            Decimal(1234)
        )
        XCTAssertEqual(
            MoneyStringParser.signedDecimal(from: "1.234", minorUnitExponent: 2),
            Decimal(1234)
        )
        XCTAssertEqual(
            MoneyStringParser.signedDecimal(from: "1,234", minorUnitExponent: 0),
            Decimal(1234)
        )
        XCTAssertEqual(
            MoneyStringParser.signedDecimal(from: "1,234", minorUnitExponent: 3),
            Decimal(string: "1.234")
        )
        XCTAssertNil(
            MoneyStringParser.signedDecimal(from: "0,123", minorUnitExponent: 2),
            "an unrepresentable 3-digit fraction must not silently become 123"
        )
    }
}

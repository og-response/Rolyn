import XCTest
@testable import Rolyn

final class MoneyTests: XCTestCase {

    func testArithmetic() {
        let a = Money(amountMinor: 123_450, currency: .pln)
        let b = Money(amountMinor: 4_567, currency: .pln)
        XCTAssertEqual((a - b).amountMinor, 118_883)
        XCTAssertEqual((a + b).amountMinor, 128_017)
    }

    func testDecimalRoundTrip() {
        let m = Money(decimal: Decimal(string: "7265.31")!, currency: .pln)
        XCTAssertEqual(m.amountMinor, 726_531)
        XCTAssertEqual(m.decimalValue, Decimal(string: "7265.31")!)
    }

    func testDecimalRoundingHalfUp() {
        XCTAssertEqual(Money(decimal: Decimal(string: "1.005")!, currency: .pln).amountMinor, 101)
        XCTAssertEqual(Money(decimal: Decimal(string: "1.004")!, currency: .pln).amountMinor, 100)
        XCTAssertEqual(Money(decimal: Decimal(string: "-1.005")!, currency: .pln).amountMinor, -101)
    }

    func testNegation() {
        let m = Money(amountMinor: 500, currency: .pln)
        XCTAssertEqual(m.negated.amountMinor, -500)
        XCTAssertTrue(m.negated.isNegative)
    }

    func testValidatingDecimalRejectsAmountsOutsideIntRange() throws {
        let max = try XCTUnwrap(Decimal(string: "92233720368547758.07"))
        let aboveMax = try XCTUnwrap(Decimal(string: "92233720368547758.08"))
        let min = try XCTUnwrap(Decimal(string: "-92233720368547758.08"))
        let belowMin = try XCTUnwrap(Decimal(string: "-92233720368547758.09"))

        XCTAssertEqual(Money(validating: max, currency: .pln)?.amountMinor, Int.max)
        XCTAssertNil(Money(validating: aboveMax, currency: .pln))
        XCTAssertEqual(Money(validating: min, currency: .pln)?.amountMinor, Int.min)
        XCTAssertNil(Money(validating: belowMin, currency: .pln))
    }

    func testExtremeLegacyMinorUnitsDoNotTrapDuringMagnitudeAndArithmetic() {
        let minimum = Money(amountMinor: .min, currency: .pln)
        XCTAssertEqual(minimum.magnitudeMinor, .max)
        XCTAssertEqual(minimum.negated.amountMinor, .max)
        XCTAssertEqual(
            (Money(amountMinor: .max, currency: .pln)
                + Money(amountMinor: 1, currency: .pln)).amountMinor,
            .max
        )
        XCTAssertEqual(
            (Money(amountMinor: .min, currency: .pln)
                - Money(amountMinor: 1, currency: .pln)).amountMinor,
            .min
        )
    }

    func testExchangeConversion() {
        struct FixedRates: ExchangeRateProvider {
            func rate(from: Currency, to: Currency) -> Decimal? {
                if from == .eur && to == .pln { return Decimal(string: "4.30")! }
                return nil
            }
        }
        let provider = FixedRates()
        let eur = Money(amountMinor: 10_000, currency: .eur) // 100 EUR
        let pln = provider.convert(eur, to: .pln)
        XCTAssertEqual(pln?.amountMinor, 43_000)
        XCTAssertNil(provider.convert(Money(amountMinor: 1, currency: .usd), to: .pln))
        XCTAssertEqual(provider.convert(eur, to: .eur)?.amountMinor, 10_000)
    }
}

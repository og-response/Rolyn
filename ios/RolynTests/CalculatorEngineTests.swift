import XCTest
@testable import Rolyn

final class CalculatorEngineTests: XCTestCase {

    private func type(_ engine: inout CalculatorEngine, _ sequence: String) {
        for ch in sequence {
            switch ch {
            case "0"..."9": engine.inputDigit(Int(String(ch))!)
            case ",": engine.inputComma()
            case "+": engine.apply(.add)
            case "-": engine.apply(.subtract)
            case "*": engine.apply(.multiply)
            case "/": engine.apply(.divide)
            case "=": engine.equals()
            case "%": engine.percent()
            case "<": engine.backspace()
            default: XCTFail("unknown \(ch)")
            }
        }
    }

    func testDigitsAndComma() {
        var e = CalculatorEngine()
        type(&e, "7265,31")
        XCTAssertEqual(e.entry, "7265,31")
        XCTAssertEqual(e.displayText, "7 265,31")
        XCTAssertEqual(e.entryDecimal, Decimal(string: "7265.31"))
    }

    func testExpressionTextShowsChainAndRunningResult() {
        var e = CalculatorEngine()
        XCTAssertNil(e.expressionText)
        type(&e, "55*55+55")
        XCTAssertEqual(e.expressionText, "55 × 55 + 55")
        XCTAssertEqual(e.resultText, "3 080")
        type(&e, "-")
        XCTAssertEqual(e.expressionText, "55 × 55 + 55 −")
        type(&e, "/")
        XCTAssertEqual(e.expressionText, "55 × 55 + 55 ÷")
        type(&e, "1000=")
        XCTAssertNil(e.expressionText)
        XCTAssertEqual(e.displayText, "3,08")
    }

    func testLeadingZeroReplaced() {
        var e = CalculatorEngine()
        type(&e, "07")
        XCTAssertEqual(e.entry, "7")
    }

    func testSecondCommaIgnored() {
        var e = CalculatorEngine()
        type(&e, "1,2,3")
        XCTAssertEqual(e.entry, "1,23")
    }

    func testFractionLimitTwoDigits() {
        var e = CalculatorEngine()
        type(&e, "1,999")
        XCTAssertEqual(e.entry, "1,99")
    }

    func testBackspace() {
        var e = CalculatorEngine()
        type(&e, "125<")
        XCTAssertEqual(e.entry, "12")
        type(&e, "<<")
        XCTAssertEqual(e.entry, "0")
        type(&e, "<")
        XCTAssertEqual(e.entry, "0")
    }

    func testAddition() {
        var e = CalculatorEngine()
        type(&e, "12+7,5=")
        XCTAssertEqual(e.entry, "19,5")
        XCTAssertFalse(e.hasPendingOperation)
    }

    func testChainedOperatorsEvaluateSequentially() {
        var e = CalculatorEngine()
        type(&e, "2+3*4=")
        XCTAssertEqual(e.entry, "20")
    }

    func testOperatorReplacesEntryStart() {
        var e = CalculatorEngine()
        type(&e, "5+3")
        XCTAssertEqual(e.entry, "3")
        XCTAssertTrue(e.hasPendingOperation)
    }

    func testCommittedValueEvaluatesPending() {
        var e = CalculatorEngine()
        type(&e, "10+5")
        XCTAssertEqual(e.committedValue, 15)
        XCTAssertEqual(e.entry, "5", "entry unchanged")
    }

    func testDivisionByZeroIgnored() {
        var e = CalculatorEngine()
        type(&e, "8/0=")
        XCTAssertEqual(e.entry, "8")
    }

    func testPercent() {
        var e = CalculatorEngine()
        type(&e, "50%")
        XCTAssertEqual(e.entry, "0,5")
    }

    func testResultRoundedToTwoDigits() {
        var e = CalculatorEngine()
        type(&e, "10/3=")
        XCTAssertEqual(e.entry, "3,33")
    }

    func testArithmeticResultCannotOutgrowAmountField() {
        var e = CalculatorEngine()
        type(&e, "999999999*999999999=")

        XCTAssertEqual(e.committedValue, Decimal(string: "999999999.99"))
        XCTAssertNotNil(Money(validating: e.committedValue, currency: .pln))
    }

    func testTypingAfterEqualsStartsFresh() {
        var e = CalculatorEngine()
        type(&e, "2+2=7")
        XCTAssertEqual(e.entry, "7")
        XCTAssertEqual(e.committedValue, 7)
    }

    func testMoneyBridge() {
        var e = CalculatorEngine()
        type(&e, "45,67")
        let money = Money(decimal: e.committedValue, currency: .pln)
        XCTAssertEqual(money.amountMinor, 4_567)
    }

    func testOpensOnAnExistingAmountWithAllItsDigits() {
        XCTAssertEqual(CalculatorEngine(magnitudeOf: Money(amountMinor: 6_430, currency: .pln)).displayText, "64,30")
        XCTAssertEqual(CalculatorEngine(magnitudeOf: Money(amountMinor: 561_620, currency: .pln)).displayText, "5 616,20")
        XCTAssertEqual(CalculatorEngine(magnitudeOf: Money(amountMinor: 75_000, currency: .pln)).displayText, "750")
        XCTAssertEqual(CalculatorEngine(magnitudeOf: Money(amountMinor: 5, currency: .pln)).displayText, "0,05")
        XCTAssertEqual(CalculatorEngine(magnitudeOf: Money(amountMinor: -1_250, currency: .pln)).displayText, "12,50")
        XCTAssertEqual(CalculatorEngine(magnitudeOf: Money(amountMinor: 0, currency: .pln)).displayText, "0")
        let yen = CalculatorEngine(magnitudeOf: Money(amountMinor: 1_234, currency: CurrencyCatalog.currency(code: "JPY")))
        XCTAssertEqual(yen.displayText, "1 234")
        XCTAssertEqual(Money(decimal: yen.committedValue, currency: CurrencyCatalog.currency(code: "JPY")).amountMinor, 1_234)
    }

    func testDisplayFollowsTheDecimalSeparatorOfTheCurrency() {
        let engine = CalculatorEngine(magnitudeOf: Money(amountMinor: 123_450, currency: .usd))
        XCTAssertEqual(engine.displayText(decimal: "."), "1,234.50")
        XCTAssertEqual(engine.displayText(decimal: ","), "1 234,50")
        XCTAssertEqual(CalculatorEngine.decimalSeparator(for: .usd, locale: Locale(identifier: "en_US")), ".")
        XCTAssertEqual(CalculatorEngine.decimalSeparator(for: .usd, locale: Locale(identifier: "de_DE")), ",")
        XCTAssertEqual(CalculatorEngine.decimalSeparator(for: .pln, locale: Locale(identifier: "en_US")), ",")
    }
}

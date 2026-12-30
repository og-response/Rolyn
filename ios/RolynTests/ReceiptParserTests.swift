import XCTest
import CoreGraphics
@testable import Rolyn

final class ReceiptParserTests: XCTestCase {

    private func lines(_ raw: String) -> [OCRLine] {
        raw.split(separator: "\n").map { OCRLine(String($0)) }
    }

    /// Vision space: origin bottom-left, so a higher `y` is higher on the paper.
    private func boxed(_ text: String, x: CGFloat, y: CGFloat) -> OCRLine {
        OCRLine(text, boundingBox: CGRect(x: x, y: y, width: 0.15, height: 0.03))
    }

    private let refNow = Date(timeIntervalSince1970: 1_790_000_000) // ~2026-09-21, after the sample dates

    // MARK: - Amount parsing

    func testParseAmountFormats() {
        XCTAssertEqual(ReceiptParser.parseAmount("12.34", currency: .usd)?.amountMinor, 1_234)
        XCTAssertEqual(ReceiptParser.parseAmount("7,77", currency: .pln)?.amountMinor, 777)
        XCTAssertEqual(ReceiptParser.parseAmount("1 234,56", currency: .pln)?.amountMinor, 123_456)
        XCTAssertEqual(ReceiptParser.parseAmount("1,234.56", currency: .usd)?.amountMinor, 123_456)
        XCTAssertEqual(ReceiptParser.parseAmount("1234.56", currency: .usd)?.amountMinor, 123_456)
    }

    func testZeroDecimalCurrencyUsesWholeTokenWithoutPartialDecimalMatch() {
        let jpy = CurrencyCatalog.currency(code: "JPY")
        XCTAssertEqual(ReceiptParser.parseAmount("1,234", currency: jpy)?.amountMinor, 1_234)
        XCTAssertEqual(
            ReceiptParser.allAmounts(in: "TOTAL ¥1,234", currency: jpy).map(\.amountMinor),
            [1_234]
        )
        XCTAssertEqual(
            ReceiptParser.parse(
                lines: lines("TOKYO STORE\nTOTAL ¥1234"),
                defaultCurrency: jpy,
                now: refNow
            ).total?.amountMinor,
            1_234
        )
    }

    func testAmountMatcherDoesNotAcceptFractionOfMalformedToken() {
        XCTAssertTrue(
            ReceiptParser.allAmounts(in: "TOTAL 1,234.567", currency: .usd).isEmpty
        )
    }

    // MARK: - Currency detection

    func testCurrencyFromSymbolAndCode() {
        XCTAssertEqual(ReceiptParser.detectCurrency(in: "TOTAL 15,50 zł", default: .usd), .pln)
        XCTAssertEqual(ReceiptParser.detectCurrency(in: "TOTAL €12,00", default: .usd), .eur)
        XCTAssertEqual(ReceiptParser.detectCurrency(in: "RAZEM PLN 15,50", default: .usd), .pln)
    }

    func testIsoCodeMatchesOnlyWholeWord() {
        // "ALL" (Albanian lek) must not fire inside "SMALL".
        XCTAssertEqual(ReceiptParser.detectCurrency(in: "SMALL COFFEE 3.00", default: .usd), .usd)
    }

    // MARK: - Full receipts

    func testEnglishReceipt() {
        let receipt = ReceiptParser.parse(
            lines: lines("""
            WHOLE FOODS MARKET
            Sample location
            Sample phone
            Banana 1.29
            Milk 2% 3.49
            Bread 2.99
            SUBTOTAL 7.77
            TAX 0.62
            TOTAL 8.39
            2026-08-15
            Payment card
            """),
            defaultCurrency: .usd,
            now: refNow
        )

        XCTAssertEqual(receipt.merchant, "WHOLE FOODS MARKET")
        XCTAssertEqual(receipt.total?.amountMinor, 839)
        XCTAssertEqual(receipt.subtotal?.amountMinor, 777)
        XCTAssertEqual(receipt.tax?.amountMinor, 62)
        XCTAssertEqual(receipt.lineItems.map(\.name), ["Banana", "Milk 2%", "Bread"])
        XCTAssertEqual(receipt.lineItems.map(\.amount.amountMinor), [129, 349, 299])
        XCTAssertNotNil(receipt.purchasedAt)
    }

    func testReceiptWithLeadingQuantity() {
        let receipt = ReceiptParser.parse(
            lines: lines("""
            Corner Shop
            Sample location
            Bread 4.50
            2 x Coffee 5.00
            Butter 7.99
            TOTAL USD 27.49
            """),
            defaultCurrency: .usd,
            now: refNow
        )

        XCTAssertEqual(receipt.currency, .usd)
        XCTAssertEqual(receipt.total?.amountMinor, 2_749)

        let coffee = receipt.lineItems.first { $0.name == "Coffee" }
        XCTAssertEqual(coffee?.quantity, 2)
        XCTAssertEqual(coffee?.amount.amountMinor, 500)
        XCTAssertEqual(receipt.lineItems.map(\.name), ["Bread", "Coffee", "Butter"])
    }

    func testTotalFallsBackToLargestAmount() {
        // No total keyword — the biggest amount stands in.
        let receipt = ReceiptParser.parse(
            lines: lines("""
            Shop
            Item A 2.00
            Item B 9.90
            Item C 1.10
            """),
            defaultCurrency: .usd,
            now: refNow
        )
        XCTAssertEqual(receipt.total?.amountMinor, 990)
    }

    func testColumnsPairedByBoundingBox() {
        // Name and price arrive as separate observations in two columns.
        let receipt = ReceiptParser.parse(
            lines: [
                boxed("STORE", x: 0.40, y: 0.95),
                boxed("Apple", x: 0.10, y: 0.80), boxed("1.50", x: 0.80, y: 0.80),
                boxed("Bread", x: 0.10, y: 0.70), boxed("2.00", x: 0.80, y: 0.70),
                boxed("TOTAL", x: 0.10, y: 0.50), boxed("3.50", x: 0.80, y: 0.50)
            ],
            defaultCurrency: .usd,
            now: refNow
        )
        XCTAssertEqual(receipt.merchant, "STORE")
        XCTAssertEqual(receipt.total?.amountMinor, 350)
        XCTAssertEqual(receipt.lineItems.map(\.name), ["Apple", "Bread"])
        XCTAssertEqual(receipt.lineItems.map(\.amount.amountMinor), [150, 200])
    }

    func testPaymentLinesAreNotTotalOrItems() {
        let receipt = ReceiptParser.parse(
            lines: lines("""
            Store
            Coffee 3.00
            CASH 20.00
            CHANGE 17.00
            """),
            defaultCurrency: .usd,
            now: refNow
        )
        XCTAssertEqual(receipt.total?.amountMinor, 300, "change/cash is not the total")
        XCTAssertEqual(receipt.lineItems.map(\.name), ["Coffee"])
    }

    func testFutureDatesAreIgnored() {
        let receipt = ReceiptParser.parse(
            lines: lines("""
            Store
            Coffee 3.00
            2099-01-01
            """),
            defaultCurrency: .usd,
            now: refNow
        )
        XCTAssertNil(receipt.purchasedAt, "a future date cannot be the purchase date")
    }

    // MARK: - Merchant

    func testGenericReceiptTitleIsNotMerchant() {
        let receipt = ReceiptParser.parse(
            lines: lines("""
            Receipt
            Address: Sample location
            Tel: Sample phone
            Date: Sample date
            Lorem 6.50
            Ipsum 7.50
            AMOUNT 84.80
            """),
            defaultCurrency: .usd,
            now: refNow
        )
        XCTAssertNil(receipt.merchant, "the word Receipt is not a company name")
    }

    func testKnownBrandBeatsBoilerplateHeader() {
        let receipt = ReceiptParser.parse(
            lines: lines("""
            Receipt
            BIEDRONKA SP. Z O.O.
            Sample location
            Chleb 4,50
            RAZEM PLN 4,50
            """),
            defaultCurrency: .usd,
            now: refNow
        )
        XCTAssertEqual(receipt.merchant, "Biedronka")
    }

    func testKnownBrandGetsCanonicalSpelling() {
        let receipt = ReceiptParser.parse(
            lines: lines("""
            ZABKA
            Sample location
            Kawa 5,00
            RAZEM PLN 5,00
            """),
            defaultCurrency: .usd,
            now: refNow
        )
        XCTAssertEqual(receipt.merchant, "Żabka")
    }

    func testUnknownMerchantKeepsOcrText() {
        let receipt = ReceiptParser.parse(
            lines: lines("""
            Corner Cafe
            Latte 3.00
            TOTAL 3.00
            """),
            defaultCurrency: .usd,
            now: refNow
        )
        XCTAssertEqual(receipt.merchant, "Corner Cafe")
    }
}

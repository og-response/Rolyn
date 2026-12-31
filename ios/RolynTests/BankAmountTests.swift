import XCTest
@testable import Rolyn

final class BankAmountTests: XCTestCase {
    private func amounts(_ text: String) -> [String] {
        BankAmount.written(in: text).map { "\(NSDecimalNumber(decimal: $0.money.decimalValue).stringValue) \($0.money.currency.code)" }
    }

    func testAmountsAreReadTheWayBanksWriteThem() {
        XCTAssertEqual(amounts("24,50 PLN w BOLT.EU WARSAW"), ["24.5 PLN"])
        XCTAssertEqual(amounts("Wpływ 1 204,10 zł od JAN"), ["1204.1 PLN"])
        XCTAssertEqual(amounts("na kwote 32,40 zl w LIDL"), ["32.4 PLN"])
        XCTAssertEqual(amounts("Card payment EUR 12.50 at Lidl"), ["12.5 EUR"])
        XCTAssertEqual(amounts("Card payment of EUR 1,250.00 at IKEA"), ["1250 EUR"])
        XCTAssertEqual(amounts("Kartenzahlung 1.250,00 EUR bei IKEA"), ["1250 EUR"])
        XCTAssertEqual(amounts("Оплата 320,50 грн"), ["320.5 UAH"])
        XCTAssertEqual(amounts("Karta 4321 150,00 PLN EMPIK"), ["150 PLN"])
        XCTAssertEqual(amounts("Twój kod BLIK to 482 913. Ważny 2 minuty."), [])
    }

    func testTheModelCanOnlyPickAnAmountThatIsWritten() {
        var written = BankAmount.written(in: "Płatność 45,99 PLN w ZABKA")
        XCTAssertNil(BankAmount.take("20,00", from: &written))
        XCTAssertNil(BankAmount.take("several", from: &written))
        XCTAssertNil(BankAmount.take("4", from: &written))
        XCTAssertEqual(BankAmount.take("45,99", from: &written)?.money, Money(amountMinor: 4599, currency: .pln))
        XCTAssertNil(BankAmount.take("45,99", from: &written))
    }

    func testAnAmountWithoutItsFractionMatchesOnlyIfItIsClear() {
        var one = BankAmount.written(in: "Płatność 45,99 PLN w ZABKA")
        XCTAssertEqual(BankAmount.take("45", from: &one)?.money, Money(amountMinor: 4599, currency: .pln))
        var two = BankAmount.written(in: "Płatność 45,99 PLN w ZABKA. Płatność 45,10 PLN w LIDL")
        XCTAssertNil(BankAmount.take("45", from: &two))
    }

    func testOnlyTheOpeningOfTheSentenceLabelsIncome() {
        XCTAssertEqual(BankAmount.written(in: "mBank: Zwrot 59,99 PLN od ZALANDO").map(\.isLabelledIncome), [true])
        XCTAssertEqual(BankAmount.written(in: "Зачисление 1 500,00 PLN").map(\.isLabelledIncome), [true])
        XCTAssertEqual(BankAmount.written(in: "Przelew 80,00 PLN do PIOTR, tytuł: zwrot").map(\.isLabelledIncome), [false])
        XCTAssertEqual(BankAmount.written(in: "Zwrot 5,00 PLN. Płatność 9,00 PLN").map(\.isLabelledIncome), [true, false])
    }
}

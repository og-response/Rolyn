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
        XCTAssertEqual(BankAmount.written(in: "mBank: Zwrot 59,99 PLN od ZALANDO").map(\.isIncome), [true])
        XCTAssertEqual(BankAmount.written(in: "Зачисление 1 500,00 PLN").map(\.isIncome), [true])
        XCTAssertEqual(BankAmount.written(in: "Przelew 80,00 PLN do PIOTR, tytuł: zwrot").map(\.isIncome), [nil])
        XCTAssertEqual(BankAmount.written(in: "Zwrot 5,00 PLN. Płatność 9,00 PLN").map(\.isIncome), [true, nil])
    }

    func testATimeOrACardNumberDoesNotJoinTheAmount() {
        XCTAssertEqual(amounts("Platnosc 14:32 120,00 PLN w KSIEGARNIA LUNA"), ["120 PLN"])
        XCTAssertEqual(amounts("Karta *34 150,00 PLN KSIEGARNIA LUNA"), ["150 PLN"])
        XCTAssertEqual(amounts("2026-12-29 250,00 PLN przelew"), ["250 PLN"])
        XCTAssertEqual(amounts("Kwota:45,99PLN KINO LUNA"), ["45.99 PLN"])
    }

    func testASignOrACurrencyAroundTheAmountIsIgnored() {
        for amount in ["-24,50", "−24,50", "+24,50", "24,50 PLN", "zł24.50"] {
            var written = BankAmount.written(in: "Karta *1234: -24,50 PLN, KSIEGARNIA LUNA")
            XCTAssertEqual(BankAmount.take(amount, from: &written)?.money, Money(amountMinor: 2450, currency: .pln), amount)
        }
        XCTAssertEqual(amounts("PLN -24,50"), ["24.5 PLN"])
    }

    func testOnlyUSDollarsAreReadFromADollarSign() {
        XCTAssertEqual(amounts("Purchase of US$23.75 at GREEN GROCER"), ["23.75 USD"])
        XCTAssertEqual(amounts("Purchase of $23.75 at GREEN GROCER"), ["23.75 USD"])
        XCTAssertEqual(amounts("Purchase of CA$23.75 at GREEN GROCER"), [])
    }

    func testAnAmountBetweenTwoCurrenciesTakesItsOwn() {
        XCTAssertEqual(amounts("Kwota 10,00 EUR 43,21 PLN w CORNER CAFE"), ["10 EUR", "43.21 PLN"])
        XCTAssertEqual(amounts("Charged EUR 12.50 USD 13.80"), ["12.5 EUR", "13.8 USD"])
        XCTAssertEqual(amounts("We charged all 20 EUR at CORNER CAFE"), ["20 EUR"])
        var card = BankAmount.written(in: "Card 4321 EUR 12.50 at CORNER CAFE")
        XCTAssertEqual(BankAmount.take("12.50", from: &card)?.money, Money(amountMinor: 1250, currency: .eur))
    }

    func testAnAmountNextToAnotherCurrencyIsItsConversion() {
        XCTAssertEqual(BankAmount.written(in: "Zaplacono 10,00 EUR (43,21 PLN) w CORNER CAFE").map(\.converted),
                       [Money(amountMinor: 4321, currency: .pln), Money(amountMinor: 1000, currency: .eur)])
        XCTAssertEqual(BankAmount.written(in: "Platnosc 10,00 EUR w KINO, 43,21 PLN w KIOSK").map(\.converted), [nil, nil])
    }

    func testTheDirectionComesFromTheSentence() {
        let expected: [(String, [Bool?])] = [
            ("Zwrot pozyczki 200,00 PLN do ANNA NOWAK", [false]),
            ("Zwrot pozyczki 200,00 PLN od ANNA NOWAK", [true]),
            ("Zwrot pozyczki 200,00 PLN", [nil]),
            ("Zwrot 59,99 PLN od KSIEGARNIA LUNA, prowizja 2,00 PLN", [true, nil]),
            ("Refund of EUR 35.00 to your card", [true]),
            ("Konto osobiste: +2 500,00 PLN od JAN KOWALSKI", [true]),
            ("Wyplata 100,00 PLN (+5,00 PLN prowizji)", [nil, nil]),
            ("Platnosc BLIK 45,99 PLN w KINO LUNA zostala zwrocona", [true]),
            ("Your payment of EUR 14.00 to GYMCLUB was refunded", [true]),
            ("Your payment of EUR 14.00 to GYMCLUB was not refunded", [nil]),
        ]
        for (text, direction) in expected {
            XCTAssertEqual(BankAmount.written(in: text).map(\.isIncome), direction, text)
        }
    }
}

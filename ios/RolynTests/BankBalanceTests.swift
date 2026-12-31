import XCTest
@testable import Rolyn

final class BankBalanceTests: XCTestCase {
    private let payment = "Platnosc BLIK 45,99 PLN w ZABKA Z1234 Warszawa"

    func testBalanceAfterThePaymentIsRemovedAndThePaymentSurvives() {
        let sms = "mBank: \(payment). Dostepne 1 204,10 PLN"
        let cleaned = BankBalance.removed(from: sms)
        XCTAssertFalse(cleaned.contains("1 204,10"))
        XCTAssertTrue(cleaned.contains("45,99 PLN"))
        XCTAssertTrue(cleaned.contains("ZABKA"))
    }

    func testBalanceEqualToThePaymentKeepsThePayment() {
        let cleaned = BankBalance.removed(from: "Platnosc BLIK 45,99 PLN w ZABKA. Dostepne 45,99 PLN")
        XCTAssertEqual(cleaned.components(separatedBy: "45,99").count - 1, 1)
        XCTAssertTrue(cleaned.hasPrefix("Platnosc BLIK 45,99 PLN"))
    }

    func testEveryBalanceWordRemovesItsAmount() {
        let words = ["Dostępne", "dostepne", "Dostepne srodki", "Dostępne środki", "Saldo", "Available",
                     "Balance", "Остаток", "Баланс", "Доступно", "Залишок"]
        for word in words {
            let cleaned = BankBalance.removed(from: "\(payment)\n\(word): 1 204,10 PLN")
            XCTAssertFalse(cleaned.contains("1 204,10"), word)
            XCTAssertTrue(cleaned.contains("45,99 PLN"), word)
        }
    }

    func testOptionalWordsColonAndCurrencyBetweenTheWordAndTheAmountAreRemoved() {
        XCTAssertEqual(BankBalance.removed(from: "Saldo po operacji: 10,00 PLN").trimmingCharacters(in: .whitespaces),
                       "Saldo po operacji:")
        XCTAssertFalse(BankBalance.removed(from: "Saldo po operacji: 10,00 PLN").contains("10,00"))
        XCTAssertFalse(BankBalance.removed(from: "Available balance 10 PLN").contains("10 PLN"))
        XCTAssertFalse(BankBalance.removed(from: "Balance: 10 PLN").contains("10"))
    }

    func testShortBalanceWordsGroupsAndSignsAreRemoved() {
        for balance in ["dost. 2 300,50 PLN", "Dost. sr. 1 204,10 PLN", "Avail. bal. US$1,250.75", "Bal. EUR 1,250.75", "Дост. 3 200,00 грн",
                        "Saldo: -120,00 PLN", "Saldo: PLN -120,00", "Saldo rachunku po operacji: 1 204,10 PLN", "Saldo rach. 7788: 1 204,10 PLN",
                        "Balance after this payment: £310.22", "Zustatek 5 020,10 Kč", "Pozostalo 512,30 PLN", "Left: EUR 210.00"] {
            let cleaned = BankBalance.removed(from: "\(payment); \(balance)")
            XCTAssertEqual(BankAmount.written(in: cleaned).map(\.money.amountMinor), [4599], balance)
        }
        for text in ["Saldo niedostepne. Platnosc 45,99 PLN", "Dostawa 45,99 PLN w KIOSK"] {
            XCTAssertEqual(BankBalance.removed(from: text), text)
        }
    }

    func testAmountBeforeTheWordIsRemovedWhenItIsTheOnlyAmountInTheSentence() {
        XCTAssertFalse(BankBalance.removed(from: "10,00 PLN saldo").contains("10,00"))
        XCTAssertTrue(BankBalance.removed(from: "10,00 PLN saldo").contains("saldo"))
    }

    func testAmountBeforeTheWordSurvivesWhenThePaymentIsInTheSameSentence() {
        let cleaned = BankBalance.removed(from: "Platnosc 45,99 PLN saldo 1 204,10 PLN")
        XCTAssertTrue(cleaned.contains("45,99 PLN"))
        XCTAssertFalse(cleaned.contains("1 204,10"))
    }

    func testBalanceInAnEarlierLineIsRemovedAndLaterPaymentSurvives() {
        let cleaned = BankBalance.removed(from: "Saldo 1 204,10 PLN\n\(payment)")
        XCTAssertFalse(cleaned.contains("1 204,10"))
        XCTAssertTrue(cleaned.contains("45,99 PLN"))
    }

    func testTextWithoutABalanceIsUnchanged() {
        XCTAssertEqual(BankBalance.removed(from: payment), payment)
        XCTAssertEqual(BankBalance.removed(from: "Zapłacono 12,50 zł w Biedronka"), "Zapłacono 12,50 zł w Biedronka")
    }

    func testNewBalanceShopIsNotABalance() {
        let text = "Payment at New Balance 399,00 PLN"
        XCTAssertEqual(BankBalance.removed(from: text), text)
    }

    func testShopNamesMatchAcrossDiacriticsAndPunctuation() {
        XCTAssertFalse(MerchantWords.significant(in: "Żabka").isDisjoint(with: MerchantWords.significant(in: "ZABKA*WAW")))
    }
}

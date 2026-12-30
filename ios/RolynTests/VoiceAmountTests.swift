import XCTest
@testable import Rolyn

final class VoiceAmountTests: XCTestCase {
    func testDictatedAmountsAreSavedAsSpoken() {
        for (heard, minor) in [
            ("Kawa 12 50", 1_250), ("Apteka 47 99", 4_799), ("Biedronka 87 30", 8_730),
            ("Bilet cztery 40", 440), ("Parking siedem 50", 750), ("Woda dwa 99", 299),
            ("Kawa 12,50 zł", 1_250), ("Obiad 35 zł", 3_500), ("Czynsz 2500", 250_000),
            ("Кава 12 50", 1_250), ("Квиток 4 40", 440), ("Кава 12 злотих 50 гроші", 1_250),
            ("Машина 20 1000 злотих", 2_000_000), ("Зарплата 8 1000 500 злотих", 850_000),
            ("Ремонт 15 1000 300 злотих", 1_530_000), ("Квартира 300 1000 злотих", 30_000_000),
            ("Меблі 3 1000 90 злотих", 309_000), ("Кава 12 злотих 5 грошів", 1_205),
            ("Kawa 12 50.", 1_250), ("Tel. 55 zł", 5_500),
            ("Laptop 4 000 zł", 400_000), ("Remont 15 300 zł", 1_530_000), ("Mieszkanie 300 000 zł", 30_000_000),
        ] {
            guard case let .expense(expense) = OlynRequest.parse(SpokenAmount.normalized(heard)) else {
                XCTFail(heard)
                continue
            }
            XCTAssertEqual(expense.money, Money(amountMinor: minor, currency: .pln), heard)
        }
    }

    func testAmountWithoutATitleIsNotSaved() {
        for heard in ["12 50", "Cztery 40", "2 3090 злотих"] {
            XCTAssertFalse(OlynRequest.parse(SpokenAmount.normalized(heard)).savesOperations, heard)
        }
    }

    func testOtherPhrasesStayAsHeard() {
        for text in [
            "Kawa razy dwa 40 zł", "Kawa 12 zł, obiad 35 zł", "Кава 1000 злотих", "Оренда 2400 злотих",
            "Ile wydałem w tym miesiącu?", "Скільки я витратив за 3 місяці?", "Coffee, $12.50.", "Kawa 1250",
        ] {
            XCTAssertEqual(SpokenAmount.normalized(text), text)
        }
    }
}

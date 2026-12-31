import XCTest
@testable import Rolyn

@available(iOS 27.0, *)
@MainActor
final class BankMessageIntentTests: XCTestCase {
    private var saved: [OlynRequest.Expense] = []

    private var reader: BankNotificationReader {
        BankNotificationReader(extract: BankNotificationReader.onDevice, save: { [unowned self] operation in
            saved.append(operation)
            return OlynExpenseReceipt(id: UUID(), title: operation.title, money: operation.money, accountName: "Test",
                                      categoryName: nil, categoryIcon: "receipt", categoryColor: 0, isIncome: operation.isIncome)
        })
    }

    func testEmptyTextIsRejected() async {
        do {
            _ = try await BankMessageRecorder().record(" \n ")
            XCTFail("expected empty")
        } catch {
            XCTAssertEqual(error as? BankMessageRecorder.Failure, .empty)
        }
    }

    func testWithoutAnyModelNothingIsRecorded() async {
        do {
            _ = try await BankMessageRecorder().record("Płatność BLIK 45,99 PLN")
            XCTFail("expected noModel")
        } catch {
            XCTAssertEqual(error as? BankMessageRecorder.Failure, .noModel)
        }
    }

    func testAppleModelRecordsPaymentsFromBankMessages() async throws {
        try LiveAppleModel.require()
        let messages: [(String, [Int], Bool)] = [
            ("mBank: Platnosc BLIK 45,99 PLN w ZABKA Z1234 Warszawa. Dostepne 1 204,10 PLN", [4599], false),
            ("Transakcja karta *1234 na kwote 32,40 zl w LIDL KRAKOW. Saldo: 820,15 zl", [3240], false),
            ("Potwierdzenie platnosci BLIK: 67,00 PLN, odbiorca KINO MURANOW.", [6700], false),
            ("Platnosc karta 12,30 PLN w COSTA COFFEE. Platnosc karta 58,90 PLN w ROSSMANN.", [1230, 5890], false),
            ("Wplyw na konto: 2 500,00 PLN od JAN KOWALSKI. Tytul: zwrot. Saldo 3 100,00 PLN", [250_000], true),
            ("Transakcja karta 25,00 USD w BOOK HOUSE. Kwota po przewalutowaniu 98,40 PLN.", [2500], false),
            ("Zwrot pozyczki 200,00 PLN do ANNA NOWAK zrealizowany.", [20_000], false),
            ("Zaplacono 320,00 PLN w STREAMIO. Kolejna rata zostanie pobrana 5 lutego.", [32_000], false),
            ("Platnosc 14:32 120,00 PLN w KSIEGARNIA LUNA.", [12_000], false),
            ("Karta *1234: -24,50 PLN, KSIEGARNIA LUNA", [2450], false),
            ("Purchase of US$23.75 at GREEN GROCER on card 9876.", [2375], false),
            ("Konto osobiste: +2 500,00 PLN od JAN KOWALSKI", [250_000], true),
            ("Platnosc BLIK 45,99 PLN w KINO LUNA zostala zwrocona.", [4599], true),
            ("Pobrano oplate 12,00 PLN za prowadzenie rachunku.", [1200], false),
            ("Nr 12 150,00 PLN KSIEGARNIA LUNA platnosc karta.", [15_000], false),
            ("Зарахування +1 200,00 грн від ОЛЕНА К.", [120_000], true),
            ("Autoryzacja: 129,00 PLN; KINO LUNA; dost. 2 300,50 PLN", [12_900], false),
        ]
        for (text, amounts, isIncome) in messages {
            saved = []
            _ = try await BankMessageRecorder(onDevice: reader).record(text)
            XCTAssertEqual(saved.map(\.money.amountMinor), amounts, text)
            XCTAssertEqual(Set(saved.map(\.isIncome)), [isIncome], text)
        }
    }

    func testAppleModelRecordsNothingFromCodesAndReminders() async throws {
        try LiveAppleModel.require()
        for text in ["Kod SMS 482913 do potwierdzenia platnosci 45,99 PLN w ZABKA. Nie podawaj go nikomu.",
                     "Transakcja odrzucona: 45,99 PLN w ZABKA. Brak srodkow.",
                     "Przypomnienie: rata 320,00 PLN zostanie pobrana 5 stycznia.", "Saldo na koncie: 1 204,10 PLN."] {
            _ = try await BankMessageRecorder(onDevice: reader).record(text)
            XCTAssertTrue(saved.isEmpty, text)
        }
    }
}

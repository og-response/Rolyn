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

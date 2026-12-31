import XCTest
@testable import Rolyn

@MainActor
final class BankNotificationReaderTests: XCTestCase {
    private let mbank = BankNotificationReader.text(title: "Nowa operacja kartą", subtitle: " ",
                                                    body: "24,50 PLN w BOLT.EU/O/1234567890 WARSAW\n")
    private var saved: [OlynRequest.Expense] = []

    private func reader(_ extract: @escaping (String) async throws -> [BankNotificationOperation]) -> BankNotificationReader {
        BankNotificationReader(extract: extract, save: { [unowned self] operation in
            saved.append(operation)
            return OlynExpenseReceipt(id: UUID(), title: operation.title, money: operation.money, accountName: "Test",
                                      categoryName: nil, categoryIcon: "receipt", categoryColor: 0, isIncome: operation.isIncome)
        })
    }

    func testNotificationTextKeepsEveryFilledLine() {
        XCTAssertEqual(mbank, "Nowa operacja kartą\n24,50 PLN w BOLT.EU/O/1234567890 WARSAW")
    }

    func testCardPaymentIsSavedAsExpense() async throws {
        let reply = try await reader { _ in
            [BankNotificationOperation(isOperation: true, amount: "24,50", merchant: "Bolt", isIncome: false)]
        }.record(mbank)
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved.first?.money.decimalValue, Decimal(string: "24.5"))
        XCTAssertEqual(saved.first?.money.currency.code, "PLN")
        XCTAssertEqual(saved.first?.isIncome, false)
        XCTAssertEqual(reply, "Saved 24.5 PLN · Bolt")
    }

    func testCodesAndAdsSaveNothing() async throws {
        let reply = try await reader { _ in
            [BankNotificationOperation(isOperation: false, amount: "", merchant: "", isIncome: false)]
        }.record("Nowa oferta\nKredyt gotówkowy do 50 000 zł. Sprawdź!")
        XCTAssertTrue(saved.isEmpty)
        XCTAssertEqual(reply, "Not a payment. Nothing saved.")
    }

    func testANumberWithoutCurrencyIsNeverSavedEvenIfTheModelCallsItAPayment() async throws {
        let reply = try await reader { _ in
            [BankNotificationOperation(isOperation: true, amount: "482 913", merchant: "", isIncome: false)]
        }.record("Twój numer klienta to 482 913.")
        XCTAssertTrue(saved.isEmpty)
        XCTAssertEqual(reply, "No amount with a currency in this message. Nothing saved.")
    }

    func testConfirmationRequestsAndDeclinesNeverReachTheModel() async throws {
        for text in ["Potwierdź transakcję\nPotwierdź płatność 24,50 PLN w BOLT.EU w aplikacji mBank.",
                     "Transakcja odrzucona\n24,50 PLN w BOLT.EU", "Confirm payment of EUR 12.50 at Lidl"] {
            let reply = try await reader { _ in XCTFail("model must not run"); throw CancellationError() }.record(text)
            XCTAssertEqual(reply, "Not a payment yet. Nothing saved.")
        }
        XCTAssertTrue(saved.isEmpty)
        XCTAssertFalse(BankNotificationReader.isNotYetAPayment(mbank))
    }

    func testAConfirmedPaymentIsNotMistakenForARequestToConfirm() {
        for text in ["Potwierdzenie płatności BLIK: 67,00 PLN, KINO", "Transaction approved: USD 18.20 at BLUE CAFE",
                     "Payment of EUR 12.50 at Lidl confirmed"] {
            XCTAssertFalse(BankNotificationReader.isNotYetAPayment(text), text)
        }
        for text in ["Kod SMS 482913 do potwierdzenia płatności 45,99 PLN w ZABKA", "Your one-time code is 482913 for EUR 12.50 at Lidl",
                     "Twój kod BLIK to 482 913", "Подтвердите оплату 24,50 PLN",
                     "Jutro pobierzemy 43,00 PLN za STREAMIO", "Rata 320,00 PLN zostanie pobrana 5 stycznia",
                     "EUR 12.50 will be charged on 5 January"] {
            XCTAssertTrue(BankNotificationReader.isNotYetAPayment(text), text)
        }
    }

    func testEveryPaymentInOneMessageIsSavedOnce() async throws {
        let reply = try await reader { _ in
            [BankNotificationOperation(isOperation: true, amount: "12,30", merchant: "Costa", isIncome: false),
             BankNotificationOperation(isOperation: true, amount: "58,90", merchant: "Rossmann", isIncome: false),
             BankNotificationOperation(isOperation: true, amount: "58,90", merchant: "Rossmann", isIncome: false)]
        }.record("Płatność 12,30 PLN w COSTA. Płatność 58,90 PLN w ROSSMANN.")
        XCTAssertEqual(saved.map(\.money.amountMinor), [1230, 5890])
        XCTAssertEqual(reply, "Saved 12.3 PLN · Costa\nSaved 58.9 PLN · Rossmann")
    }

    func testAFailureAfterASavedPaymentNamesTheOneThatIsMissing() async throws {
        var calls = 0
        let reply = try await BankNotificationReader(
            extract: { _ in
                [BankNotificationOperation(isOperation: true, amount: "12,30", merchant: "Costa", isIncome: false),
                 BankNotificationOperation(isOperation: true, amount: "20,00", merchant: "Lidl", isIncome: false)]
            },
            save: { expense in
                calls += 1
                guard calls == 1 else { throw OlynExpenseError.noAccount("EUR") }
                return OlynExpenseReceipt(id: UUID(), title: expense.title, money: expense.money, accountName: "Test",
                                          categoryName: nil, categoryIcon: "receipt", categoryColor: 0, isIncome: false)
            }
        ).record("Płatność 12,30 PLN w COSTA. Płatność 20,00 EUR w LIDL.")
        XCTAssertTrue(reply.hasPrefix("Saved 12.3 PLN · Costa\nNot saved: 20 EUR · Lidl. "), reply)
    }

    func testARefundIsIncomeEvenIfTheModelMissesIt() async throws {
        _ = try await reader { _ in
            [BankNotificationOperation(isOperation: true, amount: "59,99", merchant: "Zalando", isIncome: false)]
        }.record("Zwrot 59,99 PLN na kartę *4321 od ZALANDO.")
        XCTAssertEqual(saved.map(\.isIncome), [true])
    }

    func testUnreadableAmountSavesNothing() async throws {
        _ = try await reader { _ in
            [BankNotificationOperation(isOperation: true, amount: "several", merchant: "Bolt", isIncome: false)]
        }.record(mbank)
        XCTAssertTrue(saved.isEmpty)
    }

    func testAPaymentAlreadySavedRepliesWithoutFailing() async throws {
        let reply = try await BankNotificationReader(
            extract: { _ in [BankNotificationOperation(isOperation: true, amount: "24,50", merchant: "Bolt", isIncome: false)] },
            save: { _ in throw BankCapture.Duplicate() }
        ).record(mbank)
        XCTAssertEqual(reply, "Already saved: 24.5 PLN · Bolt")
    }

    func testEmptyNotificationIsRejected() async {
        do {
            _ = try await reader { _ in XCTFail("model must not run"); throw CancellationError() }.record("")
            XCTFail("expected empty")
        } catch {
            XCTAssertEqual(error as? BankNotificationReader.Failure, .empty)
        }
    }

    func testAppleIntelligenceReadsACardNotification() async throws {
        try LiveAppleModel.require()
        _ = try await reader(BankNotificationReader.onDevice).record(mbank)
        XCTAssertEqual(saved.map(\.money), [Money(amountMinor: 2450, currency: .pln)])
        XCTAssertEqual(saved.first?.isIncome, false)
    }

    func testAppleIntelligenceSavesNothingFromABlikCode() async throws {
        try LiveAppleModel.require()
        let code = "Kod BLIK\nTwój kod BLIK to 482 913. Ważny 2 minuty."
        _ = try await reader(BankNotificationReader.onDevice).record(code)
        XCTAssertTrue(saved.isEmpty)
    }

    func testAppleIntelligenceSavesAnIncomingTransferAsIncome() async throws {
        try LiveAppleModel.require()
        let text = "Nowy przelew przychodzący\nWpływ 2 500,00 PLN od JAN KOWALSKI, tytuł: zwrot"
        _ = try await reader(BankNotificationReader.onDevice).record(text)
        XCTAssertEqual(saved.first?.isIncome, true)
        XCTAssertEqual(saved.first?.money, Money(amountMinor: 250000, currency: .pln))
    }

    func testAppleIntelligenceSavesNothingFromAConfirmationRequest() async throws {
        try LiveAppleModel.require()
        let text = "Potwierdź transakcję\nPotwierdź płatność 24,50 PLN w BOLT.EU w aplikacji mBank."
        _ = try await reader(BankNotificationReader.onDevice).record(text)
        XCTAssertTrue(saved.isEmpty)
    }

    func testBalanceNeverReachesTheModelOrTheLedger() async throws {
        let text = "Płatność BLIK 45,99 PLN w ZABKA\nDostępne 1 204,10 PLN"
        var seen: [String] = []
        let reply = try await reader { input in
            seen.append(input)
            return [BankNotificationOperation(isOperation: true, amount: "1 204,10", merchant: "Zabka", isIncome: false)]
        }.record(text)
        XCTAssertFalse(seen.joined().contains("1 204,10"))
        XCTAssertTrue(saved.isEmpty)
        XCTAssertEqual(reply, "No amount with a currency in this message. Nothing saved.")
    }

    func testPaymentNextToABalanceIsSavedWithoutTheBalance() async throws {
        let text = "Płatność BLIK 45,99 PLN w ZABKA\nDostępne 45,99 PLN"
        _ = try await reader { _ in
            [BankNotificationOperation(isOperation: true, amount: "45,99", merchant: "Zabka", isIncome: false)]
        }.record(text)
        XCTAssertEqual(saved.map { $0.money.decimalValue }, [Decimal(string: "45.99")!])
    }
}

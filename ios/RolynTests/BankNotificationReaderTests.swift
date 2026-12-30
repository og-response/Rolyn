import XCTest
@testable import Rolyn

@MainActor
final class BankNotificationReaderTests: XCTestCase {
    private let mbank = BankNotificationReader.text(title: "Nowa operacja kartą", subtitle: " ",
                                                    body: "24,50 PLN w BOLT.EU/O/1234567890 WARSAW\n")
    private var saved: [OlynRequest.Expense] = []

    private func reader(_ extract: @escaping (String) async throws -> BankNotificationOperation) -> BankNotificationReader {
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
            BankNotificationOperation(isOperation: true, amount: "24,50", currency: "PLN", merchant: "Bolt", isIncome: false)
        }.record(mbank)
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved.first?.money.decimalValue, Decimal(string: "24.5"))
        XCTAssertEqual(saved.first?.money.currency.code, "PLN")
        XCTAssertEqual(saved.first?.isIncome, false)
        XCTAssertEqual(reply, "Saved 24.5 PLN · Bolt")
    }

    func testCodesAndAdsSaveNothing() async throws {
        let reply = try await reader { _ in
            BankNotificationOperation(isOperation: false, amount: "", currency: "", merchant: "", isIncome: false)
        }.record("Nowa oferta\nKredyt gotówkowy do 50 000 zł. Sprawdź!")
        XCTAssertTrue(saved.isEmpty)
        XCTAssertEqual(reply, "Not a payment. Nothing saved.")
    }

    func testAmountMustBeWrittenWithACurrency() {
        XCTAssertNil(BankNotificationReader.money("482 913", writtenIn: "Kod BLIK\nTwój kod BLIK to 482 913. Ważny 2 minuty."))
        XCTAssertNil(BankNotificationReader.money("20,00", writtenIn: "24,50 PLN w BOLT.EU WARSAW"))
        XCTAssertEqual(BankNotificationReader.money("24,50", writtenIn: mbank), Money(amountMinor: 2450, currency: .pln))
        XCTAssertEqual(BankNotificationReader.money("1 204,10", writtenIn: "Wpływ 1 204,10 zł od JAN"), Money(amountMinor: 120410, currency: .pln))
        XCTAssertEqual(BankNotificationReader.money("12.50", writtenIn: "Card payment EUR 12.50 at Lidl"),
                       OlynRequest.currency("EUR").flatMap { Money(validating: Decimal(string: "12.5")!, currency: $0) })
    }

    func testANumberWithoutCurrencyIsNeverSavedEvenIfTheModelCallsItAPayment() async throws {
        let reply = try await reader { _ in
            BankNotificationOperation(isOperation: true, amount: "482 913", currency: "PLN", merchant: "", isIncome: false)
        }.record("Twój numer klienta to 482 913.")
        XCTAssertTrue(saved.isEmpty)
        XCTAssertEqual(reply, "No amount with a currency in this notification. Nothing saved.")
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

    func testUnreadableAmountSavesNothing() async throws {
        _ = try await reader { _ in
            BankNotificationOperation(isOperation: true, amount: "several", currency: "PLN", merchant: "Bolt", isIncome: false)
        }.record(mbank)
        XCTAssertTrue(saved.isEmpty)
    }

    func testAPaymentAlreadySavedRepliesWithoutFailing() async throws {
        let reply = try await BankNotificationReader(
            extract: { _ in BankNotificationOperation(isOperation: true, amount: "24,50", currency: "PLN", merchant: "Bolt", isIncome: false) },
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
        let operation = try await BankNotificationReader.onDevice(mbank)
        XCTAssertTrue(operation.isOperation)
        XCTAssertFalse(operation.isIncome)
        XCTAssertEqual(operation.currency, "PLN")
        _ = try await reader { _ in operation }.record(mbank)
        XCTAssertEqual(saved.first?.money.decimalValue, Decimal(string: "24.5"), "\(operation)")
    }

    func testAppleIntelligenceSavesNothingFromABlikCode() async throws {
        try LiveAppleModel.require()
        let code = "Kod BLIK\nTwój kod BLIK to 482 913. Ważny 2 minuty."
        let operation = try await BankNotificationReader.onDevice(code)
        _ = try await reader { _ in operation }.record(code)
        XCTAssertTrue(saved.isEmpty, "\(operation)")
    }

    func testAppleIntelligenceSavesAnIncomingTransferAsIncome() async throws {
        try LiveAppleModel.require()
        let text = "Nowy przelew przychodzący\nWpływ 2 500,00 PLN od JAN KOWALSKI, tytuł: zwrot"
        let operation = try await BankNotificationReader.onDevice(text)
        _ = try await reader { _ in operation }.record(text)
        XCTAssertEqual(saved.first?.isIncome, true, "\(operation)")
        XCTAssertEqual(saved.first?.money, Money(amountMinor: 250000, currency: .pln), "\(operation)")
    }

    func testAppleIntelligenceSavesNothingFromAConfirmationRequest() async throws {
        try LiveAppleModel.require()
        let text = "Potwierdź transakcję\nPotwierdź płatność 24,50 PLN w BOLT.EU w aplikacji mBank."
        let operation = try await BankNotificationReader.onDevice(text)
        _ = try await reader { _ in operation }.record(text)
        XCTAssertTrue(saved.isEmpty, "\(operation)")
    }

    func testBalanceNeverReachesTheModelOrTheLedger() async throws {
        let text = "Płatność BLIK 45,99 PLN w ZABKA\nDostępne 1 204,10 PLN"
        var seen: [String] = []
        let reply = try await reader { input in
            seen.append(input)
            return BankNotificationOperation(isOperation: true, amount: "1 204,10", currency: "PLN", merchant: "Zabka", isIncome: false)
        }.record(text)
        XCTAssertFalse(seen.joined().contains("1 204,10"))
        XCTAssertTrue(saved.isEmpty)
        XCTAssertEqual(reply, "No amount with a currency in this notification. Nothing saved.")
    }

    func testPaymentNextToABalanceIsSavedWithoutTheBalance() async throws {
        let text = "Płatność BLIK 45,99 PLN w ZABKA\nDostępne 45,99 PLN"
        _ = try await reader { _ in
            BankNotificationOperation(isOperation: true, amount: "45,99", currency: "PLN", merchant: "Zabka", isIncome: false)
        }.record(text)
        XCTAssertEqual(saved.map { $0.money.decimalValue }, [Decimal(string: "45.99")!])
    }
}

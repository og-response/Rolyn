import XCTest
@testable import Rolyn

@available(iOS 27.0, *)
@MainActor
final class BankMessageIntentTests: XCTestCase {
    private var saved: [OlynRequest.Expense] = []

    private func assistant(_ engine: OlynAssistant.Engine) -> OlynAssistant {
        OlynAssistant(engine: engine, save: { [unowned self] operation in
            saved.append(operation)
            return OlynExpenseReceipt(id: UUID(), title: operation.title, money: operation.money, accountName: "Test",
                                      categoryName: nil, categoryIcon: "receipt", categoryColor: 0, isIncome: operation.isIncome)
        }, loadContext: { _ in throw CancellationError() })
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

    func testAppleModelRecordsTheBlikPaymentFromAnSms() async throws {
        try LiveAppleModel.require()
        let sms = "mBank: Platnosc BLIK 45,99 PLN w ZABKA Z1234 Warszawa. Dostepne 1 204,10 PLN"
        _ = try await BankMessageRecorder(onDevice: assistant(.onDevice)).record(sms)
        XCTAssertEqual(saved.count, 1, "\(saved)")
        XCTAssertEqual(saved.first?.money.decimalValue, Decimal(string: "45.99"))
        XCTAssertEqual(saved.first?.isIncome, false)
    }
}

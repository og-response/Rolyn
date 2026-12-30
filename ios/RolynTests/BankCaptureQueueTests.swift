import XCTest
@testable import Rolyn

@MainActor
final class BankCaptureQueueTests: XCTestCase {
    private struct StoreLocked: Error {}
    private let expense = OlynRequest.Expense(money: Money(amountMinor: 2450, currency: .pln), title: "Bolt")

    private func ledger() throws -> ApplePayCaptureLedger {
        let suite = "BankCaptureQueueTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return ApplePayCaptureLedger(defaults: defaults)
    }

    private func claimsTap(_ ledger: ApplePayCaptureLedger) -> Bool {
        ledger.claim(amount: Decimal(string: "24.5")!, merchant: "Bolt", source: .transaction, currencyCode: "PLN") != nil
    }

    func testUnsavablePaymentIsQueuedAndApplePayDoesNotSaveItAgain() async throws {
        let ledger = try ledger()
        var queued: [OlynRequest.Expense] = []
        do {
            _ = try await BankCapture(ledger: ledger, enqueue: { expense, _ in queued.append(expense) })
                .save(expense) { _ in throw StoreLocked() }
            XCTFail("expected queued")
        } catch is BankCapture.Queued {}
        XCTAssertEqual(queued, [expense])
        XCTAssertFalse(claimsTap(ledger))
    }

    func testFailedQueueReleasesTheClaim() async throws {
        let ledger = try ledger()
        do {
            _ = try await BankCapture(ledger: ledger, enqueue: { _, _ in throw StoreLocked() })
                .save(expense) { _ in throw StoreLocked() }
            XCTFail("expected failure")
        } catch is StoreLocked {}
        XCTAssertTrue(claimsTap(ledger))
    }

    func testMissingAccountIsReportedNotQueued() async throws {
        let ledger = try ledger()
        var queued = 0
        do {
            _ = try await BankCapture(ledger: ledger, enqueue: { _, _ in queued += 1 })
                .save(expense) { _ in throw OlynExpenseError.noAccount("PLN") }
            XCTFail("expected failure")
        } catch is OlynExpenseError {}
        XCTAssertEqual(queued, 0)
        XCTAssertTrue(claimsTap(ledger))
    }

    func testIncomeIsNotQueuedBecauseTheQueueSavesExpenses() async throws {
        let ledger = try ledger()
        var income = expense
        income.isIncome = true
        var queued = 0
        do {
            _ = try await BankCapture(ledger: ledger, enqueue: { _, _ in queued += 1 })
                .save(income) { _ in throw StoreLocked() }
            XCTFail("expected failure")
        } catch is StoreLocked {}
        XCTAssertEqual(queued, 0)
    }

    func testPastPaymentKeepsItsDayInTheQueue() async throws {
        var past = expense
        past.daysAgo = 2
        var date: Date?
        do {
            _ = try await BankCapture(ledger: try ledger(), enqueue: { _, received in date = received })
                .save(past) { _ in throw StoreLocked() }
            XCTFail("expected queued")
        } catch is BankCapture.Queued {}
        let expected = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -2, to: Date()))
        XCTAssertTrue(Calendar.current.isDate(try XCTUnwrap(date), inSameDayAs: expected))
    }

    func testReaderSaysThePaymentIsWaiting() async throws {
        let reader = BankNotificationReader(
            extract: { _ in BankNotificationOperation(isOperation: true, amount: "24,50", currency: "PLN", merchant: "Bolt", isIncome: false) },
            save: { _ in throw BankCapture.Queued() })
        let reply = try await reader.record("24,50 PLN w BOLT.EU")
        XCTAssertEqual(reply, "Received 24.5 PLN · Bolt. It is saved when Rolyn opens.")
    }

    func testCurrencyTheBankDidNotStateStillMatchesApplePay() async throws {
        let ledger = try ledger()
        XCTAssertNotNil(ledger.claim(amount: Decimal(string: "24.5")!, merchant: "Bolt", source: .transaction, currencyCode: "EUR"))
        var unstated = expense
        unstated.currencyGiven = false
        do {
            _ = try await BankCapture(ledger: ledger).save(unstated) { _ in throw StoreLocked() }
            XCTFail("expected duplicate")
        } catch is BankCapture.Duplicate {}
    }
}

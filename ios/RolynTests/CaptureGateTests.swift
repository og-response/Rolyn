import XCTest
@testable import Rolyn

@MainActor
final class CaptureGateTests: XCTestCase {
    private struct Failure: Error {}

    private final class Events {
        var values: [String] = []
    }

    func testReportsRunOneAtATimeInArrivalOrder() async throws {
        let events = Events()
        let first = Task {
            try await CaptureGate.run {
                events.values.append("A")
                for _ in 0..<5 { await Task.yield() }
                events.values.append("A end")
            }
        }
        while events.values.isEmpty { await Task.yield() }
        let second = Task {
            try await CaptureGate.run {
                events.values.append("B")
                events.values.append("B end")
            }
        }
        await Task.yield()
        let third = Task {
            try await CaptureGate.run {
                events.values.append("C")
                events.values.append("C end")
            }
        }
        try await first.value
        try await second.value
        try await third.value
        XCTAssertEqual(events.values, ["A", "A end", "B", "B end", "C", "C end"])
    }

    func testAFailingReportReleasesTheGate() async throws {
        do {
            _ = try await CaptureGate.run { () async throws -> Int in throw Failure() }
            XCTFail("expected the failure")
        } catch is Failure {
        }
        let value = try await CaptureGate.run { 7 }
        XCTAssertEqual(value, 7)
    }

    func testACancelledWaiterStillRunsAndDoesNotBlockLaterReports() async throws {
        var release: CheckedContinuation<Void, Never>?
        let holding = Task {
            try await CaptureGate.run {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    release = continuation
                }
            }
        }
        while release == nil { await Task.yield() }
        var cancelledBodyRan = false
        let cancelled = Task {
            try await CaptureGate.run { cancelledBodyRan = true }
        }
        await Task.yield()
        cancelled.cancel()
        let later = Task { try await CaptureGate.run { "later" } }
        await Task.yield()
        release?.resume()
        try await holding.value
        try await cancelled.value
        XCTAssertTrue(cancelledBodyRan)
        let laterValue = try await later.value
        XCTAssertEqual(laterValue, "later")
    }

    func testWaitingBankReportIsSavedWhenTheFirstSaveFails() async throws {
        let ledger = try isolatedLedger()
        let expense = try bankExpense()
        var firstResume: CheckedContinuation<OlynExpenseReceipt, Error>?
        let first = Task {
            try await BankCapture(ledger: ledger).save(expense) { _ in
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<OlynExpenseReceipt, Error>) in
                    firstResume = continuation
                }
            }
        }
        while firstResume == nil { await Task.yield() }

        var secondSaves = 0
        let second = Task {
            try await BankCapture(ledger: ledger, source: .bankMessage).save(expense) { expense in
                secondSaves += 1
                return Self.receipt(for: expense)
            }
        }
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(secondSaves, 0, "the second report waits while the first one saves")

        firstResume?.resume(throwing: Failure())
        do {
            _ = try await first.value
            XCTFail("expected the first failure")
        } catch is Failure {
        }
        let saved = try await second.value
        XCTAssertEqual(saved.title, "Bolt")
        XCTAssertEqual(secondSaves, 1)
    }

    func testWaitingBankReportIsADuplicateWhenTheFirstSaveSucceeds() async throws {
        let ledger = try isolatedLedger()
        let expense = try bankExpense()
        var firstResume: CheckedContinuation<OlynExpenseReceipt, Error>?
        let first = Task {
            try await BankCapture(ledger: ledger).save(expense) { _ in
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<OlynExpenseReceipt, Error>) in
                    firstResume = continuation
                }
            }
        }
        while firstResume == nil { await Task.yield() }

        var secondSaves = 0
        let second = Task {
            try await BankCapture(ledger: ledger, source: .bankMessage).save(expense) { expense in
                secondSaves += 1
                return Self.receipt(for: expense)
            }
        }
        for _ in 0..<20 { await Task.yield() }
        firstResume?.resume(returning: Self.receipt(for: expense))
        _ = try await first.value
        do {
            _ = try await second.value
            XCTFail("expected a duplicate")
        } catch {
            XCTAssertEqual(String(describing: error), "already saved")
        }
        XCTAssertEqual(secondSaves, 0)
    }

    private func isolatedLedger() throws -> ApplePayCaptureLedger {
        let suite = "CaptureGateTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return ApplePayCaptureLedger(defaults: defaults)
    }

    private func bankExpense() throws -> OlynRequest.Expense {
        let currency = try XCTUnwrap(OlynRequest.currency("PLN"))
        return OlynRequest.Expense(money: try XCTUnwrap(Money(validating: Decimal(string: "24.5")!, currency: currency)),
                                   title: "Bolt", isIncome: false)
    }

    private static func receipt(for expense: OlynRequest.Expense) -> OlynExpenseReceipt {
        OlynExpenseReceipt(id: UUID(), title: expense.title, money: expense.money, accountName: "Test",
                           categoryName: nil, categoryIcon: "receipt", categoryColor: 0, isIncome: expense.isIncome)
    }
}

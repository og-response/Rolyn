import XCTest
@testable import Rolyn

final class SummaryAggregatorTests: XCTestCase {

    private let accountId = UUID()
    private var calendar: Calendar { Calendar(identifier: .gregorian) }

    private func tx(_ kind: TransactionKind, minor: Int, date: Date = .init(timeIntervalSince1970: 1_753_000_000)) -> Transaction {
        Transaction(
            id: UUID(), money: Money(amountMinor: minor, currency: .pln), kind: kind,
            date: date, accountId: accountId, categoryId: nil, comment: "",
            needsReview: false, recurringRuleId: nil
        )
    }

    func testExpenseDelta() {
        let deltas = SummaryAggregator.deltas(for: tx(.expense, minor: 4_567), calendar: calendar)
        XCTAssertEqual(deltas.count, 1)
        XCTAssertEqual(deltas[0].expenseMinor, 4_567)
        XCTAssertEqual(deltas[0].incomeMinor, 0)
        XCTAssertEqual(deltas[0].day, calendar.startOfDay(for: .init(timeIntervalSince1970: 1_753_000_000)))
    }

    func testIncomeDelta() {
        let deltas = SummaryAggregator.deltas(for: tx(.income, minor: 1_000_000), calendar: calendar)
        XCTAssertEqual(deltas[0].incomeMinor, 1_000_000)
        XCTAssertEqual(deltas[0].expenseMinor, 0)
    }

    func testTransferProducesBalanceDeltasWithoutIncomeOrExpense() {
        let destination = UUID()
        let deltas = SummaryAggregator.deltas(
            for: tx(.transfer(toAccountId: destination), minor: 100), calendar: calendar
        )
        XCTAssertEqual(deltas.count, 2)
        XCTAssertEqual(deltas.first { $0.accountId == accountId }?.transferMinor, -100)
        XCTAssertEqual(deltas.first { $0.accountId == destination }?.transferMinor, 100)
        XCTAssertTrue(deltas.allSatisfy { $0.incomeMinor == 0 && $0.expenseMinor == 0 })
    }

    func testNegativeSignReverts() {
        let t = tx(.expense, minor: 300)
        let add = SummaryAggregator.deltas(for: t, sign: 1, calendar: calendar)
        let remove = SummaryAggregator.deltas(for: t, sign: -1, calendar: calendar)
        XCTAssertEqual(add[0].expenseMinor + remove[0].expenseMinor, 0)
    }

    func testAbsoluteAmountUsed() {
        let deltas = SummaryAggregator.deltas(for: tx(.expense, minor: -500), calendar: calendar)
        XCTAssertEqual(deltas[0].expenseMinor, 500)
    }

    func testBalanceEffect() {
        let other = UUID()
        XCTAssertEqual(SummaryAggregator.balanceEffect(of: tx(.expense, minor: 100), on: accountId), -100)
        XCTAssertEqual(SummaryAggregator.balanceEffect(of: tx(.income, minor: 100), on: accountId), 100)
        let transfer = tx(.transfer(toAccountId: other), minor: 100)
        XCTAssertEqual(SummaryAggregator.balanceEffect(of: transfer, on: accountId), -100)
        XCTAssertEqual(SummaryAggregator.balanceEffect(of: transfer, on: other), 100)
        XCTAssertEqual(SummaryAggregator.balanceEffect(of: transfer, on: UUID()), 0)
    }
}

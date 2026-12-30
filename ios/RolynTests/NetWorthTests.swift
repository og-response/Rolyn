import XCTest
@testable import Rolyn

final class NetWorthTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
    }

    private func account(_ name: String, _ currency: Currency = .pln) -> Account {
        Account(id: UUID(), name: name, iconAsset: "creditcard.fill", currency: currency,
                initialBalance: Money(amountMinor: 0, currency: currency), sortOrder: 0)
    }

    private func tx(_ minor: Int, _ kind: TransactionKind, _ account: Account, _ day: Date) -> Transaction {
        Transaction(id: UUID(), money: Money(amountMinor: minor, currency: account.currency), kind: kind, date: day,
                    accountId: account.id, categoryId: nil, comment: "", needsReview: false, recurringRuleId: nil)
    }

    func testNetWorthIsAccountsMinusLoanInOneCurrency() {
        let main = account("Main"), savings = account("Savings"), euro = account("Euro", .eur)
        let loan = Loan(balance: Money(amountMinor: 300_000, currency: .pln), annualRate: 7, payment: Money(amountMinor: 10_000, currency: .pln))
        let worth = NetWorth.make(accounts: [main, savings, euro],
                                  balances: [main.id: 120_000, savings.id: 500_000, euro.id: 99_999],
                                  transactions: [], loan: loan, currency: .pln, months: 1,
                                  now: date(2026, 11, 19), calendar: calendar)
        XCTAssertEqual(worth.assetsMinor, 620_000)
        XCTAssertEqual(worth.debtMinor, 300_000)
        XCTAssertEqual(worth.netMinor, 320_000)
        XCTAssertFalse(worth.holdings.contains { $0.name == "Euro" })
    }

    func testHistoryRewindsLaterOperationsMonthByMonth() {
        let main = account("Main")
        let operations = [
            tx(1_000_000, .income, main, date(2026, 10, 10)),
            tx(200_000, .expense, main, date(2026, 11, 5)),
        ]
        let worth = NetWorth.make(accounts: [main], balances: [main.id: 800_000], transactions: operations,
                                  loan: nil, currency: .pln, months: 3, now: date(2026, 11, 19), calendar: calendar)
        XCTAssertEqual(worth.history.map(\.netMinor), [0, 1_000_000, 800_000])
        XCTAssertEqual(worth.history.last?.date, date(2026, 11, 19))
    }
}

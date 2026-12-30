import XCTest
@testable import Rolyn

/// The report is several cycles folded at once; each section reads one field
/// of it, so each field is pinned here.
final class FinancialReportTests: XCTestCase {

    private let currency = Currency.pln
    private let account = UUID()
    private let groceries = Rolyn.Category(id: UUID(), name: "Groceries", icon: "cart", colorHex: 0x18A657)
    private let taxi = Rolyn.Category(id: UUID(), name: "Taxi", icon: "car", colorHex: 0x2E6FDB)
    private let loan = Rolyn.Category(id: UUID(), name: "Loan", icon: "building.columns", colorHex: 0x141A15)

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Warsaw") ?? .gmt
        return calendar
    }

    private func date(_ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: 12))!
    }

    /// Three salary cycles starting on the 17th: Aug–Sep, Sep–Oct, Oct–Nov.
    private var cycles: [ClosedRange<Date>] {
        [(8, 9), (9, 10), (10, 11)].map { start, end in
            calendar.date(from: DateComponents(year: 2026, month: start, day: 17))!
                ... calendar.date(from: DateComponents(year: 2026, month: end, day: 16, hour: 23, minute: 59))!
        }
    }

    private func tx(
        _ minor: Int, _ kind: TransactionKind = .expense, on day: Date, category: Rolyn.Category? = nil,
        merchant: String? = nil, rule: UUID? = nil, currency: Currency? = nil
    ) -> Transaction {
        Transaction(
            id: UUID(), money: Money(amountMinor: minor, currency: currency ?? self.currency),
            kind: kind, date: day, accountId: account, categoryId: category?.id,
            originalMerchantName: merchant, comment: "", needsReview: false, recurringRuleId: rule
        )
    }

    private func build(
        _ transactions: [Transaction], now: Date? = nil, rules: [RecurringRule] = [],
        balance: [BalancePoint] = []
    ) -> FinancialReport {
        FinancialReport.build(.init(
            cycles: cycles, transactions: transactions, categories: [groceries, taxi, loan],
            merchants: [], rules: rules, balancePoints: balance, currency: currency,
            now: now ?? date(11, 17)
        ))
    }

    func testCyclesSplitIncomeAndSpendingAndIgnoreTransfers() {
        let report = build([
            tx(1_000_00, .income, on: date(8, 20)),
            tx(300_00, on: date(8, 21), category: groceries),
            tx(500_00, .transfer(toAccountId: UUID()), on: date(8, 22)),
            tx(200_00, on: date(9, 20), category: taxi),
        ])

        XCTAssertEqual(report.cycles.map(\.incomeMinor), [1_000_00, 0, 0])
        XCTAssertEqual(report.cycles.map(\.expenseMinor), [300_00, 200_00, 0])
        XCTAssertEqual(report.cycles.map(\.operationCount), [2, 1, 0])
        XCTAssertEqual(report.totalNetMinor, 500_00)
    }

    func testForeignCurrencyIsCountedNotSummed() {
        let report = build([
            tx(100_00, on: date(8, 20), category: groceries),
            tx(50_00, on: date(8, 20), category: groceries, currency: .eur),
        ])

        XCTAssertEqual(report.totalExpenseMinor, 100_00)
        XCTAssertEqual(report.skippedForeignCount, 1)
    }

    func testCategoriesAreLargestFirstWithPerCycleAmounts() {
        let report = build([
            tx(100_00, on: date(8, 20), category: taxi),
            tx(400_00, on: date(9, 20), category: groceries),
            tx(50_00, on: date(10, 20), category: taxi),
            tx(20_00, on: date(10, 21)),
        ])

        XCTAssertEqual(report.categories.map(\.name), ["Groceries", "Taxi", "Uncategorized"])
        XCTAssertEqual(report.categories[1].perCycleMinor, [100_00, 0, 50_00])
        XCTAssertEqual(report.share(of: report.categories[0].totalMinor), 400.0 / 570.0, accuracy: 0.0001)
    }

    func testChangesSkipTheRunningCycle() {
        let transactions = [
            tx(100_00, on: date(8, 20), category: taxi),
            tx(300_00, on: date(9, 20), category: taxi),
            tx(900_00, on: date(10, 20), category: taxi),
        ]

        // Standing inside the third cycle: compare the first two.
        let running = build(transactions, now: date(11, 1))
        XCTAssertEqual(running.comparedCycles, FinancialReport.ComparedPair(previous: 0, latest: 1))
        XCTAssertEqual(running.biggestGrowth?.deltaMinor, 200_00)

        // All three finished: compare the last two.
        let closed = build(transactions, now: date(11, 17))
        XCTAssertEqual(closed.comparedCycles, FinancialReport.ComparedPair(previous: 1, latest: 2))
        XCTAssertEqual(closed.plan.map(\.latestMinor), [900_00])
        XCTAssertEqual(closed.planSavingMinor, 600_00)
    }

    func testNoComparisonWithOneFinishedCycle() {
        let report = build([tx(100_00, on: date(8, 20), category: taxi)], now: date(9, 20))
        XCTAssertNil(report.comparedCycles)
        XCTAssertTrue(report.changes.isEmpty)
        XCTAssertTrue(report.plan.isEmpty)
    }

    func testMerchantsRecurringAndLargestExpenses() {
        let rule = RecurringRule(
            id: UUID(), name: "Rent", money: Money(amountMinor: 3_800_00, currency: currency),
            kind: .expense, accountId: account, categoryId: loan.id, comment: "",
            schedule: .monthly(day: 20), nextFireDate: date(11, 20)
        )
        let report = build([
            tx(18_00, on: date(8, 20), category: groceries, merchant: "Żabka"),
            tx(22_00, on: date(9, 20), category: groceries, merchant: " Żabka "),
            tx(3_800_00, on: date(8, 25), category: loan, rule: rule.id),
            tx(3_800_00, on: date(9, 25), category: loan, rule: rule.id),
            tx(5_200_00, on: date(11, 5), category: groceries, merchant: "Laptop Store"),
        ], rules: [rule])

        let zabka = report.merchants.first { $0.name == "Żabka" }
        XCTAssertEqual(zabka?.count, 2)
        XCTAssertEqual(zabka?.averageMinor, 20_00)
        XCTAssertEqual(report.recurring.first?.perCycleMinor, [3_800_00, 3_800_00, 0])
        XCTAssertEqual(report.largestExpenses.first?.title, "Laptop Store")
        XCTAssertEqual(report.largestExpenses.first?.cycleIndex, 2)
    }

    func testBalanceFindsStartEndAndMinimum() {
        let points = [
            BalancePoint(day: date(8, 17), valueMinor: 700_00),
            BalancePoint(day: date(10, 16), valueMinor: 400_00),
            BalancePoint(day: date(11, 15), valueMinor: 1_500_00),
        ]
        let balance = build([], balance: points).balance

        XCTAssertEqual(balance?.start.valueMinor, 700_00)
        XCTAssertEqual(balance?.minimum.day, date(10, 16))
        XCTAssertEqual(balance?.end.valueMinor, 1_500_00)
        XCTAssertNil(build([]).balance)
    }
}

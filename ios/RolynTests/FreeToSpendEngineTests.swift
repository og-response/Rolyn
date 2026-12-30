import XCTest
@testable import Rolyn

final class FreeToSpendEngineTests: XCTestCase {
    private let account = UUID()
    private let savings = UUID()

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        return calendar
    }

    func testTheApprovedHomeFigures() {
        let plan = plan(balance: 1_500_00, rules: [
            salary(6_000_00, day: 28),
            expense(60_00, on: date(12, 18)),
            expense(40_00, on: date(12, 20)),
            expense(14_99, on: date(12, 22)),
            expense(150_00, on: date(12, 24)),
        ])

        XCTAssertEqual(plan.horizon, .payday)
        XCTAssertEqual(plan.end, date(12, 28))
        XCTAssertEqual(plan.daysLeft, 12)
        XCTAssertEqual(plan.reservedMinor, 264_99)
        XCTAssertEqual(plan.amountMinor, 1_235_01)
        XCTAssertEqual(plan.perDayMinor, 102_91)
        XCTAssertEqual(plan.nextPayment?.amountMinor, 60_00)
        XCTAssertEqual(plan.laterPaymentCount, 3)
    }

    func testThePathStartsAtTheBalanceAndEndsAtTheFreeAmount() {
        let plan = plan(balance: 1_000_00, rules: [
            salary(5_000_00, day: 20),
            expense(100_00, on: date(12, 18)),
        ])

        XCTAssertEqual(plan.path.first, BalancePoint(day: date(12, 16), valueMinor: 1_000_00))
        XCTAssertEqual(plan.path.last, BalancePoint(day: date(12, 20), valueMinor: 900_00))
        XCTAssertEqual(plan.path.map(\.valueMinor), [1_000_00, 1_000_00, 900_00, 900_00, 900_00])
    }

    func testAPaymentOnPaydayComesOutOfTheNextSalary() {
        let plan = plan(balance: 500_00, rules: [
            salary(5_000_00, day: 28),
            expense(200_00, on: date(12, 28)),
        ])

        XCTAssertEqual(plan.amountMinor, 500_00)
        XCTAssertEqual(plan.nextPayment?.date, date(12, 28))
        XCTAssertEqual(plan.laterPaymentCount, 0)
    }

    func testPaymentsAboveTheBalanceGoNegativeWithoutADailyFigure() {
        let plan = plan(balance: 100_00, rules: [
            salary(5_000_00, day: 28),
            expense(250_00, on: date(12, 20)),
        ])

        XCTAssertEqual(plan.amountMinor, -150_00)
        XCTAssertEqual(plan.perDayMinor, 0)
    }

    func testWithoutIncomeItRunsToTheEndOfThePeriod() {
        let plan = plan(balance: 800_00, rules: [expense(80_00, on: date(12, 31))])

        XCTAssertEqual(plan.horizon, .periodEnd)
        XCTAssertEqual(plan.end, date(1, 1, year: 2027))
        XCTAssertEqual(plan.daysLeft, 16)
        XCTAssertEqual(plan.amountMinor, 720_00)
    }

    func testASmallRegularIncomeIsNotPayday() {
        let plan = plan(balance: 800_00, rules: [
            salary(8_000_00, day: 28),
            salary(40_00, day: 18),
        ])

        XCTAssertEqual(plan.end, date(12, 28))
    }

    func testTwoComparableSalariesUseTheNearerOne() {
        let plan = plan(balance: 800_00, rules: [
            salary(4_000_00, day: 28),
            salary(3_500_00, day: 20),
        ])

        XCTAssertEqual(plan.end, date(12, 20))
    }

    func testPaydayIsLearnedFromPastIncome() {
        let plan = plan(balance: 800_00, summaries: [
            income(8_000_00, on: date(10, 28)),
            income(8_100_00, on: date(11, 27)),
        ])

        XCTAssertEqual(plan.horizon, .payday)
        XCTAssertEqual(plan.end, date(12, 28))
    }

    func testALateSalaryIsExpectedTomorrow() {
        let late = plan(balance: 800_00, summaries: [
            income(8_000_00, on: date(10, 15)),
            income(8_000_00, on: date(11, 15)),
        ])
        let arrived = plan(balance: 800_00, summaries: [
            income(8_000_00, on: date(10, 15)),
            income(8_000_00, on: date(11, 15)),
            income(8_000_00, on: date(12, 14)),
        ])

        XCTAssertEqual(late.end, date(12, 17))
        XCTAssertEqual(late.daysLeft, 1)
        XCTAssertEqual(arrived.end, date(1, 15, year: 2027))
    }

    func testAStaleIncomeRuleStillFindsThisMonthsPayday() {
        var stale = salary(5_000_00, day: 28)
        stale.nextFireDate = date(10, 28)

        XCTAssertEqual(plan(balance: 100_00, rules: [stale]).end, date(12, 28))
    }

    func testAYearlyBonusFarAheadIsNotPayday() {
        var bonus = salary(9_000_00, day: 1)
        bonus.schedule = .yearly(month: 6, day: 1)
        bonus.nextFireDate = date(6, 1, year: 2027)

        XCTAssertEqual(plan(balance: 100_00, rules: [bonus]).horizon, .periodEnd)
    }

    func testAnOldSubscriptionDateRollsForward() {
        let music = Subscription(
            name: "Music",
            amount: Money(amountMinor: 24_99, currency: .pln),
            cadence: .monthly,
            nextChargeDate: date(3, 19),
            colorHex: 0
        )
        let yearly = Subscription(
            name: "Domain",
            amount: Money(amountMinor: 60_00, currency: .pln),
            cadence: .yearly,
            nextChargeDate: date(2, 3),
            colorHex: 0
        )
        let plan = plan(balance: 100_00, rules: [salary(5_000_00, day: 28)], subscriptions: [music, yearly])

        XCTAssertEqual(plan.payments.map(\.date), [date(12, 19)])
        XCTAssertEqual(plan.amountMinor, 75_01)
    }

    func testOnlyMoneyLeavingTheCountedAccountsIsReserved() {
        var toSavings = expense(300_00, on: date(12, 20))
        toSavings.kind = .transfer(toAccountId: savings)
        var betweenCounted = expense(400_00, on: date(12, 20))
        betweenCounted.kind = .transfer(toAccountId: account)
        var foreignAccount = expense(500_00, on: date(12, 20))
        foreignAccount.accountId = savings
        var foreignCurrency = expense(600_00, on: date(12, 20))
        foreignCurrency.money = Money(amountMinor: 600_00, currency: .eur)

        let plan = plan(balance: 1_000_00, rules: [
            salary(5_000_00, day: 28), toSavings, betweenCounted, foreignAccount, foreignCurrency,
        ])

        XCTAssertEqual(plan.reservedMinor, 300_00)
    }

    func testForeignMoneyIsConvertedWhenThereIsARate() {
        var rent = expense(100_00, on: date(12, 20))
        rent.money = Money(amountMinor: 100_00, currency: .eur)
        var unknown = expense(50_00, on: date(12, 21))
        unknown.money = Money(amountMinor: 50_00, currency: CurrencyCatalog.currency(code: "GBP"))
        var pay = salary(1_000_00, day: 28)
        pay.money = Money(amountMinor: 1_000_00, currency: .eur)
        let music = Subscription(
            name: "Music",
            amount: Money(amountMinor: 10_00, currency: .eur),
            cadence: .monthly,
            nextChargeDate: date(12, 19),
            colorHex: 0
        )
        let rates = ExchangeRateTable(quotes: [
            "EUR": [.init(day: ExchangeRateTable.dayNumber(date(12, 15), calendar: calendar), zloty: 4)],
        ])
        let rules = [pay, rent, unknown]

        let converted = plan(balance: 2_000_00, rules: rules, subscriptions: [music], rates: rates)
        XCTAssertEqual(converted.horizon, .payday)
        XCTAssertEqual(converted.end, date(12, 28))
        XCTAssertEqual(converted.payments.map(\.amountMinor), [40_00, 400_00])

        let plain = plan(balance: 2_000_00, rules: rules, subscriptions: [music])
        XCTAssertEqual(plain.horizon, .periodEnd)
        XCTAssertEqual(plain.reservedMinor, 0)
    }

    private func plan(
        balance: Int,
        rules: [RecurringRule] = [],
        subscriptions: [Subscription] = [],
        summaries: [DailySummary] = [],
        rates: ExchangeRateTable = .empty
    ) -> FreeToSpendPlan {
        FreeToSpendEngine.plan(.init(
            balanceMinor: balance,
            currency: .pln,
            accountIds: [account],
            rules: rules,
            subscriptions: subscriptions,
            summaries: summaries,
            periodEnd: date(1, 1, year: 2027),
            rates: rates,
            now: date(12, 16).addingTimeInterval(14 * 3600),
            calendar: calendar
        ))
    }

    private func salary(_ minor: Int, day: Int) -> RecurringRule {
        rule(minor, kind: .income, schedule: .monthly(day: day), on: date(12, day))
    }

    private func expense(_ minor: Int, on day: Date) -> RecurringRule {
        rule(minor, kind: .expense, schedule: .monthly(day: calendar.component(.day, from: day)), on: day)
    }

    private func rule(
        _ minor: Int,
        kind: TransactionKind,
        schedule: RecurringRule.Schedule,
        on day: Date
    ) -> RecurringRule {
        RecurringRule(
            id: UUID(),
            name: "Rule",
            money: Money(amountMinor: minor, currency: .pln),
            kind: kind,
            accountId: account,
            categoryId: nil,
            comment: "",
            schedule: schedule,
            nextFireDate: day
        )
    }

    private func income(_ minor: Int, on day: Date) -> DailySummary {
        DailySummary(day: day, accountId: account, currency: .pln, incomeMinor: minor, expenseMinor: 0)
    }

    private func date(_ month: Int, _ day: Int, year: Int = 2026) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }
}

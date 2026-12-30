import XCTest
@testable import Rolyn

final class BudgetEngineTests: XCTestCase {

    private let pln = Currency.pln
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Warsaw") ?? .gmt
        return calendar
    }()

    private let food = UUID()
    private let coffee = UUID()
    private let transport = UUID()
    private let account = UUID()

    private var categories: [Rolyn.Category] {
        [
            Rolyn.Category(id: food, name: "Food", icon: "fork.knife", colorHex: 0xFFC432),
            Rolyn.Category(id: coffee, name: "Coffee", icon: "cup.and.saucer.fill",
                               colorHex: 0x8B5E3C, parentId: food),
            Rolyn.Category(id: transport, name: "Transport", icon: "tram.fill", colorHex: 0x1D6FE8),
        ]
    }

    private var january: ClosedRange<Date> {
        let start = calendar.startOfDay(for: date(1))
        let end = calendar.date(
            byAdding: DateComponents(day: 1, second: -1),
            to: calendar.startOfDay(for: date(31))
        )!
        return start...end
    }

    private func date(_ day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 1, day: day, hour: hour))!
    }

    private func expense(_ major: Int, category: UUID?, day: Int) -> Transaction {
        Transaction(
            id: UUID(),
            money: Money(amountMinor: major * 100, currency: pln),
            kind: .expense,
            date: date(day),
            accountId: account,
            categoryId: category,
            comment: "",
            needsReview: false,
            recurringRuleId: nil
        )
    }

    private func budget(_ categoryId: UUID, limit: Int) -> Budget {
        Budget(
            id: UUID(),
            categoryId: categoryId,
            limit: Money(amountMinor: limit * 100, currency: pln)
        )
    }

    private func progress(
        _ budgets: [Budget],
        _ transactions: [Transaction],
        today: Int
    ) -> [BudgetEngine.Progress] {
        BudgetEngine.progress(
            budgets: budgets,
            transactions: transactions,
            categories: categories,
            range: january,
            now: date(today),
            calendar: calendar
        )
    }

    func testSpendCountsOnlyItsCategory() {
        let result = progress(
            [budget(transport, limit: 200)],
            [expense(50, category: transport, day: 5), expense(80, category: food, day: 6)],
            today: 10
        )

        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].spentMinor, 5000)
        XCTAssertEqual(result[0].remainingMinor, 15000)
    }

    func testParentBudgetIncludesChildren() {
        let result = progress(
            [budget(food, limit: 300)],
            [expense(100, category: food, day: 3), expense(50, category: coffee, day: 4)],
            today: 10
        )

        XCTAssertEqual(result[0].spentMinor, 15000)
    }

    func testChildSpendCountsInBothBudgets() {
        let result = progress(
            [budget(food, limit: 300), budget(coffee, limit: 80)],
            [expense(50, category: coffee, day: 4)],
            today: 10
        )

        let byCategory = Dictionary(uniqueKeysWithValues: result.map { ($0.budget.categoryId, $0.spentMinor) })
        XCTAssertEqual(byCategory[food], 5000)
        XCTAssertEqual(byCategory[coffee], 5000)
    }

    func testIncomeAndTransfersAreIgnored() {
        var income = expense(500, category: food, day: 5)
        income.kind = .income
        var transfer = expense(300, category: food, day: 6)
        transfer.kind = .transfer(toAccountId: UUID())

        let result = progress([budget(food, limit: 300)], [income, transfer], today: 10)

        XCTAssertEqual(result[0].spentMinor, 0)
    }

    func testOtherCurrencyIsSkipped() {
        var euro = expense(100, category: food, day: 5)
        euro.money = Money(amountMinor: 10_000, currency: .eur)

        let result = progress([budget(food, limit: 300)], [euro], today: 10)

        XCTAssertEqual(result[0].spentMinor, 0)
    }

    func testTransactionsWithoutCategoryDoNotLeakIntoBudgets() {
        let result = progress(
            [budget(food, limit: 300)],
            [expense(70, category: nil, day: 5)],
            today: 10
        )

        XCTAssertEqual(result[0].spentMinor, 0)
    }

    func testOnTrackWhenSpendingFollowsTime() {
        let result = progress(
            [budget(food, limit: 1000)],
            [expense(300, category: food, day: 5)],
            today: 10
        )

        XCTAssertEqual(result[0].status, .onTrack)
        XCTAssertFalse(result[0].isOver)
    }

    func testWarningWhenSpendingOutrunsPace() {
        let result = progress(
            [budget(food, limit: 1000)],
            [expense(700, category: food, day: 5)],
            today: 10
        )

        XCTAssertEqual(result[0].status, .warning)
        XCTAssertTrue(result[0].isAheadOfPace)
    }

    func testWarningNearLimitEvenAtEndOfPeriod() {
        let result = progress(
            [budget(food, limit: 1000)],
            [expense(850, category: food, day: 5)],
            today: 30
        )

        XCTAssertEqual(result[0].status, .warning)
        XCTAssertFalse(result[0].isAheadOfPace, "85% at month end is not ahead of pace")
    }

    func testOverWhenLimitExceeded() {
        let result = progress(
            [budget(food, limit: 100)],
            [expense(140, category: food, day: 5)],
            today: 10
        )

        XCTAssertEqual(result[0].status, .over)
        XCTAssertEqual(result[0].remainingMinor, -4000)
    }

    func testZeroLimitWithSpendIsOverInsteadOfDividingByZero() {
        let result = progress(
            [budget(food, limit: 0)],
            [expense(10, category: food, day: 5)],
            today: 10
        )

        XCTAssertEqual(result[0].ratio, 1)
        XCTAssertEqual(result[0].status, .warning)
    }

    func testPaceGrowsWithTheMonth() {
        let early = progress([budget(food, limit: 1000)], [], today: 1)[0]
        let late = progress([budget(food, limit: 1000)], [], today: 31)[0]

        XCTAssertEqual(early.paceRatio, 1.0 / 31.0, accuracy: 0.001)
        XCTAssertEqual(late.paceRatio, 1, accuracy: 0.001)
    }

    func testDailyAllowanceSplitsRemainderOverRemainingDays() {
        let lastDay = progress(
            [budget(food, limit: 300)],
            [expense(100, category: food, day: 5)],
            today: 31
        )[0]
        XCTAssertEqual(lastDay.dailyAllowanceMinor, 20000)

        let midMonth = progress(
            [budget(food, limit: 300)],
            [expense(80, category: food, day: 5)],
            today: 21
        )[0]
        XCTAssertEqual(midMonth.dailyAllowanceMinor, 22000 / 11)
    }

    func testAllowanceIsZeroWhenOverLimit() {
        let result = progress(
            [budget(food, limit: 100)],
            [expense(200, category: food, day: 5)],
            today: 10
        )

        XCTAssertEqual(result[0].dailyAllowanceMinor, 0)
    }

    func testProgressIsSortedByRatio() {
        let result = progress(
            [budget(food, limit: 1000), budget(transport, limit: 100)],
            [expense(100, category: food, day: 5), expense(90, category: transport, day: 5)],
            today: 10
        )

        XCTAssertEqual(result.first?.budget.categoryId, transport)
    }

    func testSummaryAddsUpLimitsAndSpend() {
        let result = progress(
            [budget(food, limit: 1000), budget(transport, limit: 200)],
            [expense(400, category: food, day: 5), expense(250, category: transport, day: 6)],
            today: 10
        )
        let summary = BudgetEngine.summary(result)

        XCTAssertEqual(summary.limitMinor, 120_000)
        XCTAssertEqual(summary.spentMinor, 65000)
        XCTAssertEqual(summary.remainingMinor, 55000)
        XCTAssertEqual(summary.overCount, 1)
        XCTAssertEqual(summary.ratio, 65000.0 / 120_000.0, accuracy: 0.0001)
    }

    private func series(
        _ budget: Budget, _ transactions: [Transaction], today: Int, planned: [PlannedExpense] = []
    ) -> BudgetEngine.Series {
        BudgetEngine.series(
            budget: budget,
            transactions: transactions,
            categories: categories,
            range: january,
            now: date(today),
            calendar: calendar,
            planned: planned
        )
    }

    func testTheForecastAddsPaymentsToComeOnTheirDay() {
        var bill = expense(200, category: food, day: 2)
        bill.recurringRuleId = UUID()
        let result = series(
            budget(food, limit: 1000), [bill, expense(100, category: food, day: 1)], today: 10,
            planned: [
                PlannedExpense(money: Money(amountMinor: 50_00, currency: pln), categoryId: coffee, date: date(20)),
                PlannedExpense(money: Money(amountMinor: 70_00, currency: pln), categoryId: food, date: date(10)),
                PlannedExpense(money: Money(amountMinor: 900_00, currency: pln), categoryId: transport, date: date(20)),
            ]
        )

        XCTAssertEqual(result.perDayMinor, 10_00, "A paid bill is not a daily habit")
        XCTAssertEqual(result.forecast[1].valueMinor, 300_00 + 10_00 + 70_00, "A payment due today is still to come")
        XCTAssertEqual(result.forecast[9].valueMinor, 300_00 + 90_00 + 70_00)
        XCTAssertEqual(result.forecast[10].valueMinor, 300_00 + 100_00 + 120_00)
        XCTAssertEqual(result.projectedMinor, 300_00 + 210_00 + 120_00)
        XCTAssertEqual(result.forecast.last?.valueMinor, result.projectedMinor)
    }

    func testAnOperationDatedAheadIsPartOfTheForecast() {
        let result = series(
            budget(food, limit: 1000),
            [expense(100, category: food, day: 1), expense(300, category: food, day: 20)], today: 10
        )

        XCTAssertEqual(result.actual.last?.valueMinor, 100_00)
        XCTAssertEqual(result.perDayMinor, 10_00)
        XCTAssertEqual(result.projectedMinor, 100_00 + 300_00 + 210_00)
        XCTAssertEqual(result.forecast.last?.valueMinor, result.projectedMinor)
    }

    func testTheDayTheLimitRunsOut() {
        let spending = [expense(100, category: food, day: 1)]
        func day(limit: Int) -> Date? { series(budget(food, limit: limit), spending, today: 10).runsOutOn }

        XCTAssertEqual(day(limit: 150), calendar.startOfDay(for: date(15)))
        XCTAssertEqual(day(limit: 155), calendar.startOfDay(for: date(16)))
        XCTAssertNil(day(limit: 310), "Spending that ends exactly at the limit does not run out")
        XCTAssertNil(day(limit: 100), "Nothing is left already")
        XCTAssertNil(day(limit: 90), "It is already over")
    }

    func testTheFirstDaysMakeNoForecast() {
        let spending = [expense(100, category: food, day: 1)]
        XCTAssertTrue(series(budget(food, limit: 1000), spending, today: 2).forecast.isEmpty)
        XCTAssertNil(series(budget(food, limit: 1000), spending, today: 2).runsOutOn)
        XCTAssertFalse(series(budget(food, limit: 1000), spending, today: 3).forecast.isEmpty)
    }

    func testTheLineCrossesTheLimitBetweenTwoDays() throws {
        let points = [(1, 0), (2, 100), (3, 300)].map { BalancePoint(day: date($0.0), valueMinor: $0.1) }
        let scale = TrendScale(days: date(1)...date(3), balances: 0...300)
        XCTAssertEqual(try XCTUnwrap(scale.crossing(200, in: points)), 0.75, accuracy: 0.001)
        XCTAssertNil(scale.crossing(301, in: points))
    }

    func testActualAccumulatesDayByDay() {
        let result = series(
            budget(food, limit: 1000),
            [expense(100, category: food, day: 2), expense(50, category: coffee, day: 4)],
            today: 5
        )

        XCTAssertEqual(result.actual.count, 5)
        XCTAssertEqual(result.actual.map(\.valueMinor), [0, 10000, 10000, 15000, 15000])
    }

    func testForecastContinuesFromTodayAtCurrentPace() {
        let result = series(
            budget(food, limit: 1000),
            [expense(100, category: food, day: 1)],
            today: 5
        )

        XCTAssertEqual(result.perDayMinor, 10000 / 5)
        XCTAssertEqual(result.forecast.first?.valueMinor, result.actual.last?.valueMinor)
        XCTAssertEqual(result.forecast.first?.day, result.actual.last?.day)
        XCTAssertEqual(result.forecast.count, 27)
        XCTAssertEqual(result.projectedMinor, 10000 + 2000 * 26)
        XCTAssertEqual(result.forecast.last?.valueMinor, result.projectedMinor)
    }

    func testFinishedPeriodHasNoForecast() {
        let result = series(
            budget(food, limit: 1000),
            [expense(100, category: food, day: 1)],
            today: 31
        )

        XCTAssertTrue(result.forecast.isEmpty)
        XCTAssertEqual(result.projectedMinor, 10000)
    }

    func testSeriesUsesTheSameCoverageRulesAsProgress() {
        let result = series(
            budget(food, limit: 1000),
            [expense(50, category: coffee, day: 2), expense(70, category: transport, day: 2)],
            today: 3
        )

        XCTAssertEqual(result.actual.last?.valueMinor, 5000)
    }

    func testOvershootMeasuresOnlyTheSpendingPastTheLimit() {
        func overshoot(limit: Int, spent: Int) -> Double? {
            progress([budget(food, limit: limit)], [expense(spent, category: food, day: 5)], today: 10).first?.overshootRatio
        }

        XCTAssertEqual(overshoot(limit: 100, spent: 40), 0)
        XCTAssertEqual(overshoot(limit: 100, spent: 100), 0)
        XCTAssertEqual(overshoot(limit: 100, spent: 125) ?? 0, 0.25, accuracy: 0.001)
        XCTAssertEqual(overshoot(limit: 100, spent: 900), 1)
        XCTAssertEqual(overshoot(limit: 0, spent: 10), 1)
    }

    func testNoBudgetsGiveNoProgress() {
        XCTAssertTrue(progress([], [expense(10, category: food, day: 5)], today: 10).isEmpty)
        XCTAssertEqual(BudgetEngine.summary([]).limitMinor, 0)
    }
}

import XCTest
@testable import Rolyn

final class StatsAggregatorTests: XCTestCase {

    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        c.firstWeekday = 2
        return c
    }()

    private let accountId = UUID()
    private let now = Date(timeIntervalSince1970: 1_752_753_600)

    private func day(_ offset: Int) -> Date {
        calendar.startOfDay(for: calendar.date(byAdding: .day, value: offset, to: now)!)
    }

    private func summary(_ offset: Int, income: Int = 0, expense: Int = 0, currency: Currency = .pln) -> DailySummary {
        DailySummary(day: day(offset), accountId: accountId, currency: currency,
                     incomeMinor: income, expenseMinor: expense)
    }

    private func tx(
        _ kind: TransactionKind,
        minor: Int,
        category: UUID?,
        subcategory: UUID? = nil,
        currency: Currency = .pln,
        account: UUID? = nil,
        on dayOffset: Int? = nil,
        merchant: UUID? = nil,
        rawName: String? = nil,
        rule: UUID? = nil
    ) -> Transaction {
        Transaction(id: UUID(), money: Money(amountMinor: minor, currency: currency), kind: kind,
                    date: dayOffset.map { day($0) } ?? now,
                    accountId: account ?? accountId,
                    categoryId: category, subcategoryId: subcategory,
                    merchantId: merchant, originalMerchantName: rawName,
                    comment: "", needsReview: false, recurringRuleId: rule)
    }

    /// The same rows the store would have folded into `DailySummaryRecord`s,
    /// built with the very aggregator that writes them — so "both paths agree"
    /// compares a chart against its own data rather than against a hand-written
    /// second opinion.
    private func summaries(from transactions: [Transaction]) -> [DailySummary] {
        struct Key: Hashable {
            var day: Date
            var accountId: UUID
            var code: String
        }
        var totals: [Key: DailySummary] = [:]
        for transaction in transactions {
            for delta in SummaryAggregator.deltas(for: transaction, calendar: calendar) {
                let key = Key(day: delta.day, accountId: delta.accountId, code: delta.currency.code)
                var row = totals[key] ?? DailySummary(
                    day: delta.day, accountId: delta.accountId, currency: delta.currency,
                    incomeMinor: 0, expenseMinor: 0, transferMinor: 0
                )
                row.incomeMinor += delta.incomeMinor
                row.expenseMinor += delta.expenseMinor
                row.transferMinor += delta.transferMinor
                totals[key] = row
            }
        }
        // The store deletes a summary row once it nets to nothing.
        return totals.values.filter {
            $0.incomeMinor != 0 || $0.expenseMinor != 0 || $0.transferMinor != 0
        }
    }

    // MARK: - Cashflow

    func testCashflowFillsEmptyDays() {
        let range = day(0)...day(4)
        let flow = StatsAggregator.cashflow(
            summaries: [summary(1, expense: 5_000)],
            in: range, currency: .pln, calendar: calendar
        )
        XCTAssertEqual(flow.bars.count, 5, "all days of the period are present")
        XCTAssertEqual(flow.bars.filter { $0.expenseMinor == 0 && $0.incomeMinor == 0 }.count, 4)
    }

    func testCashflowTotalsAndNet() {
        let range = day(0)...day(2)
        let flow = StatsAggregator.cashflow(
            summaries: [
                summary(0, expense: 345_600),
                summary(1, income: 1_000_000),
                summary(2, income: 5_000, expense: 10_000),
            ],
            in: range, currency: .pln, calendar: calendar
        )
        XCTAssertEqual(flow.totalExpenseMinor, 355_600)
        XCTAssertEqual(flow.totalIncomeMinor, 1_005_000)
        XCTAssertEqual(flow.netMinor, 649_400)
        XCTAssertEqual(flow.maxValueMinor, 1_000_000)
    }

    func testCashflowIgnoresOtherCurrency() {
        let range = day(0)...day(1)
        let flow = StatsAggregator.cashflow(
            summaries: [summary(0, expense: 1_000, currency: .eur), summary(1, expense: 2_000)],
            in: range, currency: .pln, calendar: calendar
        )
        XCTAssertEqual(flow.totalExpenseMinor, 2_000)
    }

    func testCashflowMergesSameDayAccounts() {
        let range = day(0)...day(0)
        let other = DailySummary(day: day(0), accountId: UUID(), currency: .pln,
                                 incomeMinor: 0, expenseMinor: 300)
        let flow = StatsAggregator.cashflow(
            summaries: [summary(0, expense: 700), other],
            in: range, currency: .pln, calendar: calendar
        )
        XCTAssertEqual(flow.bars.count, 1)
        XCTAssertEqual(flow.bars[0].expenseMinor, 1_000)
    }

    func testCashflowEmpty() {
        let flow = StatsAggregator.cashflow(summaries: [], in: day(0)...day(2), currency: .pln, calendar: calendar)
        XCTAssertEqual(flow.totalExpenseMinor, 0)
        XCTAssertEqual(flow.maxValueMinor, 0)
        XCTAssertEqual(flow.bars.count, 3)
    }

    func testCashflowBarsSortedByDay() {
        let flow = StatsAggregator.cashflow(
            summaries: [summary(2, expense: 1), summary(0, expense: 1)],
            in: day(0)...day(3), currency: .pln, calendar: calendar
        )
        XCTAssertEqual(flow.bars, flow.bars.sorted { $0.day < $1.day })
    }

    // MARK: - Granularity

    /// 62 days is the upper bound at which daily bars still read on a phone screen.
    func testGranularityStaysDailyThroughSixtyTwoDays() {
        XCTAssertEqual(
            StatsAggregator.Granularity.fitting(day(0)...day(61), calendar: calendar), .day,
            "a period of exactly 62 days stays daily"
        )
    }

    /// On day 63 the daily grid stops fitting — switch to weeks.
    func testGranularitySwitchesToWeeksAtSixtyThreeDays() {
        XCTAssertEqual(
            StatsAggregator.Granularity.fitting(day(0)...day(62), calendar: calendar), .week,
            "63 days already fold into weeks"
        )
    }

    /// 400 days as weekly bars is ~58 columns, still within the chart budget.
    func testGranularityStaysWeeklyThroughFourHundredDays() {
        XCTAssertEqual(
            StatsAggregator.Granularity.fitting(day(0)...day(399), calendar: calendar), .week,
            "a period of exactly 400 days stays weekly"
        )
    }

    /// Anything longer than 400 days (all of history in the limit) must fold into months.
    func testGranularitySwitchesToMonthsAfterFourHundredDays() {
        XCTAssertEqual(
            StatsAggregator.Granularity.fitting(day(0)...day(400), calendar: calendar), .month,
            "401 days already fold into months"
        )
    }

    // MARK: - Buckets

    /// The week start is a user setting: Monday in PL, Sunday in US. A one-day
    /// shift moves spending into the next column and breaks week comparison.
    func testWeekBucketsRespectTheCalendarsFirstWeekday() {
        // day(0) is Thursday, 2025-07-17.
        let monday = StatsAggregator.cashflow(
            summaries: [], in: day(0)...day(6),
            currency: .pln, granularity: .week, calendar: calendar
        )
        XCTAssertEqual(monday.bars.first?.start, day(-3),
                       "with firstWeekday = 2 the bucket starts on Monday")

        var sundayCalendar = calendar
        sundayCalendar.firstWeekday = 1
        let sunday = StatsAggregator.cashflow(
            summaries: [], in: day(0)...day(6),
            currency: .pln, granularity: .week, calendar: sundayCalendar
        )
        XCTAssertEqual(sunday.bars.first?.start, day(-4),
                       "with firstWeekday = 1 the bucket starts on Sunday")
    }

    /// A monthly bar sums every day of the month — otherwise the month total does not match the days.
    func testMonthBucketSumsEveryDayOfThatMonth() {
        let flow = StatsAggregator.cashflow(
            summaries: [
                summary(-16, expense: 100),   // July 1
                summary(0, expense: 200),     // July 17
                summary(14, expense: 300),    // July 31
                summary(15, expense: 50),     // August 1
            ],
            in: day(-16)...day(20), currency: .pln, granularity: .month, calendar: calendar
        )
        XCTAssertEqual(flow.bars.count, 2, "July and August — exactly two buckets")
        XCTAssertEqual(flow.bars[0].start, day(-16), "a monthly bucket starts on the 1st")
        XCTAssertEqual(flow.bars[0].expenseMinor, 600, "July 1, 17 and 31 fall into one bucket")
        XCTAssertEqual(flow.bars[1].expenseMinor, 50, "August is counted separately")
    }

    /// A week with no spending is a dip in the chart, not a missing column.
    func testEmptyBucketsAreEmittedForGaps() {
        let flow = StatsAggregator.cashflow(
            summaries: [summary(0, expense: 1_000), summary(20, expense: 2_000)],
            in: day(0)...day(20), currency: .pln, granularity: .week, calendar: calendar
        )
        XCTAssertEqual(flow.bars.count, 4, "all four weeks of the period are present")
        XCTAssertEqual(flow.bars.filter { $0.expenseMinor == 0 && $0.incomeMinor == 0 }.count, 2,
                       "two empty weeks between expenses did not drop out of the series")
    }

    /// A year of daily bars is 365 unreadable stripes; auto-granularity keeps the chart in budget.
    func testTwelveMonthRangeFitsInSixtyTwoBuckets() {
        let range = day(0)...day(364)
        let granularity = StatsAggregator.Granularity.fitting(range, calendar: calendar)
        let flow = StatsAggregator.cashflow(
            summaries: [], in: range, currency: .pln,
            granularity: granularity, calendar: calendar
        )
        XCTAssertEqual(granularity, .week, "a year fits into weekly buckets")
        XCTAssertLessThanOrEqual(flow.bars.count, 62,
                                 "the chart has at most 62 bars, got \(flow.bars.count)")
    }

    /// The statistics screen still calls the overload without granularity — it must behave as before.
    func testLegacyCashflowOverloadStillProducesDailyBuckets() {
        let summaries = [summary(0, expense: 5_000), summary(2, income: 7_000)]
        let legacy = StatsAggregator.cashflow(
            summaries: summaries, in: day(0)...day(4), currency: .pln, calendar: calendar
        )
        let daily = StatsAggregator.cashflow(
            summaries: summaries, in: day(0)...day(4),
            currency: .pln, granularity: .day, calendar: calendar
        )
        XCTAssertEqual(legacy.granularity, .day, "the old overload stays daily")
        XCTAssertEqual(legacy, daily, "the overload is a thin wrapper and changes nothing")
        XCTAssertEqual(legacy.bars.map(\.day), legacy.bars.map(\.start),
                       "the compatible day equals the bucket start")
    }

    // MARK: - Skipped currencies

    /// A foreign currency used to vanish silently: the total was understated with no explanation.
    func testCashflowReportsSkippedForeignRows() {
        let flow = StatsAggregator.cashflow(
            summaries: [
                summary(0, expense: 1_000, currency: .eur),
                summary(1, expense: 2_000, currency: .usd),
                summary(1, income: 3_000, currency: .eur),
                summary(2, expense: 4_000),
            ],
            in: day(0)...day(2), currency: .pln, granularity: .day, calendar: calendar
        )
        XCTAssertFalse(flow.skipped.isEmpty, "there are gaps, and they must be reported")
        XCTAssertEqual(flow.skipped.count, 3, "three rows in a foreign currency are counted")
        XCTAssertEqual(flow.skipped.currencyCodes, ["EUR", "USD"],
                       "currency codes are sorted and unique")
        XCTAssertEqual(flow.totalExpenseMinor, 4_000, "foreign money did not enter the expense")
        XCTAssertEqual(flow.totalIncomeMinor, 0, "foreign income was also left out")
    }

    /// With no skips there is no banner to show — an empty `Skipped` must be genuinely empty.
    func testCashflowReportsNothingSkippedWhenEveryRowMatches() {
        let flow = StatsAggregator.cashflow(
            summaries: [summary(0, expense: 10)],
            in: day(0)...day(1), currency: .pln, granularity: .day, calendar: calendar
        )
        XCTAssertTrue(flow.skipped.isEmpty, "all rows are in the period's currency")
        XCTAssertEqual(flow.skipped.currencyCodes, [])
    }

    /// In the category breakdown a foreign currency was also lost silently. We
    /// count only rows matching the kind: euro income did not "vanish" from the
    /// expense chart.
    func testBreakdownReportsSkippedForeignRowsOfTheSameKind() {
        let food = makeCategory("Food")
        let result = StatsAggregator.breakdown(
            transactions: [
                tx(.expense, minor: 900, category: food.id, currency: .eur),
                tx(.expense, minor: 800, category: food.id, currency: .eur),
                tx(.income, minor: 700, category: food.id, currency: .usd),
                tx(.transfer(toAccountId: UUID()), minor: 600, category: nil, currency: .usd),
                tx(.expense, minor: 100, category: food.id),
            ],
            categories: [food], kind: .expense, currency: .pln, expanded: []
        )
        XCTAssertEqual(result.skipped.count, 2, "only expenses in the foreign currency are counted")
        XCTAssertEqual(result.skipped.currencyCodes, ["EUR"],
                       "USD income and transfer do not belong to the expense breakdown")
        XCTAssertEqual(result.slices.map(\.amountMinor), [100], "foreign money did not enter the slices")
    }

    /// Even when no rows remain in the period's currency, the skips must be
    /// reported — an empty screen with no explanation looks like data loss.
    func testBreakdownReportsSkippedEvenWhenNothingIsLeft() {
        let result = StatsAggregator.breakdown(
            transactions: [tx(.expense, minor: 900, category: nil, currency: .eur)],
            categories: [], kind: .expense, currency: .pln, expanded: []
        )
        XCTAssertTrue(result.slices.isEmpty)
        XCTAssertEqual(result.skipped.count, 1, "the only row dropped out — and it is reported")
        XCTAssertEqual(result.skipped.currencyCodes, ["EUR"])
    }

    // MARK: - Category breakdown

    private func makeCategory(_ name: String, parent: Rolyn.Category? = nil) -> Rolyn.Category {
        Rolyn.Category(id: UUID(), name: name, icon: "tag", colorHex: 0xFF0000,
                           parentId: parent?.id, isSystem: false)
    }

    func testBreakdownSharesAndOrder() {
        let food = makeCategory("Food")
        let transport = makeCategory("Transport")
        let slices = StatsAggregator.categoryBreakdown(
            transactions: [
                tx(.expense, minor: 30_000, category: food.id),
                tx(.expense, minor: 10_000, category: transport.id),
                tx(.expense, minor: 10_000, category: food.id),
            ],
            categories: [food, transport], kind: .expense, currency: .pln
        )
        XCTAssertEqual(slices.count, 2)
        XCTAssertEqual(slices[0].name, "Food")
        XCTAssertEqual(slices[0].amountMinor, 40_000)
        XCTAssertEqual(slices[0].share, 0.8, accuracy: 0.0001)
        XCTAssertEqual(slices[1].share, 0.2, accuracy: 0.0001)
    }

    func testBreakdownGroupsNilCategoryAsUncategorized() {
        let slices = StatsAggregator.categoryBreakdown(
            transactions: [tx(.expense, minor: 500, category: nil)],
            categories: [], kind: .expense, currency: .pln
        )
        XCTAssertEqual(slices.count, 1)
        XCTAssertEqual(slices[0].categoryId, Rolyn.Category.uncategorizedId)
        XCTAssertEqual(slices[0].name, "Uncategorized")
    }

    func testBreakdownAggregatesChildrenUnderParentCategory() {
        let home = makeCategory("Home")
        var rent = makeCategory("Rent")
        rent.parentId = home.id
        var utilities = makeCategory("Utilities")
        utilities.parentId = home.id

        let slices = StatsAggregator.categoryBreakdown(
            transactions: [
                tx(.expense, minor: 75_000, category: rent.id),
                tx(.expense, minor: 12_000, category: utilities.id),
                tx(.expense, minor: 3_000, category: home.id),
            ],
            categories: [home, rent, utilities], kind: .expense, currency: .pln
        )

        XCTAssertEqual(slices.count, 1)
        XCTAssertEqual(slices[0].categoryId, home.id)
        XCTAssertEqual(slices[0].name, "Home")
        XCTAssertEqual(slices[0].amountMinor, 90_000)
        XCTAssertEqual(slices[0].share, 1, accuracy: 0.0001)
    }

    func testBreakdownFiltersByKind() {
        let salary = makeCategory("Salary")
        let expenses = StatsAggregator.categoryBreakdown(
            transactions: [tx(.income, minor: 100_000, category: salary.id), tx(.expense, minor: 500, category: nil)],
            categories: [salary], kind: .expense, currency: .pln
        )
        XCTAssertEqual(expenses.count, 1)
        XCTAssertEqual(expenses[0].amountMinor, 500)

        let incomes = StatsAggregator.categoryBreakdown(
            transactions: [tx(.income, minor: 100_000, category: salary.id), tx(.expense, minor: 500, category: nil)],
            categories: [salary], kind: .income, currency: .pln
        )
        XCTAssertEqual(incomes[0].name, "Salary")
    }

    func testBreakdownIgnoresTransfersAndOtherCurrency() {
        let slices = StatsAggregator.categoryBreakdown(
            transactions: [
                tx(.transfer(toAccountId: UUID()), minor: 100_000, category: nil),
                tx(.expense, minor: 900, category: nil, currency: .eur),
                tx(.expense, minor: 100, category: nil),
            ],
            categories: [], kind: .expense, currency: .pln
        )
        XCTAssertEqual(slices.count, 1)
        XCTAssertEqual(slices[0].amountMinor, 100)
    }

    func testBreakdownEmptyWhenNoMatches() {
        XCTAssertTrue(StatsAggregator.categoryBreakdown(
            transactions: [], categories: [], kind: .expense, currency: .pln
        ).isEmpty)
    }

    func testSharesSumToOne() {
        let a = makeCategory("A"), b = makeCategory("B"), c = makeCategory("C")
        let slices = StatsAggregator.categoryBreakdown(
            transactions: [
                tx(.expense, minor: 333, category: a.id),
                tx(.expense, minor: 333, category: b.id),
                tx(.expense, minor: 334, category: c.id),
            ],
            categories: [a, b, c], kind: .expense, currency: .pln
        )
        XCTAssertEqual(slices.reduce(0) { $0 + $1.share }, 1.0, accuracy: 0.0001)
    }

    // MARK: - Subcategory drill-in

    /// Subcategories used to fold into the parent forever. An expanded category
    /// must show its children right below it, and their totals must add up to the
    /// parent's total.
    func testExpandingAParentEmitsItsChildrenSummingToTheParent() {
        let home = makeCategory("Home")
        let rent = makeCategory("Rent", parent: home)
        let utilities = makeCategory("Utilities", parent: home)
        let food = makeCategory("Food")
        let result = StatsAggregator.breakdown(
            transactions: [
                tx(.expense, minor: 12_000, category: utilities.id),
                tx(.expense, minor: 75_000, category: rent.id),
                tx(.expense, minor: 13_000, category: food.id),
            ],
            categories: [home, rent, utilities, food],
            kind: .expense, currency: .pln, expanded: [home.id]
        )

        XCTAssertEqual(result.slices.map(\.name), ["Home", "Rent", "Utilities", "Food"],
                       "children come right after the parent, both levels descending by amount")
        XCTAssertEqual(result.slices.map(\.depth), [0, 1, 1, 0], "depth is only 0 or 1")
        XCTAssertEqual(result.slices.map(\.parentId), [nil, home.id, home.id, nil],
                       "the child row has its parent set")
        XCTAssertTrue(result.slices[0].isExpandable, "Home has children with spending")
        XCTAssertFalse(result.slices[1].isExpandable, "inside a subcategory there is nothing to expand")

        let children = result.slices.filter { $0.depth == 1 }
        XCTAssertEqual(children.reduce(0) { $0 + $1.amountMinor }, result.slices[0].amountMinor,
                       "the children's total equals the parent's total")
    }

    /// A child's share is computed from the overall total, not the parent:
    /// otherwise 75% and 86% on one screen mean the same amount and the
    /// percentages become incomparable.
    func testChildSharesAreMeasuredAgainstTheGrandTotal() {
        let home = makeCategory("Home")
        let rent = makeCategory("Rent", parent: home)
        let utilities = makeCategory("Utilities", parent: home)
        let food = makeCategory("Food")
        let result = StatsAggregator.breakdown(
            transactions: [
                tx(.expense, minor: 75_000, category: rent.id),
                tx(.expense, minor: 12_000, category: utilities.id),
                tx(.expense, minor: 13_000, category: food.id),
            ],
            categories: [home, rent, utilities, food],
            kind: .expense, currency: .pln, expanded: [home.id]
        )
        XCTAssertEqual(result.slices[0].share, 0.87, accuracy: 0.0001, "Home is 87% of the period")
        XCTAssertEqual(result.slices[1].share, 0.75, accuracy: 0.0001,
                       "Rent is 75% of the whole period, not 86% of Home")
        XCTAssertEqual(result.slices[2].share, 0.12, accuracy: 0.0001)
        XCTAssertEqual(result.slices.filter { $0.depth == 0 }.reduce(0) { $0 + $1.share },
                       1.0, accuracy: 0.0001, "the top level still sums to exactly 100%")
    }

    /// The expand arrow is drawn only where there is actually something inside: a
    /// defined but empty subcategory must not promise a level that does not exist.
    func testParentWithoutSpendingChildrenIsNotExpandable() {
        let home = makeCategory("Home")
        let rent = makeCategory("Rent", parent: home)
        let result = StatsAggregator.breakdown(
            transactions: [tx(.expense, minor: 3_000, category: home.id)],
            categories: [home, rent], kind: .expense, currency: .pln, expanded: [home.id]
        )
        XCTAssertEqual(result.slices.count, 1, "nothing to expand — no child rows appeared")
        XCTAssertFalse(result.slices[0].isExpandable, "Rent has no spending in this period")
    }

    /// An expanded parent whose children sum to less than it reads as a numeric
    /// error. Spending booked directly on the parent is shown as the last child
    /// row so the expanded level adds up to the cent.
    func testExpandedParentEmitsARemainderRowForItsOwnDirectSpending() {
        let home = makeCategory("Home")
        let rent = makeCategory("Rent", parent: home)
        let result = StatsAggregator.breakdown(
            transactions: [
                tx(.expense, minor: 75_000, category: rent.id),
                tx(.expense, minor: 3_000, category: home.id),
            ],
            categories: [home, rent], kind: .expense, currency: .pln, expanded: [home.id]
        )
        XCTAssertEqual(result.slices.map(\.amountMinor), [78_000, 75_000, 3_000],
                       "the remainder comes last, after all real subcategories")
        XCTAssertEqual(result.slices.map(\.depth), [0, 1, 1])

        let remainder = result.slices[2]
        XCTAssertEqual(remainder.categoryId, home.id,
                       "categoryId == parentId at depth 1 is the only marker of a remainder row")
        XCTAssertEqual(remainder.parentId, home.id)
        XCTAssertEqual(remainder.name, "Home", "the remainder carries the parent's name, icon and colour")
        XCTAssertEqual(remainder.icon, home.icon)
        XCTAssertEqual(remainder.colorHex, home.colorHex)
        XCTAssertFalse(remainder.isExpandable)

        let children = result.slices.filter { $0.depth == 1 }
        XCTAssertEqual(children.reduce(0) { $0 + $1.amountMinor }, result.slices[0].amountMinor,
                       "children plus the remainder equal exactly the parent's total")
        XCTAssertEqual(children.reduce(0) { $0 + $1.share }, result.slices[0].share, accuracy: 0.0001,
                       "shares add up the same way as totals")
    }

    /// With no direct spending on the parent there must be no extra row —
    /// otherwise the list shows "Home inside Home" with zero meaning.
    func testParentWithoutDirectSpendingGetsNoRemainderRow() {
        let home = makeCategory("Home")
        let rent = makeCategory("Rent", parent: home)
        let utilities = makeCategory("Utilities", parent: home)
        let result = StatsAggregator.breakdown(
            transactions: [
                tx(.expense, minor: 75_000, category: rent.id),
                tx(.expense, minor: 12_000, category: utilities.id),
            ],
            categories: [home, rent, utilities], kind: .expense, currency: .pln, expanded: [home.id]
        )
        XCTAssertEqual(result.slices.map(\.name), ["Home", "Rent", "Utilities"],
                       "there is no remainder row: the children already cover the parent's total")
        XCTAssertEqual(result.slices.filter { $0.depth == 1 && $0.categoryId == home.id }.count, 0)
    }

    /// The list is identified by `id`, not position: the parent and its
    /// remainder row share a categoryId, and without qualification ForEach would
    /// collapse them into one row.
    func testRowIdentifiersAreUniqueAcrossAFullyExpandedList() {
        let home = makeCategory("Home")
        let rent = makeCategory("Rent", parent: home)
        let food = makeCategory("Food")
        let snacks = makeCategory("Snacks", parent: food)
        let result = StatsAggregator.breakdown(
            transactions: [
                tx(.expense, minor: 75_000, category: rent.id),
                tx(.expense, minor: 3_000, category: home.id),
                tx(.expense, minor: 20_000, category: snacks.id),
            ],
            categories: [home, rent, food, snacks],
            kind: .expense, currency: .pln, expanded: [home.id, food.id]
        )
        let ids = result.slices.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "all ids are unique: \(ids)")
        XCTAssertEqual(result.slices[0].id, home.id.uuidString, "the top level is just the category id")
        XCTAssertEqual(result.slices[1].id, "\(home.id.uuidString)/\(rent.id.uuidString)",
                       "the child is qualified by the parent")
        XCTAssertEqual(result.slices[2].id, "\(home.id.uuidString)/\(home.id.uuidString)",
                       "the remainder differs from the parent row")
    }

    /// Two categories with an equal amount must not swap places on every
    /// refresh: dictionary order is unstable, so the sort breaks ties by id.
    func testEqualAmountsKeepADeterministicOrderAcrossReloads() {
        let first = makeCategory("First")
        let second = makeCategory("Second")
        let transactions = [
            tx(.expense, minor: 10_000, category: first.id),
            tx(.expense, minor: 10_000, category: second.id),
        ]
        let expected = [first.id, second.id].sorted { $0.uuidString < $1.uuidString }

        for attempt in 1...5 {
            let slices = StatsAggregator.breakdown(
                transactions: transactions, categories: [first, second],
                kind: .expense, currency: .pln, expanded: []
            ).slices
            XCTAssertEqual(slices.map(\.categoryId), expected,
                           "with equal amounts the id sets the order, attempt \(attempt)")
        }
    }

    /// The same id tie-break inside an expanded parent — children must not jump either.
    func testEqualChildAmountsKeepADeterministicOrder() {
        let home = makeCategory("Home")
        let rent = makeCategory("Rent", parent: home)
        let utilities = makeCategory("Utilities", parent: home)
        let expected = [rent.id, utilities.id].sorted { $0.uuidString < $1.uuidString }

        for attempt in 1...5 {
            let slices = StatsAggregator.breakdown(
                transactions: [
                    tx(.expense, minor: 5_000, category: rent.id),
                    tx(.expense, minor: 5_000, category: utilities.id),
                ],
                categories: [home, rent, utilities],
                kind: .expense, currency: .pln, expanded: [home.id]
            ).slices
            XCTAssertEqual(slices.filter { $0.depth == 1 }.map(\.categoryId), expected,
                           "children with equal amounts are ordered by id, attempt \(attempt)")
        }
    }

    /// A transaction has both categoryId and subcategoryId — the subcategory is what defines the child row.
    func testSubcategoryIdDrivesTheChildRow() {
        let home = makeCategory("Home")
        let rent = makeCategory("Rent", parent: home)
        let result = StatsAggregator.breakdown(
            transactions: [tx(.expense, minor: 50_000, category: home.id, subcategory: rent.id)],
            categories: [home, rent], kind: .expense, currency: .pln, expanded: [home.id]
        )
        XCTAssertEqual(result.slices.map(\.name), ["Home", "Rent"],
                       "the child row comes from subcategoryId, not categoryId")
        XCTAssertEqual(result.slices[1].amountMinor, 50_000)
    }

    /// The collapsed output must carry the same content as before: the
    /// statistics screen reads it unchanged. Ties are now broken by id — they
    /// used to be random, so it is the row content that is pinned, not the old
    /// instability.
    func testCollapsedBreakdownMatchesTheLegacyOutput() {
        let home = makeCategory("Home")
        let rent = makeCategory("Rent", parent: home)
        let utilities = makeCategory("Utilities", parent: home)
        let transactions = [
            tx(.expense, minor: 75_000, category: rent.id),
            tx(.expense, minor: 12_000, category: utilities.id),
            tx(.expense, minor: 3_000, category: home.id),
        ]
        let result = StatsAggregator.breakdown(
            transactions: transactions, categories: [home, rent, utilities],
            kind: .expense, currency: .pln, expanded: []
        )
        XCTAssertEqual(result.slices.count, 1, "without expansion children collapse into the parent, as before")
        XCTAssertEqual(result.slices[0].categoryId, home.id)
        XCTAssertEqual(result.slices[0].amountMinor, 90_000)
        XCTAssertEqual(result.slices[0].share, 1, accuracy: 0.0001)
        XCTAssertEqual(result.slices[0].depth, 0, "the new fields are neutral for the top level")
        XCTAssertNil(result.slices[0].parentId)
        XCTAssertEqual(
            StatsAggregator.categoryBreakdown(
                transactions: transactions, categories: [home, rent, utilities],
                kind: .expense, currency: .pln
            ),
            result.slices,
            "the categoryBreakdown wrapper returns exactly the same slices"
        )
    }

    // MARK: - StatsFilter: shape

    /// The filter button must dim exactly when nothing is set — otherwise the
    /// screen shows an active filter that narrows nothing.
    func testFilterIsActiveOnlyWhenSomethingIsSet() {
        XCTAssertFalse(StatsFilter.all.isActive, "an empty filter narrows nothing")
        XCTAssertFalse(StatsFilter().isActive)
        XCTAssertTrue(StatsFilter(accountIds: [accountId]).isActive)
        XCTAssertTrue(StatsFilter(categoryIds: [UUID()]).isActive)
        XCTAssertTrue(StatsFilter(minAmountMinor: 1).isActive)
        XCTAssertTrue(StatsFilter(categoryIds: []).isActive,
                      "an empty set means \"nothing matches\", not \"no filter\"")
    }

    /// The view model picks between the cheap aggregate path and the expensive
    /// transaction path by this flag. `DailySummary` knows the day, account and
    /// two totals — no category, no per-item amount — so those two fields must
    /// route to transactions, while the account filter stays on the indexed path.
    func testNeedsTransactionsNamesExactlyTheFieldsASummaryCannotAnswer() {
        XCTAssertFalse(StatsFilter.all.needsTransactions)
        XCTAssertFalse(StatsFilter(accountIds: [accountId]).needsTransactions,
                       "the account is in DailySummary — the cheap path stays")
        XCTAssertTrue(StatsFilter(categoryIds: [UUID()]).needsTransactions,
                      "the category is not in the daily aggregate")
        XCTAssertTrue(StatsFilter(minAmountMinor: 10_000).needsTransactions,
                      "there are no per-item amounts in the daily aggregate")
        XCTAssertTrue(
            StatsFilter(accountIds: [accountId], categoryIds: [UUID()]).needsTransactions,
            "one field the aggregate does not know is enough"
        )
    }

    // MARK: - StatsFilter: each field on its own

    /// The account filter is the only one the cheap path can also handle; it
    /// must work the same in the breakdown and in the flow.
    func testAccountFilterKeepsOnlyTheChosenAccountsRows() {
        let food = makeCategory("Food")
        let other = UUID()
        let result = StatsAggregator.breakdown(
            transactions: [
                tx(.expense, minor: 10_000, category: food.id),
                tx(.expense, minor: 90_000, category: food.id, account: other),
            ],
            categories: [food], kind: .expense, currency: .pln,
            filter: StatsFilter(accountIds: [accountId]), expanded: []
        )
        XCTAssertEqual(result.slices.map(\.amountMinor), [10_000],
                       "another account entered neither a slice nor the total")
    }

    /// The threshold is compared to the absolute amount: an expense can be
    /// negative, and a "from 100 zł" threshold must catch both −100 and +100.
    func testMinimumAmountFilterComparesTheAbsoluteAmount() {
        let food = makeCategory("Food")
        let result = StatsAggregator.breakdown(
            transactions: [
                tx(.expense, minor: -50_000, category: food.id),
                tx(.expense, minor: 50_000, category: food.id),
                tx(.expense, minor: -4_999, category: food.id),
                tx(.expense, minor: 4_999, category: food.id),
            ],
            categories: [food], kind: .expense, currency: .pln,
            filter: StatsFilter(minAmountMinor: 50_000), expanded: []
        )
        XCTAssertEqual(result.slices.map(\.amountMinor), [100_000],
                       "both fifties passed regardless of sign, small change was cut")
    }

    /// The threshold is inclusive: "from 500" must pass exactly 500, otherwise
    /// the on-screen bound and the engine bound drift by a cent.
    func testMinimumAmountFilterIsInclusive() {
        let food = makeCategory("Food")
        let result = StatsAggregator.breakdown(
            transactions: [tx(.expense, minor: 50_000, category: food.id)],
            categories: [food], kind: .expense, currency: .pln,
            filter: StatsFilter(minAmountMinor: 50_000), expanded: []
        )
        XCTAssertEqual(result.slices.map(\.amountMinor), [50_000], "exactly the threshold passes")
    }

    /// The parent filter must take its children too — exactly as
    /// `StatsAggregator.breakdown` and `OperationsListViewModel.matches` do.
    /// Otherwise the selected category shows less than its own row in the list.
    func testCategoryFilterOnAParentPicksUpItsChildren() {
        let home = makeCategory("Home")
        let rent = makeCategory("Rent", parent: home)
        let food = makeCategory("Food")
        let result = StatsAggregator.breakdown(
            transactions: [
                tx(.expense, minor: 75_000, category: home.id, subcategory: rent.id),
                tx(.expense, minor: 3_000, category: home.id),
                tx(.expense, minor: 13_000, category: food.id),
            ],
            categories: [home, rent, food], kind: .expense, currency: .pln,
            filter: StatsFilter(categoryIds: [home.id]), expanded: [home.id]
        )
        XCTAssertEqual(result.slices.map(\.name), ["Home", "Rent", "Home"],
                       "parent, its child and the remainder — Food is filtered")
        XCTAssertEqual(result.slices[0].amountMinor, 78_000, "the child is counted together with the parent")
        XCTAssertEqual(result.slices[0].share, 1, accuracy: 0.0001,
                       "after filtering shares are computed from the filtered total")
    }

    /// The importer puts the child id straight into `categoryId`, leaving
    /// `subcategoryId` empty. Reading the stored pair instead of
    /// `effectiveCategoryId` loses exactly those rows — and they are the majority.
    func testCategoryFilterMatchesTheImportersChildInCategoryIdShape() {
        let home = makeCategory("Home")
        let rent = makeCategory("Rent", parent: home)
        let imported = tx(.expense, minor: 75_000, category: rent.id)
        XCTAssertNil(imported.subcategoryId, "importer shape: the child sits in categoryId")

        let result = StatsAggregator.breakdown(
            transactions: [imported], categories: [home, rent],
            kind: .expense, currency: .pln,
            filter: StatsFilter(categoryIds: [home.id]), expanded: []
        )
        XCTAssertEqual(result.slices.map(\.amountMinor), [75_000],
                       "the parent filter caught the imported child")
    }

    /// The "Uncategorized" row in the breakdown carries a real amount, so
    /// filtering by it must find transactions with no category at all.
    func testCategoryFilterOnUncategorizedMatchesRowsWithNoCategoryAtAll() {
        let food = makeCategory("Food")
        let result = StatsAggregator.breakdown(
            transactions: [
                tx(.expense, minor: 500, category: nil),
                tx(.expense, minor: 900, category: food.id),
            ],
            categories: [food], kind: .expense, currency: .pln,
            filter: StatsFilter(categoryIds: [Rolyn.Category.uncategorizedId]), expanded: []
        )
        XCTAssertEqual(result.slices.map(\.categoryId), [Rolyn.Category.uncategorizedId])
        XCTAssertEqual(result.slices.map(\.amountMinor), [500])
    }

    /// An empty set of categories means "nothing selected", and it must produce
    /// an empty screen, not silently turn into "all categories".
    func testAnEmptyCategorySetMatchesNothing() {
        let food = makeCategory("Food")
        let result = StatsAggregator.breakdown(
            transactions: [tx(.expense, minor: 900, category: food.id)],
            categories: [food], kind: .expense, currency: .pln,
            filter: StatsFilter(categoryIds: []), expanded: []
        )
        XCTAssertTrue(result.slices.isEmpty, "nothing is selected — we show nothing")
    }

    // MARK: - StatsFilter: fields together

    /// Fields combine with AND, not OR: a row must satisfy all three conditions
    /// at once, otherwise the filter widens the selection instead of narrowing it.
    func testFilterFieldsCombineAsAnd() {
        let home = makeCategory("Home")
        let rent = makeCategory("Rent", parent: home)
        let food = makeCategory("Food")
        let otherAccount = UUID()
        let wanted = tx(.expense, minor: 60_000, category: rent.id)
        let filter = StatsFilter(
            accountIds: [accountId], categoryIds: [home.id], minAmountMinor: 50_000
        )

        let result = StatsAggregator.breakdown(
            transactions: [
                wanted,
                tx(.expense, minor: 60_000, category: rent.id, account: otherAccount), // wrong account
                tx(.expense, minor: 60_000, category: food.id),                        // wrong category
                tx(.expense, minor: 10_000, category: rent.id),                        // below threshold
            ],
            categories: [home, rent, food], kind: .expense, currency: .pln,
            filter: filter, expanded: []
        )
        XCTAssertEqual(result.slices.map(\.amountMinor), [60_000],
                       "exactly one row matched on all three fields")

        let byId = Dictionary(uniqueKeysWithValues: [home, rent, food].map { ($0.id, $0) })
        XCTAssertTrue(filter.matches(wanted, categoryById: byId))
    }

    /// An inactive filter is the absence of a filter. The default value must not
    /// change a single number on an already working screen.
    func testAnInactiveFilterChangesNothing() {
        let home = makeCategory("Home")
        let rent = makeCategory("Rent", parent: home)
        let transactions = [
            tx(.expense, minor: 75_000, category: rent.id),
            tx(.expense, minor: 3_000, category: home.id),
        ]
        let unfiltered = StatsAggregator.breakdown(
            transactions: transactions, categories: [home, rent],
            kind: .expense, currency: .pln, expanded: [home.id]
        )
        let explicit = StatsAggregator.breakdown(
            transactions: transactions, categories: [home, rent],
            kind: .expense, currency: .pln, filter: .all, expanded: [home.id]
        )
        XCTAssertEqual(unfiltered, explicit, "StatsFilter.all is the same call as with no filter")
    }

    /// A filtered-out row dropped by the user's choice, not because of currency.
    /// Reporting "N transactions in EUR not counted" for it calls a loss
    /// something the screen never lost.
    func testRowsRemovedByTheFilterAreNotReportedAsForeign() {
        let food = makeCategory("Food")
        let other = UUID()
        let result = StatsAggregator.breakdown(
            transactions: [
                tx(.expense, minor: 900, category: food.id, currency: .eur, account: other),
                tx(.expense, minor: 100, category: food.id),
            ],
            categories: [food], kind: .expense, currency: .pln,
            filter: StatsFilter(accountIds: [accountId]), expanded: []
        )
        XCTAssertTrue(result.skipped.isEmpty,
                      "the euro row was removed by the account filter, not lost by currency")
        XCTAssertEqual(result.slices.map(\.amountMinor), [100])
    }

    // MARK: - Cashflow: the cheap path and the honest one

    /// The main safety net for the cheap path. As long as the filter does not go
    /// below the account, reducing daily aggregates and reducing transactions
    /// must produce a bit-identical `Cashflow` — otherwise the view model changes
    /// the on-screen numbers just by picking a path.
    func testBothCashflowPathsAgreeWhenTheFilterDoesNotDiscriminateBelowTheAccount() {
        let food = makeCategory("Food")
        let secondAccount = UUID()
        let transactions = [
            tx(.expense, minor: 12_000, category: food.id, on: 0),
            tx(.expense, minor: 3_500, category: food.id, on: 0),
            tx(.income, minor: 400_000, category: nil, on: 1),
            tx(.expense, minor: 7_700, category: food.id, account: secondAccount, on: 2),
            // A transfer between own accounts: in the daily aggregate it lives in
            // a separate field and never reaches the chart in any currency.
            tx(.transfer(toAccountId: secondAccount), minor: 100_000, category: nil, on: 1),
            tx(.transfer(toAccountId: secondAccount), minor: 55_000, category: nil,
               currency: .eur, on: 2),
            // One foreign row per (day, account, currency): in this shape
            // "skipped" is counted the same on both sides.
            tx(.expense, minor: 9_900, category: food.id, currency: .eur, on: 3),
            tx(.expense, minor: 8_800, category: food.id, currency: .usd, on: 4),
        ]
        let range = day(0)...day(5)
        let folded = summaries(from: transactions)

        for (label, filter) in [
            ("no filter", StatsFilter.all),
            ("both accounts are listed", StatsFilter(accountIds: [accountId, secondAccount])),
            ("only the main account", StatsFilter(accountIds: [accountId])),
        ] {
            for granularity in [StatsAggregator.Granularity.day, .week, .month] {
                let cheap = StatsAggregator.cashflow(
                    summaries: folded, in: range, currency: .pln,
                    granularity: granularity, filter: filter, calendar: calendar
                )
                let honest = StatsAggregator.cashflow(
                    transactions: transactions, categories: [food], in: range, currency: .pln,
                    granularity: granularity, filter: filter, calendar: calendar
                )
                XCTAssertEqual(cheap, honest,
                               "\(label), granularity \(granularity): the paths diverged")
            }
        }
    }

    /// This equality is why the transaction path exists: the daily aggregate
    /// cannot answer a category filter, but transactions can.
    func testTransactionCashflowAnswersACategoryFilterTheSummariesPathCannot() {
        let home = makeCategory("Home")
        let rent = makeCategory("Rent", parent: home)
        let food = makeCategory("Food")
        let transactions = [
            tx(.expense, minor: 75_000, category: rent.id, on: 0),
            tx(.expense, minor: 13_000, category: food.id, on: 0),
            tx(.income, minor: 500_000, category: nil, on: 1),
        ]
        let flow = StatsAggregator.cashflow(
            transactions: transactions, categories: [home, rent, food],
            in: day(0)...day(2), currency: .pln, granularity: .day,
            filter: StatsFilter(categoryIds: [home.id]), calendar: calendar
        )
        XCTAssertEqual(flow.totalExpenseMinor, 75_000, "only what sits under Home")
        XCTAssertEqual(flow.totalIncomeMinor, 0, "uncategorised income did not match the filter")
        XCTAssertEqual(flow.bars.count, 3, "the period's empty days stayed in place")
    }

    /// An amount threshold is the second question the aggregate cannot answer.
    func testTransactionCashflowAnswersAMinimumAmountFilter() {
        let food = makeCategory("Food")
        let flow = StatsAggregator.cashflow(
            transactions: [
                tx(.expense, minor: 100_000, category: food.id, on: 0),
                tx(.expense, minor: 999, category: food.id, on: 0),
                tx(.income, minor: 250_000, category: nil, on: 1),
            ],
            categories: [food], in: day(0)...day(1), currency: .pln,
            granularity: .day, filter: StatsFilter(minAmountMinor: 100_000), calendar: calendar
        )
        XCTAssertEqual(flow.totalExpenseMinor, 100_000)
        XCTAssertEqual(flow.totalIncomeMinor, 250_000, "income also passes the threshold by absolute value")
    }

    /// A transfer between own accounts neither spends nor earns: the daily
    /// aggregate keeps it in a separate field, and the transaction path must too.
    func testTransactionCashflowNeverDrawsATransfer() {
        let flow = StatsAggregator.cashflow(
            transactions: [tx(.transfer(toAccountId: UUID()), minor: 300_000, category: nil, on: 0)],
            categories: [], in: day(0)...day(1), currency: .pln,
            granularity: .day, calendar: calendar
        )
        XCTAssertEqual(flow.totalExpenseMinor, 0)
        XCTAssertEqual(flow.totalIncomeMinor, 0)
        XCTAssertTrue(flow.skipped.isEmpty)
    }

    /// A euro transfer on a zloty screen is not lost money: the chart shows no
    /// transfers in any currency. An "N transactions in EUR not counted" banner
    /// here would call a loss something that never happened.
    func testAForeignTransferIsNotReportedAsMoneyTheChartLost() {
        let transfer = tx(.transfer(toAccountId: UUID()), minor: 300_000,
                          category: nil, currency: .eur, on: 0)
        let range = day(0)...day(1)

        let honest = StatsAggregator.cashflow(
            transactions: [transfer], categories: [], in: range,
            currency: .pln, granularity: .day, calendar: calendar
        )
        let cheap = StatsAggregator.cashflow(
            summaries: summaries(from: [transfer]), in: range,
            currency: .pln, granularity: .day, calendar: calendar
        )
        XCTAssertTrue(honest.skipped.isEmpty, "the transaction path is silent")
        XCTAssertTrue(cheap.skipped.isEmpty, "the aggregate path too: the row has neither income nor expense")
        XCTAssertEqual(cheap, honest)
    }

    /// A foreign currency that would actually appear on the chart must be
    /// counted the same on the transaction path as on the aggregate path.
    func testTransactionCashflowReportsForeignRowsItDropped() {
        let food = makeCategory("Food")
        let flow = StatsAggregator.cashflow(
            transactions: [
                tx(.expense, minor: 900, category: food.id, currency: .eur, on: 0),
                tx(.income, minor: 700, category: nil, currency: .usd, on: 1),
                tx(.expense, minor: 100, category: food.id, on: 1),
            ],
            categories: [food], in: day(0)...day(2), currency: .pln,
            granularity: .day, calendar: calendar
        )
        XCTAssertEqual(flow.skipped.count, 2)
        XCTAssertEqual(flow.skipped.currencyCodes, ["EUR", "USD"])
        XCTAssertEqual(flow.totalExpenseMinor, 100)
    }

    /// A transaction outside the period does not enter a bucket — otherwise the
    /// chart total would stop matching the period label above it.
    func testTransactionCashflowIgnoresRowsOutsideThePeriod() {
        let food = makeCategory("Food")
        let flow = StatsAggregator.cashflow(
            transactions: [
                tx(.expense, minor: 1_000, category: food.id, on: -5),
                tx(.expense, minor: 2_000, category: food.id, on: 1),
                tx(.expense, minor: 4_000, category: food.id, on: 9),
            ],
            categories: [food], in: day(0)...day(2), currency: .pln,
            granularity: .day, calendar: calendar
        )
        XCTAssertEqual(flow.totalExpenseMinor, 2_000)
        XCTAssertEqual(flow.bars.count, 3)
    }

    // MARK: - Merchant breakdown

    private func merchant(_ canonicalName: String, aliases: [String] = []) -> Merchant {
        Merchant(id: UUID(), canonicalName: canonicalName, aliases: aliases)
    }

    /// The merchant list is read top to bottom, so the order is descending by
    /// amount. Two equal totals must not swap on every refresh: dictionary order
    /// is unstable, so ties break by row id.
    func testMerchantBreakdownRanksByAmountWithADeterministicTie() {
        let biedronka = merchant("Biedronka")
        let zabka = merchant("Żabka")
        let orlen = merchant("Orlen")
        let transactions = [
            tx(.expense, minor: 5_000, category: nil, merchant: zabka.id),
            tx(.expense, minor: 30_000, category: nil, merchant: biedronka.id),
            tx(.expense, minor: 5_000, category: nil, merchant: orlen.id),
        ]
        let expectedTie = [zabka.id, orlen.id]
            .map(\.uuidString).sorted()

        for attempt in 1...5 {
            let result = StatsAggregator.merchantBreakdown(
                transactions: transactions, merchants: [biedronka, zabka, orlen],
                categories: [], currency: .pln
            )
            XCTAssertEqual(result.slices.map(\.name).first, "Biedronka",
                           "the largest amount first, attempt \(attempt)")
            XCTAssertEqual(result.slices.dropFirst().map(\.id), expectedTie,
                           "with equal amounts the id sets the order, attempt \(attempt)")
        }
    }

    /// Shares and counts are what the list exists for.
    func testMerchantBreakdownCountsRowsAndShares() {
        let biedronka = merchant("Biedronka")
        let result = StatsAggregator.merchantBreakdown(
            transactions: [
                tx(.expense, minor: 6_000, category: nil, merchant: biedronka.id),
                tx(.expense, minor: 2_000, category: nil, merchant: biedronka.id),
                tx(.expense, minor: 2_000, category: nil, rawName: "Orlen"),
            ],
            merchants: [biedronka], categories: [], currency: .pln
        )
        XCTAssertEqual(result.slices[0].transactionCount, 2, "two purchases at the same merchant")
        XCTAssertEqual(result.slices[0].amountMinor, 8_000)
        XCTAssertEqual(result.slices[0].share, 0.8, accuracy: 0.0001)
        XCTAssertEqual(result.slices.reduce(0) { $0 + $1.share }, 1.0, accuracy: 0.0001)
        XCTAssertEqual(result.slices[0].merchantId, biedronka.id)
    }

    /// Transactions with no merchant are one honest row, not discarded money.
    /// Dropping them would inflate every real merchant's share: the same reason
    /// the category breakdown keeps "Uncategorized".
    func testTransactionsWithNoMerchantGetTheirOwnRowSoSharesStillSumToOne() {
        let biedronka = merchant("Biedronka")
        let result = StatsAggregator.merchantBreakdown(
            transactions: [
                tx(.expense, minor: 25_000, category: nil, merchant: biedronka.id),
                tx(.expense, minor: 50_000, category: nil),
                tx(.expense, minor: 25_000, category: nil, rawName: "   "),
            ],
            merchants: [biedronka], categories: [], currency: .pln
        )
        XCTAssertEqual(result.slices.count, 2)
        let none = result.slices.first { $0.merchantId == nil }
        XCTAssertEqual(none?.amountMinor, 75_000, "an empty bank string is also \"no merchant\"")
        XCTAssertEqual(none?.transactionCount, 2)
        XCTAssertEqual(none?.name, "No merchant")
        XCTAssertEqual(result.slices.reduce(0) { $0 + $1.share }, 1.0, accuracy: 0.0001,
                       "shares still sum to exactly 100%")
        XCTAssertEqual(result.slices.first { $0.merchantId == biedronka.id }?.share ?? 0,
                       0.25, accuracy: 0.0001,
                       "a real merchant's share is computed over the whole period")
    }

    /// The bank writes one merchant several ways: the terminal appends a store
    /// number. Normalisation already collapses them, and grouping by it is fairer
    /// than losing those rows in "no merchant".
    func testUnresolvedBankTextIsGroupedByItsNormalisedForm() {
        let result = StatsAggregator.merchantBreakdown(
            transactions: [
                tx(.expense, minor: 3_000, category: nil, rawName: "BIEDRONKA 1234"),
                tx(.expense, minor: 4_000, category: nil, rawName: "BIEDRONKA 1234"),
                tx(.expense, minor: 5_000, category: nil, rawName: "Biedronka 5678"),
            ],
            merchants: [], categories: [], currency: .pln
        )
        XCTAssertEqual(result.slices.count, 1, "three different bank strings — one merchant")
        XCTAssertEqual(result.slices[0].amountMinor, 12_000)
        XCTAssertEqual(result.slices[0].transactionCount, 3)
        XCTAssertNil(result.slices[0].merchantId, "the merchant is not in the database — text only")
        XCTAssertEqual(result.slices[0].name, "BIEDRONKA 1234",
                       "we show the most common bank spelling, not the internal key")
    }

    /// A row typed by hand or imported before the merchant existed in the
    /// database is resolved by the same `MerchantResolver` as the importer.
    /// Otherwise one merchant splits into two rows: its own and a "text" one.
    func testBankTextThatMatchesAKnownAliasJoinsThatMerchantsRow() {
        let zara = merchant("Zara", aliases: ["zara home"])
        let result = StatsAggregator.merchantBreakdown(
            transactions: [
                tx(.expense, minor: 20_000, category: nil, merchant: zara.id),
                tx(.expense, minor: 30_000, category: nil, rawName: "ZARA 4471"),
            ],
            merchants: [zara], categories: [], currency: .pln
        )
        XCTAssertEqual(result.slices.count, 1, "the bank text matched an already known merchant")
        XCTAssertEqual(result.slices[0].merchantId, zara.id)
        XCTAssertEqual(result.slices[0].name, "Zara", "the canonical name is used, not the bank's")
        XCTAssertEqual(result.slices[0].amountMinor, 50_000)
    }

    /// The same kind and currency filtering as the other reductions: income
    /// does not enter the expense list, and a foreign currency does not vanish
    /// silently.
    func testMerchantBreakdownSkipsForeignMoneyAndSaysSo() {
        let biedronka = merchant("Biedronka")
        let result = StatsAggregator.merchantBreakdown(
            transactions: [
                tx(.expense, minor: 900, category: nil, currency: .eur, merchant: biedronka.id),
                tx(.income, minor: 700, category: nil, currency: .usd, merchant: biedronka.id),
                tx(.transfer(toAccountId: UUID()), minor: 600, category: nil, currency: .usd),
                tx(.expense, minor: 100, category: nil, merchant: biedronka.id),
            ],
            merchants: [biedronka], categories: [], currency: .pln
        )
        XCTAssertEqual(result.slices.map(\.amountMinor), [100], "foreign money did not enter the slices")
        XCTAssertEqual(result.skipped.count, 1, "only the expense in the foreign currency is counted")
        XCTAssertEqual(result.skipped.currencyCodes, ["EUR"],
                       "income and transfer do not belong to the expense list")
    }

    /// The merchant list lives on the same screen as the category breakdown and
    /// must narrow with the same filter — otherwise the screen contradicts itself.
    func testMerchantBreakdownRespectsTheFilter() {
        let home = makeCategory("Home")
        let rent = makeCategory("Rent", parent: home)
        let food = makeCategory("Food")
        let landlord = merchant("Landlord")
        let biedronka = merchant("Biedronka")
        let result = StatsAggregator.merchantBreakdown(
            transactions: [
                tx(.expense, minor: 75_000, category: rent.id, merchant: landlord.id),
                tx(.expense, minor: 13_000, category: food.id, merchant: biedronka.id),
            ],
            merchants: [landlord, biedronka], categories: [home, rent, food],
            currency: .pln, filter: StatsFilter(categoryIds: [home.id])
        )
        XCTAssertEqual(result.slices.map(\.name), ["Landlord"],
                       "the parent-category filter reached the merchant list too")
        XCTAssertEqual(result.slices[0].share, 1, accuracy: 0.0001)
    }

    /// A transaction references a merchant absent from the supplied lookup —
    /// calling it "no merchant" lies about the data: it has a merchant, its name
    /// just is not here.
    func testARowPointingAtAnUnknownMerchantIsNotCalledMerchantless() {
        let missingId = UUID()
        let result = StatsAggregator.merchantBreakdown(
            transactions: [tx(.expense, minor: 1_000, category: nil, merchant: missingId)],
            merchants: [], categories: [], currency: .pln
        )
        XCTAssertEqual(result.slices.map(\.merchantId), [missingId], "the merchant id is kept")
        XCTAssertEqual(result.slices.map(\.name), ["Unknown merchant"])
    }

    /// A period with no expenses is an empty list, not a "no merchant" row at zero.
    func testMerchantBreakdownIsEmptyWhenNothingMatches() {
        let result = StatsAggregator.merchantBreakdown(
            transactions: [tx(.income, minor: 500_000, category: nil)],
            merchants: [], categories: [], currency: .pln
        )
        XCTAssertTrue(result.slices.isEmpty)
        XCTAssertTrue(result.skipped.isEmpty)
    }

    // MARK: - Recurring rules

    private func recurringRule(
        _ name: String,
        minor: Int,
        kind: TransactionKind = .expense,
        day: Int = 1,
        currency: Currency = .pln,
        id: UUID = UUID()
    ) -> RecurringRule {
        RecurringRule(
            id: id, name: name, money: Money(amountMinor: minor, currency: currency),
            kind: kind, accountId: accountId, categoryId: nil, comment: "",
            schedule: .monthly(day: day), nextFireDate: now
        )
    }

    /// The model has exactly one schedule — `monthly(day:)` — firing once a
    /// month. So a rule's monthly cost equals its own amount, with no
    /// coefficients.
    func testAMonthlyRuleCostsItsOwnAmountEachMonth() {
        let summary = StatsAggregator.recurringSummary(
            rules: [recurringRule("Netflix", minor: 4_300, day: 12)],
            transactions: [], currency: .pln
        )
        XCTAssertEqual(summary.rules.count, 1)
        XCTAssertEqual(summary.rules[0].monthlyCostMinor, 4_300)
        XCTAssertEqual(summary.rules[0].dayOfMonth, 12, "we carry the charge day from the schedule")
        XCTAssertEqual(summary.rules[0].name, "Netflix")
        XCTAssertEqual(summary.monthlyTotalMinor, 4_300)
    }

    /// An expense can be negative — "how much per month" is always positive.
    func testRecurringCostIsTakenAsAnAbsoluteAmount() {
        let summary = StatsAggregator.recurringSummary(
            rules: [recurringRule("Rent", minor: -250_000)],
            transactions: [], currency: .pln
        )
        XCTAssertEqual(summary.rules[0].monthlyCostMinor, 250_000)
        XCTAssertEqual(summary.monthlyTotalMinor, 250_000)
    }

    /// The "per month" total is the sum of all the period's expense rules.
    func testRecurringTotalSumsEveryExpenseRule() {
        let summary = StatsAggregator.recurringSummary(
            rules: [
                recurringRule("Rent", minor: 250_000, day: 1),
                recurringRule("Netflix", minor: 4_300, day: 12),
                recurringRule("Gym", minor: 12_000, day: 20),
            ],
            transactions: [], currency: .pln
        )
        XCTAssertEqual(summary.monthlyTotalMinor, 266_300)
        XCTAssertEqual(summary.rules.map(\.monthlyCostMinor), [250_000, 12_000, 4_300],
                       "more expensive — higher")
    }

    /// Salary arrives on the same schedule but is not a subscription: adding it
    /// to the bills would give a meaningless "monthly expense".
    func testIncomeRulesAreNotACost() {
        let summary = StatsAggregator.recurringSummary(
            rules: [
                recurringRule("Salary", minor: 1_000_000, kind: .income, day: 10),
                recurringRule("Netflix", minor: 4_300, day: 12),
            ],
            transactions: [], currency: .pln
        )
        XCTAssertEqual(summary.rules.map(\.name), ["Netflix"])
        XCTAssertEqual(summary.monthlyTotalMinor, 4_300)
    }

    /// A euro subscription on a zloty screen is the worst row to lose silently:
    /// the monthly total is understated with no explanation.
    func testForeignCurrencyRulesAreSkippedAndReported() {
        let summary = StatsAggregator.recurringSummary(
            rules: [
                recurringRule("Spotify", minor: 1_099, currency: .eur),
                recurringRule("Netflix", minor: 4_300),
            ],
            transactions: [], currency: .pln
        )
        XCTAssertEqual(summary.monthlyTotalMinor, 4_300)
        XCTAssertEqual(summary.skipped.count, 1)
        XCTAssertEqual(summary.skipped.currencyCodes, ["EUR"])
    }

    /// The share is computed from what the rules actually charged inside the
    /// period (`RecurringEngine` sets `recurringRuleId`), not by dividing the
    /// monthly total by the period: on a weekly window that would give hundreds
    /// of percent.
    func testRecurringShareIsMeasuredOnTransactionsTheRulesGenerated() {
        let netflixId = UUID()
        let summary = StatsAggregator.recurringSummary(
            rules: [recurringRule("Netflix", minor: 4_300, id: netflixId)],
            transactions: [
                tx(.expense, minor: 4_300, category: nil, rule: netflixId),
                tx(.expense, minor: 15_700, category: nil),
                tx(.income, minor: 500_000, category: nil),
                tx(.transfer(toAccountId: UUID()), minor: 100_000, category: nil),
            ],
            currency: .pln
        )
        XCTAssertEqual(summary.periodSpendingMinor, 20_000, "income and transfer are not spending")
        XCTAssertEqual(summary.periodRecurringMinor, 4_300)
        XCTAssertEqual(summary.periodShare, 0.215, accuracy: 0.0001)
    }

    /// A period with no spending is zero, not a division by zero.
    func testRecurringShareIsZeroWhenThePeriodSpentNothing() {
        let summary = StatsAggregator.recurringSummary(
            rules: [recurringRule("Netflix", minor: 4_300)],
            transactions: [], currency: .pln
        )
        XCTAssertEqual(summary.periodShare, 0)
        XCTAssertEqual(summary.periodSpendingMinor, 0)
    }

    /// A foreign currency must not quietly disappear from the share's denominator either.
    func testForeignSpendingIsReportedRatherThanSilentlyLeavingTheShare() {
        let summary = StatsAggregator.recurringSummary(
            rules: [],
            transactions: [
                tx(.expense, minor: 10_000, category: nil),
                tx(.expense, minor: 900, category: nil, currency: .eur),
            ],
            currency: .pln
        )
        XCTAssertEqual(summary.periodSpendingMinor, 10_000)
        XCTAssertEqual(summary.skipped.count, 1)
        XCTAssertEqual(summary.skipped.currencyCodes, ["EUR"])
    }

    /// Two rules with an equal price must not swap places between loads.
    func testRecurringRulesWithEqualCostKeepADeterministicOrder() {
        let first = UUID()
        let second = UUID()
        let expected = [first, second].sorted { $0.uuidString < $1.uuidString }

        for attempt in 1...5 {
            let summary = StatsAggregator.recurringSummary(
                rules: [
                    recurringRule("A", minor: 4_300, id: first),
                    recurringRule("B", minor: 4_300, id: second),
                ],
                transactions: [], currency: .pln
            )
            XCTAssertEqual(summary.rules.map(\.ruleId), expected,
                           "with equal price the id sets the order, attempt \(attempt)")
        }
    }
}

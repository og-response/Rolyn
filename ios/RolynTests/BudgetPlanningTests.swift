import XCTest
@testable import Rolyn

final class BudgetPlanningTests: XCTestCase {
    private let pln = Currency.pln
    private let account = UUID()
    private let food = UUID()
    private let coffee = UUID()
    private let transport = UUID()

    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Warsaw") ?? .gmt
        return calendar
    }()

    private var categories: [Rolyn.Category] {
        [
            Rolyn.Category(id: food, name: "Food", icon: "fork.knife", colorHex: 0xFFC432),
            Rolyn.Category(id: coffee, name: "Coffee", icon: "cup.and.saucer.fill", colorHex: 0x8B5E3C, parentId: food),
            Rolyn.Category(id: transport, name: "Transport", icon: "tram.fill", colorHex: 0x1D6FE8),
        ]
    }

    private func date(_ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: 12)) ?? .distantPast
    }

    private func month(_ month: Int) -> ClosedRange<Date> {
        let start = calendar.startOfDay(for: date(month, 1))
        let next = calendar.date(byAdding: .month, value: 1, to: start) ?? start
        return start...next.addingTimeInterval(-1)
    }

    private func rule(_ major: Int, category: UUID?, on day: Date, kind: TransactionKind = .expense) -> RecurringRule {
        RecurringRule(
            id: UUID(), name: "Bill", money: Money(amountMinor: major * 100, currency: pln), kind: kind,
            accountId: account, categoryId: category, comment: "",
            schedule: .monthly(day: calendar.component(.day, from: day)), nextFireDate: day
        )
    }

    private func expense(_ major: Int, category: UUID?, on day: Date) -> Rolyn.Transaction {
        Rolyn.Transaction(
            id: UUID(), money: Money(amountMinor: major * 100, currency: pln), kind: .expense, date: day,
            accountId: account, categoryId: category, comment: "", needsReview: false, recurringRuleId: nil
        )
    }

    private func progress(
        limit: Int, spent: Int, rules: [RecurringRule], today: Date
    ) throws -> BudgetEngine.Progress {
        let range = month(1)
        let budget = Budget(id: UUID(), categoryId: food, limit: Money(amountMinor: limit * 100, currency: pln))
        return try XCTUnwrap(BudgetEngine.progress(
            budgets: [budget], transactions: [expense(spent, category: food, on: date(1, 2))], categories: categories,
            range: range, now: today, calendar: calendar,
            planned: PlannedExpense.upcoming(rules, range: range, now: today, calendar: calendar)
        ).first)
    }

    func testPaymentsToComeAreTakenOutOfTheDailyAmount() throws {
        let result = try progress(
            limit: 400, spent: 100, rules: [rule(80, category: coffee, on: date(1, 25))], today: date(1, 21)
        )
        XCTAssertEqual(result.remainingMinor, 300_00)
        XCTAssertEqual(result.dueMinor, 80_00)
        XCTAssertEqual(result.dueDates, [calendar.startOfDay(for: date(1, 25))])
        XCTAssertEqual(result.dailyAllowanceMinor, 220_00 / 11)
        XCTAssertEqual(result.dueRatio, 0.45, accuracy: 0.001)
    }

    func testOnlyExpensesOfTheSameCategoryLeftInThePeriodAreDue() throws {
        let result = try progress(limit: 400, spent: 100, rules: [
            rule(50, category: transport, on: date(1, 25)),
            rule(60, category: food, on: date(2, 5)),
            rule(70, category: food, on: date(1, 25), kind: .income),
            rule(10, category: nil, on: date(1, 25)),
        ], today: date(1, 21))
        XCTAssertEqual(result.dueMinor, 0)
        XCTAssertEqual(result.dueRatio, 0)
        XCTAssertEqual(result.dailyAllowanceMinor, 300_00 / 11)
    }

    func testAPaymentLargerThanWhatIsLeftLeavesNothingADay() throws {
        let result = try progress(
            limit: 400, spent: 100, rules: [rule(900, category: food, on: date(1, 25))], today: date(1, 21)
        )
        XCTAssertEqual(result.dailyAllowanceMinor, 0)
        XCTAssertEqual(result.dueRatio, 1)
        XCTAssertFalse(result.isOver)
    }

    func testAClosedPeriodHasNoPaymentsToCome() {
        let rules = [rule(80, category: food, on: date(1, 25))]
        XCTAssertTrue(PlannedExpense.upcoming(rules, range: month(1), now: date(2, 3), calendar: calendar).isEmpty)
    }

    private func history(_ transactions: [Rolyn.Transaction]) -> SpendingHistory {
        SpendingHistory(
            ranges: [month(1), month(2), month(3)], transactions: transactions, categories: categories,
            currency: pln, calendar: calendar, rates: .empty
        )
    }

    func testHistoryAddsSubcategoriesAndLeavesTheCurrentMonthOutOfTheAverage() {
        let history = history([
            expense(100, category: food, on: date(1, 5)), expense(50, category: coffee, on: date(1, 31)),
            expense(250, category: food, on: date(2, 1)), expense(900, category: food, on: date(3, 2)),
            expense(30, category: transport, on: date(2, 9)),
        ])
        XCTAssertEqual(history.spent(on: food), [150_00, 250_00, 900_00])
        XCTAssertEqual(history.averageMinor(on: food), 200_00)
        XCTAssertEqual(history.averageMinor(on: transport), 15_00)
    }

    func testMonthsBeforeTheFirstOperationDoNotLowerTheAverage() {
        let history = history([expense(250, category: food, on: date(2, 1))])
        XCTAssertEqual(history.spent(on: food), [250_00, 0])
        XCTAssertEqual(history.averageMinor(on: food), 250_00)
        XCTAssertNil(self.history([]).averageMinor(on: food))
        XCTAssertEqual(self.history([]).months.count, 1)
    }

    func testTheLimitStepsToRoundNumbersAndBack() {
        XCTAssertEqual(LimitStep.raised(400_00, unit: 100, averageMinor: nil), 410_00)
        XCTAssertEqual(LimitStep.raised(289_50, unit: 100, averageMinor: nil), 290_00)
        XCTAssertEqual(LimitStep.lowered(289_50, unit: 100), 280_00)
        XCTAssertEqual(LimitStep.raised(1_000_00, unit: 100, averageMinor: nil), 1_100_00)
        XCTAssertEqual(LimitStep.lowered(1_000_00, unit: 100), 990_00)
        XCTAssertEqual(LimitStep.lowered(1_00, unit: 100), 1_00)
        XCTAssertEqual(LimitStep.lowered(2_00, unit: 100), 1_00)
        XCTAssertEqual(LimitStep.raised(5_000, unit: 1, averageMinor: nil), 5_100)
    }

    func testTheFirstStepFromZeroIsTheUsualSpending() {
        XCTAssertEqual(LimitStep.raised(0, unit: 100, averageMinor: 391_50), 400_00)
        XCTAssertEqual(LimitStep.raised(0, unit: 100, averageMinor: 390_00), 390_00)
        XCTAssertEqual(LimitStep.raised(0, unit: 100, averageMinor: nil), 100_00)
        XCTAssertEqual(LimitStep.raised(0, unit: 100, averageMinor: 0), 100_00)
    }
}

@MainActor
final class BudgetsScreenTests: XCTestCase {
    private var restore: () -> Void = {}

    override func setUp() async throws {
        let settings = AppSettings.shared
        let old = (settings.mainCurrency, settings.homeShowsAllAccounts, settings.selectedWorkspaceId,
                   settings.selectedAccountId, settings.startDayOfMonth)
        restore = {
            settings.mainCurrency = old.0; settings.homeShowsAllAccounts = old.1
            settings.selectedWorkspaceId = old.2; settings.selectedAccountId = old.3
            settings.startDayOfMonth = old.4
        }
        settings.homeShowsAllAccounts = true
        settings.selectedWorkspaceId = nil
        settings.startDayOfMonth = 1
    }

    override func tearDown() async throws { restore() }

    private func model(spent: [(minor: Int, monthsAgo: Int)], due: Int? = nil) async throws -> BudgetsViewModel {
        let deps = AppDependencies(inMemory: true)
        let store = try await deps.bootstrap()
        let accountStore: any AccountStore = store
        let categoryStore: any CategoryStore = store
        let ruleStore: any RecurringRuleStore = store
        let account = try await accountStore.all()[0]
        let category = try await categoryStore.all(workspaceId: account.workspaceId)[0]
        let now = deps.clock.now
        try await store.saveBudget(Budget(id: UUID(), workspaceId: account.workspaceId, categoryId: category.id,
                                          limit: Money(amountMinor: 100_000, currency: account.currency)))
        try await store.save(spent.map { part in
            Rolyn.Transaction(
                id: UUID(), money: Money(amountMinor: part.minor, currency: account.currency), kind: .expense,
                date: StatsPeriod.thisMonth.range(offset: -part.monthsAgo, now: now, settings: AppSettings.shared.periodSettings).lowerBound,
                accountId: account.id, categoryId: category.id, comment: "", needsReview: false, recurringRuleId: nil
            )
        })
        if let due {
            try await ruleStore.save(RecurringRule(
                id: UUID(), name: "Bill", money: Money(amountMinor: due, currency: account.currency), kind: .expense,
                accountId: account.id, categoryId: category.id, comment: "",
                schedule: .monthly(day: Calendar.current.component(.day, from: now)), nextFireDate: now
            ))
        }
        let model = BudgetsViewModel(deps: deps)
        await model.load()
        return model
    }

    func testAPaymentToComeIsNamedOnTheRowAndOnTheRing() async throws {
        let model = try await model(spent: [(500, 0)], due: 12_000)
        let row = try XCTUnwrap(model.rows.first), overview = try XCTUnwrap(model.overview)
        XCTAssertTrue(try XCTUnwrap(row.dueText).contains(" due "))
        XCTAssertFalse(row.isDuePastLimit)
        XCTAssertEqual(row.dueRatio, 0.125, accuracy: 0.001)
        XCTAssertEqual(overview.dueRatio, 0.125, accuracy: 0.001)
        XCTAssertEqual(overview.leftMinor, 99_500)
        XCTAssertNotNil(overview.dueText)
    }

    func testAPaymentPastTheLimitIsMarkedAndLeavesNothingADay() async throws {
        let model = try await model(spent: [(500, 0)], due: 150_000)
        let row = try XCTUnwrap(model.rows.first)
        XCTAssertTrue(row.isDuePastLimit)
        XCTAssertEqual(row.dueRatio, 1)
        XCTAssertTrue(try XCTUnwrap(model.overview?.perDayText).hasPrefix("0"))
    }

    func testAnEarlierMonthIsClosed() async throws {
        let model = try await model(spent: [(500, 0), (40_000, 1), (120_000, 2)], due: 12_000)
        XCTAssertTrue(model.isCurrentPeriod)
        XCTAssertNotNil(model.todayPace)
        await model.shiftPeriod(1)
        XCTAssertTrue(model.isCurrentPeriod, "There is nothing after the current month")

        let current = model.periodTitle
        await model.shiftPeriod(-1)
        XCTAssertNotEqual(model.periodTitle, current)
        XCTAssertEqual(model.overview?.leftMinor, 60_000)
        XCTAssertNil(model.overview?.perDayText)
        XCTAssertNil(model.rows.first?.perDayText)
        XCTAssertNil(model.rows.first?.dueText)
        XCTAssertEqual(model.paceRatio, 1)
        XCTAssertNil(model.todayPace, "A closed month has no today")
        XCTAssertEqual(model.sections.map(\.title), ["Within the limit"])

        await model.shiftPeriod(-1)
        XCTAssertEqual(model.sections.map(\.id), [.over])
        XCTAssertEqual(model.overview?.isOver, true)
    }

    func testBudgetsAreGroupedByPace() async throws {
        let model = try await model(spent: [(99_900, 0)])
        let isLastDay = model.paceRatio >= 0.999
        XCTAssertEqual(model.sections.map(\.id), [isLastDay ? .steady : .fast])
        XCTAssertEqual(model.sections.flatMap(\.rows).map(\.id), model.rows.map(\.id))
    }
}

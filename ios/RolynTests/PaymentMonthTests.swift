import XCTest
@testable import Rolyn

final class PaymentMonthTests: XCTestCase {
    private let settings = PeriodSettings.default
    private var calendar: Calendar { settings.calendar() }

    private func date(_ month: Int, _ day: Int, year: Int = 2026) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    private func subscription(_ name: String, from first: Date, cadence: Subscription.Cadence = .monthly) -> Subscription {
        Subscription(name: name, amount: Money(amountMinor: 1_000, currency: .pln), cadence: cadence,
                     nextChargeDate: first, colorHex: 0)
    }

    private func rule(day: Int, next: Date) -> RecurringRule {
        RecurringRule(id: UUID(), name: "Rent", money: Money(amountMinor: 1_000, currency: .pln), kind: .expense,
                      accountId: UUID(), categoryId: nil, comment: "", schedule: .monthly(day: day), nextFireDate: next)
    }

    private func month(
        _ charges: [ScheduledCharge], recorded: Int = 0, now: Date, settings: PeriodSettings = .default
    ) -> PaymentMonth {
        PaymentMonth(charges: charges, recordedCount: recorded,
                     range: StatsPeriod.thisMonth.range(now: now, settings: settings), now: now, calendar: calendar)
    }

    private func charge(_ subscription: Subscription) -> ScheduledCharge {
        ScheduledCharge(subscription, calendar: calendar)
    }

    func testPaymentsBeforeTodayHavePassedAndTodayIsStillLeft() {
        let result = month([
            charge(subscription("Music", from: date(3, 5))),
            charge(subscription("Cloud", from: date(3, 16))),
            charge(subscription("Gym", from: date(3, 28))),
        ], now: date(12, 16))
        XCTAssertEqual(result.left.map(\.date), [date(12, 16), date(12, 28)])
        XCTAssertEqual(result.passedCount, 1)
        XCTAssertEqual(result.count, 3)
    }

    func testARecordedPaymentCountsOnceAndMovesToTheNextMonth() {
        let result = month([ScheduledCharge(rule(day: 10, next: date(1, 10, year: 2027)))], recorded: 1, now: date(12, 16))
        XCTAssertTrue(result.left.isEmpty)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.following.map(\.date), [date(1, 10, year: 2027)])
    }

    func testAPaymentThatStartsNextMonthIsNotPartOfThisOne() {
        let result = month([charge(subscription("New", from: date(1, 5, year: 2027)))], now: date(12, 16))
        XCTAssertEqual(result.count, 0)
        XCTAssertEqual(result.following.map(\.date), [date(1, 5, year: 2027)])
    }

    func testAYearlyPaymentBelongsOnlyToItsMonth() {
        let insurance = charge(subscription("Insurance", from: date(4, 20, year: 2025), cadence: .yearly))
        XCTAssertEqual(month([insurance], now: date(4, 2)).left.map(\.date), [date(4, 20)])
        XCTAssertEqual(month([insurance], now: date(5, 2)).count, 0)
    }

    func testTheLastDayOfAMonthIsIncludedAndDay31IsMovedBack() {
        let result = month([ScheduledCharge(rule(day: 31, next: date(1, 31)))], now: date(2, 3))
        XCTAssertEqual(result.left.map(\.date), [date(2, 28)])
        XCTAssertEqual(result.following.map(\.date), [date(3, 31)])
    }

    func testAMonthThatStartsOnAnotherDay() {
        let result = month(
            [charge(subscription("Music", from: date(3, 9))), charge(subscription("Gym", from: date(3, 12)))],
            now: date(12, 11), settings: PeriodSettings(firstWeekday: 2, startDayOfMonth: 10)
        )
        XCTAssertEqual(result.left.map(\.date), [date(12, 12), date(1, 9, year: 2027)])
        XCTAssertEqual(result.passedCount, 0)
    }
}

@MainActor
final class PlanDataTests: XCTestCase {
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

    private func overview(spentMinor: Int) async throws -> (BudgetsViewModel.Overview, BudgetsViewModel.Row) {
        let deps = AppDependencies(inMemory: true)
        let store = try await deps.bootstrap()
        let accountStore: any AccountStore = store
        let categoryStore: any CategoryStore = store
        let account = try await accountStore.all()[0]
        let category = try await categoryStore.all(workspaceId: account.workspaceId)[0]
        try await store.saveBudget(Budget(id: UUID(), workspaceId: account.workspaceId, categoryId: category.id,
                                          limit: Money(amountMinor: 100_000, currency: account.currency)))
        try await store.save([Transaction(
            id: UUID(), money: Money(amountMinor: spentMinor, currency: account.currency), kind: .expense,
            date: deps.clock.now, accountId: account.id, categoryId: category.id, comment: "", needsReview: false,
            recurringRuleId: nil
        )])
        let model = BudgetsViewModel(deps: deps)
        await model.load()
        return (try XCTUnwrap(model.overview), try XCTUnwrap(model.rows.first))
    }

    func testBudgetsUnderTheLimitShowWhatIsLeftAndThePace() async throws {
        let (overview, row) = try await overview(spentMinor: 500)
        XCTAssertEqual(overview.leftMinor, 99_500)
        XCTAssertFalse(overview.isOver)
        XCTAssertNil(overview.overText)
        XCTAssertEqual(overview.paceText, "On pace")
        XCTAssertNotNil(overview.perDayText)
        XCTAssertEqual(row.overshoot, 0)
    }

    func testBudgetsPastTheLimitShowHowMany() async throws {
        let (overview, row) = try await overview(spentMinor: 125_000)
        XCTAssertEqual(overview.leftMinor, -25_000)
        XCTAssertTrue(overview.isOver)
        XCTAssertEqual(overview.overText, "1 of 1 over")
        XCTAssertNil(overview.paceText)
        XCTAssertNil(overview.perDayText)
        XCTAssertEqual(overview.overshoot, 0.25, accuracy: 0.001)
        XCTAssertEqual(row.overshoot, 0.25, accuracy: 0.001)
        XCTAssertFalse(row.leftText.contains("-"))
    }

    func testAPaymentWithoutARateStaysOutOfTheTotalAndIsNamed() async throws {
        let deps = AppDependencies(inMemory: true)
        try await deps.bootstrap()
        let workspace = try await deps.activeScope().workspace.id
        for (name, currency) in [("Music", Currency.pln), ("Cloud", .pln), ("Design", .usd)] {
            try await deps.subscriptions.saveSubscription(
                Subscription(name: name, amount: Money(amountMinor: 2_000, currency: currency), cadence: .monthly,
                             nextChargeDate: deps.clock.now, colorHex: 0),
                workspaceId: workspace
            )
        }
        let model = SubscriptionsViewModel(deps: deps)
        await model.loadRecurringCharges()
        let month = try XCTUnwrap(model.month)
        XCTAssertEqual(month.totalMinor, 4_000)
        XCTAssertEqual(month.note, "Without 1 payment in USD")
        XCTAssertEqual(month.countText, "3 of 3 left")
        XCTAssertEqual(month.items.map(\.dayText), ["Today", "Today", "Today"])
    }

    private func loadPayments(
        _ currencies: [Currency], deps: AppDependencies, rates: ExchangeRateTable = .empty
    ) async throws -> SubscriptionsViewModel {
        try await deps.bootstrap()
        deps.useExchangeRates(rates)
        let workspace = try await deps.activeScope().workspace.id
        for currency in currencies {
            try await deps.subscriptions.saveSubscription(
                Subscription(name: "Music", amount: Money(amountMinor: 2_000, currency: currency), cadence: .monthly,
                             nextChargeDate: deps.clock.now, colorHex: 0),
                workspaceId: workspace
            )
        }
        let model = SubscriptionsViewModel(deps: deps)
        await model.loadRecurringCharges()
        return model
    }

    private func loadMonth(
        _ currencies: [Currency], deps: AppDependencies, rates: ExchangeRateTable = .empty
    ) async throws -> SubscriptionsViewModel.Month {
        let model = try await loadPayments(currencies, deps: deps, rates: rates)
        return try XCTUnwrap(model.month)
    }

    func testTheTotalIsInTheCurrencyOfTheBudgetsWhenMostPaymentsAreInAnother() async throws {
        let deps = AppDependencies(inMemory: true)
        let month = try await loadMonth([.usd, .usd, .pln], deps: deps, rates: .sample(now: deps.clock.now))
        let budgets = BudgetsViewModel(deps: deps)
        await budgets.load()
        XCTAssertEqual(budgets.currency, .pln)
        XCTAssertEqual(month.totalMinor, 16_600)
        XCTAssertEqual(month.totalText, Formatters.money(minor: 16_600, currency: .pln))
        XCTAssertNil(month.note)
    }

    func testTheTotalFollowsTheSelectedAccountLikeTheBudgets() async throws {
        let deps = AppDependencies(inMemory: true)
        try await deps.bootstrap()
        let workspace = try await deps.activeScope().workspace.id
        let travel = Account(
            id: UUID(), workspaceId: workspace, name: "Travel",
            iconAsset: "creditcard.fill", currency: .usd, initialBalance: .zero(.usd), sortOrder: 1
        )
        try await deps.accounts.save(travel)
        AppSettings.shared.selectedAccountId = travel.id
        let month = try await loadMonth([.usd, .pln, .pln], deps: deps, rates: .sample(now: deps.clock.now))
        let budgets = BudgetsViewModel(deps: deps)
        await budgets.load()
        XCTAssertEqual(budgets.currency, .usd)
        XCTAssertEqual(month.totalText, Formatters.money(minor: month.totalMinor, currency: .usd))
        XCTAssertNil(month.note)
    }

    func testPaymentsThatCannotBeConvertedKeepTheirOwnCurrency() async throws {
        let month = try await loadMonth([.usd, .usd], deps: AppDependencies(inMemory: true))
        XCTAssertEqual(month.totalMinor, 4_000)
        XCTAssertEqual(month.totalText, Formatters.money(minor: 4_000, currency: .usd))
        XCTAssertNil(month.note)
    }

    func testTheCostOfAllPaymentsIsInTheCurrencyOfTheBudgets() async throws {
        let deps = AppDependencies(inMemory: true)
        let model = try await loadPayments([.usd, .usd, .pln], deps: deps, rates: .sample(now: deps.clock.now))
        XCTAssertEqual(model.monthlyCostText, Formatters.money(minor: 16_600, currency: .pln))
        XCTAssertEqual(model.perYearText, Formatters.money(minor: 199_200, currency: .pln))
        XCTAssertEqual(model.totalsNote, "Totals shown in PLN")
    }

    func testTheCostNamesPaymentsWithoutARate() async throws {
        let model = try await loadPayments([.usd, .usd, .pln], deps: AppDependencies(inMemory: true))
        XCTAssertEqual(model.monthlyCostText, Formatters.money(minor: 2_000, currency: .pln))
        XCTAssertEqual(model.perYearText, Formatters.money(minor: 24_000, currency: .pln))
        XCTAssertEqual(model.totalsNote, "Without 2 payments in USD")
    }

    func testTheCostOfPaymentsInOneCurrencyNeedsNoNote() async throws {
        let home = try await loadPayments([.pln, .pln], deps: AppDependencies(inMemory: true))
        XCTAssertEqual(home.monthlyCostText, Formatters.money(minor: 4_000, currency: .pln))
        XCTAssertNil(home.totalsNote)
        let foreign = try await loadPayments([.usd, .usd], deps: AppDependencies(inMemory: true))
        XCTAssertEqual(foreign.monthlyCostText, Formatters.money(minor: 4_000, currency: .usd))
        XCTAssertNil(foreign.totalsNote)
    }

    func testNoPaymentsMeansNoMonth() async throws {
        let deps = AppDependencies(inMemory: true)
        try await deps.bootstrap()
        let model = SubscriptionsViewModel(deps: deps)
        await model.loadRecurringCharges()
        XCTAssertTrue(model.isLoaded)
        XCTAssertNil(model.month)
    }
}

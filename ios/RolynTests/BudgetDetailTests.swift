import XCTest
@testable import Rolyn

@MainActor
final class BudgetDetailTests: XCTestCase {
    private var restore: () -> Void = {}

    override func setUp() async throws {
        let settings = AppSettings.shared
        let old = (settings.homeShowsAllAccounts, settings.selectedWorkspaceId, settings.selectedAccountId,
                   settings.startDayOfMonth)
        restore = {
            settings.homeShowsAllAccounts = old.0; settings.selectedWorkspaceId = old.1
            settings.selectedAccountId = old.2; settings.startDayOfMonth = old.3
        }
        settings.homeShowsAllAccounts = true
        settings.selectedWorkspaceId = nil
        let tenDaysAgo = Calendar.current.date(byAdding: .day, value: -10, to: Date()) ?? Date()
        settings.startDayOfMonth = min(28, Calendar.current.component(.day, from: tenDaysAgo))
    }

    override func tearDown() async throws { restore() }

    private struct Fixture {
        let deps: AppDependencies
        let budget: Budget
        let accountName: String
        let elapsed: Int
        let daysLeft: Int

        @MainActor
        func model(offset: Int = 0) async -> BudgetDetailViewModel {
            let model = BudgetDetailViewModel(budgetId: budget.id, deps: deps, periodOffset: offset)
            await model.load()
            return model
        }
    }

    private func fixture(spent: [(minor: Int, monthsAgo: Int)], due: Int? = nil) async throws -> Fixture {
        let deps = AppDependencies(inMemory: true)
        let store = try await deps.bootstrap()
        let accountStore: any AccountStore = store
        let categoryStore: any CategoryStore = store
        let ruleStore: any RecurringRuleStore = store
        let account = try await accountStore.all()[0]
        let category = try await categoryStore.all(workspaceId: account.workspaceId)[0]
        let now = deps.clock.now
        let settings = AppSettings.shared.periodSettings
        let budget = Budget(id: UUID(), workspaceId: account.workspaceId, categoryId: category.id,
                            limit: Money(amountMinor: 100_000, currency: account.currency))
        try await store.saveBudget(budget)
        try await store.save(spent.map { part in
            Rolyn.Transaction(
                id: UUID(), money: Money(amountMinor: part.minor, currency: account.currency), kind: .expense,
                date: StatsPeriod.thisMonth.range(offset: -part.monthsAgo, now: now, settings: settings).lowerBound,
                accountId: account.id, categoryId: category.id, comment: "Purchase", needsReview: false, recurringRuleId: nil
            )
        })
        if let due {
            try await ruleStore.save(RecurringRule(
                id: UUID(), name: "Bill", money: Money(amountMinor: due, currency: account.currency), kind: .expense,
                accountId: account.id, categoryId: category.id, comment: "",
                schedule: .monthly(day: Calendar.current.component(.day, from: now)), nextFireDate: now
            ))
        }
        let range = StatsPeriod.thisMonth.range(offset: 0, now: now, settings: settings)
        let calendar = settings.calendar()
        let daysLeft = BudgetEngine.allowanceDays(range: range, now: now, calendar: calendar)
        let elapsed = (calendar.dateComponents([.day], from: range.lowerBound, to: calendar.startOfDay(for: now)).day ?? 0) + 1
        return Fixture(deps: deps, budget: budget, accountName: account.name, elapsed: elapsed, daysLeft: daysLeft)
    }

    func testTheCurrentMonthShowsWhatIsLeftAndWhereItLeads() async throws {
        let fixture = try await fixture(spent: [(30_000, 0)])
        let model = await fixture.model()
        let overview = try XCTUnwrap(model.overview), trend = try XCTUnwrap(model.trend)
        let projected = 30_000 + 30_000 / fixture.elapsed * (fixture.daysLeft - 1)

        XCTAssertEqual(overview.title, "Left")
        XCTAssertEqual(overview.leftMinor, 70_000)
        XCTAssertNotNil(overview.perDayText)
        XCTAssertNotNil(model.pace)
        XCTAssertEqual(trend.spentMinor, 30_000)
        XCTAssertEqual(trend.forecast.last?.valueMinor, projected)
        XCTAssertEqual(trend.isPastLimit, projected > 100_000)
        XCTAssertEqual(trend.tips.count, fixture.elapsed)
        XCTAssertEqual(trend.tips.first?.valueMinor, 30_000)
        XCTAssertNotNil(trend.endText)
        XCTAssertTrue(try XCTUnwrap(model.forecastText).hasPrefix("At this pace"))
        XCTAssertEqual(model.operations.map(\.title), ["Purchase"])
        XCTAssertTrue(try XCTUnwrap(model.operations.first).subtitle.hasSuffix(", \(fixture.accountName)"))
    }

    func testTheForecastNamesTheDayTheMoneyRunsOut() async throws {
        let model = try await fixture(spent: [(90_000, 0)]).model()
        let runsOut = try XCTUnwrap(model.trend?.runsOutText)
        XCTAssertTrue(runsOut.hasPrefix("Runs out "))
        XCTAssertEqual(model.forecastText, "At this pace it runs out on \(runsOut.dropFirst("Runs out ".count))")
    }

    func testPastTheLimitTheForecastSaysByHowMuch() async throws {
        let model = try await fixture(spent: [(120_000, 0)]).model()
        XCTAssertEqual(model.overview?.title, "Over by")
        XCTAssertNil(model.overview?.perDayText)
        XCTAssertNil(model.trend?.runsOutText)
        XCTAssertTrue(try XCTUnwrap(model.forecastText).contains(" over by "))
    }

    func testAPaymentToComeIsNamedAndLeavesLessForADay() async throws {
        let free = try await fixture(spent: [(30_000, 0)]).model()
        let model = try await fixture(spent: [(30_000, 0)], due: 50_000).model()
        XCTAssertNil(free.dueText)
        XCTAssertTrue(try XCTUnwrap(model.dueText).contains(" due "))
        XCTAssertEqual(model.overview?.leftMinor, 70_000)
        XCTAssertEqual(try XCTUnwrap(model.overview?.dueRatio), 0.8, accuracy: 0.001)
        XCTAssertNotEqual(model.overview?.perDayText, free.overview?.perDayText)
        XCTAssertEqual(
            try XCTUnwrap(model.trend?.forecast.last?.valueMinor) - XCTUnwrap(free.trend?.forecast.last?.valueMinor), 50_000
        )
    }

    func testAnEarlierMonthIsClosed() async throws {
        let fixture = try await fixture(spent: [(30_000, 0), (40_000, 1), (120_000, 2)], due: 5_000)
        let model = await fixture.model()
        let current = model.periodTitle
        XCTAssertEqual(model.history?.averageMinor, 80_000)
        await model.shiftPeriod(1)
        XCTAssertTrue(model.isCurrentPeriod, "There is nothing after the current month")

        await model.shiftPeriod(-1)
        let trend = try XCTUnwrap(model.trend)
        XCTAssertNotEqual(model.periodTitle, current)
        XCTAssertEqual(model.overview?.leftMinor, 60_000)
        XCTAssertNil(model.overview?.perDayText)
        XCTAssertNil(model.pace, "A closed month has no today")
        XCTAssertNil(model.forecastText)
        XCTAssertNil(model.dueText)
        XCTAssertTrue(trend.forecast.isEmpty)
        XCTAssertEqual(trend.scale.days.upperBound, trend.actual.last?.day)
        XCTAssertNotNil(trend.endText, "A closed month ends with what was spent")
        XCTAssertEqual(model.history?.averageMinor, 80_000)

        let older = await fixture.model(offset: -2)
        XCTAssertEqual(older.overview?.title, "Over by")
    }

    func testNothingSpentDrawsNoForecast() async throws {
        let model = try await fixture(spent: []).model()
        XCTAssertEqual(model.trend?.forecast, [])
        XCTAssertNil(model.trend?.endText)
        XCTAssertNil(model.forecastText)
        XCTAssertTrue(model.operations.isEmpty)
        XCTAssertEqual(model.history?.hasBars, false)
    }

    func testABudgetDeletedElsewhereClosesTheScreen() async throws {
        let fixture = try await fixture(spent: [(30_000, 0)])
        let model = await fixture.model()
        try await fixture.deps.activeBudgets().deleteBudget(id: fixture.budget.id)
        await model.load()
        XCTAssertTrue(model.isDeleted)

        let missing = await fixture.model()
        XCTAssertTrue(missing.didFail)
        XCTAssertFalse(missing.isDeleted)
    }
}

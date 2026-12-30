import XCTest
@testable import Rolyn

/// The screen's own decisions, run against a real in-memory store: which range
/// "All time" asks for, how wide one bar is, what a drill-in costs, and what the
/// screen says about money it had to leave out.
///
/// `StatsAggregatorTests` covers the folds themselves. What is checked here is
/// everything between the store and the strings the view renders.
@MainActor
final class StatisticsViewModelTests: XCTestCase {

    func testRefreshIDTracksTimeFrameSettings() async throws {
        let savedDay = settings.startDayOfMonth
        let savedWeekday = settings.firstWeekday
        defer {
            settings.startDayOfMonth = savedDay
            settings.firstWeekday = savedWeekday
        }
        let fixture = try await makeFixture()
        let viewModel = await makeViewModel(fixture)
        settings.startDayOfMonth = 1
        let original = viewModel.refreshID
        settings.startDayOfMonth = 18
        XCTAssertNotEqual(viewModel.refreshID, original)
        XCTAssertEqual(viewModel.refreshID.periodSettings.startDayOfMonth, 18)
        let changedMonth = viewModel.refreshID
        settings.firstWeekday = settings.firstWeekday == 1 ? 2 : 1
        XCTAssertNotEqual(viewModel.refreshID, changedMonth)
        let changedWeek = viewModel.refreshID
        settings.comparePeriods.toggle()
        XCTAssertNotEqual(viewModel.refreshID, changedWeek)

        await viewModel.selectPeriod(.thisMonth)
        await viewModel.previousPeriod()
        await viewModel.selectPeriod(.lastMonth)
        XCTAssertEqual(viewModel.periodOffset, 0)
        XCTAssertEqual(viewModel.periodRange, StatsPeriod.lastMonth.range(
            now: fixture.deps.clock.now, settings: settings.periodSettings
        ))
        settings.startDayOfMonth = 10
        await viewModel.start()
        XCTAssertEqual(viewModel.periodRange, StatsPeriod.lastMonth.range(
            now: fixture.deps.clock.now, settings: settings.periodSettings
        ))
    }

    func testOpensOnThisMonth() async throws {
        let fixture = try await makeFixture()
        let viewModel = StatisticsViewModel(deps: fixture.deps, settings: settings)
        await viewModel.start()
        XCTAssertEqual(viewModel.periodRange, StatsPeriod.thisMonth.range(
            now: fixture.deps.clock.now, settings: settings.periodSettings
        ))
        XCTAssertEqual(viewModel.periodTitle, "This month")

        await viewModel.previousPeriod()
        XCTAssertEqual(viewModel.periodTitle, StatsPeriod.thisMonth.title(
            offset: -1, now: fixture.deps.clock.now, settings: settings.periodSettings
        ))
    }

    // MARK: - Fixture

    private struct Fixture {
        let deps: AppDependencies
        let store: RolynStore
        let workspace: Workspace
        let account: Account
        var currency: Currency { account.currency }
    }

    private var settings: AppSettings { .shared }
    private var savedCompare = true
    private var savedShowsAll = true
    private var savedWorkspaceId: UUID?
    private var savedAccountId: UUID?

    override func setUp() async throws {
        try await super.setUp()
        FreeTier.isPro = { true }
        savedCompare = settings.comparePeriods
        savedShowsAll = settings.homeShowsAllAccounts
        savedWorkspaceId = settings.selectedWorkspaceId
        savedAccountId = settings.selectedAccountId
        settings.homeShowsAllAccounts = true
    }

    override func tearDown() async throws {
        FreeTier.isPro = { RevenueCatManager.shared.hasPro }
        settings.comparePeriods = savedCompare
        settings.homeShowsAllAccounts = savedShowsAll
        settings.selectedWorkspaceId = savedWorkspaceId
        settings.selectedAccountId = savedAccountId
        try await super.tearDown()
    }

    private func makeFixture() async throws -> Fixture {
        let deps = AppDependencies(inMemory: true)
        let store = try await deps.bootstrap()
        let workspace = try await (store as any WorkspaceStore).all()[0]
        let account = try await (store as any AccountStore).all(workspaceId: workspace.id)[0]
        settings.selectedWorkspaceId = workspace.id
        return Fixture(deps: deps, store: store, workspace: workspace, account: account)
    }

    private func makeViewModel(_ fixture: Fixture) async -> StatisticsViewModel {
        let viewModel = StatisticsViewModel(deps: fixture.deps, settings: settings)
        await viewModel.start()
        // Rolling, so the fixtures' daysAgo offsets land in it on any day of the month.
        await viewModel.selectPeriod(.last30Days)
        return viewModel
    }

    @discardableResult
    private func save(
        _ fixture: Fixture,
        minor: Int,
        daysAgo: Int,
        kind: TransactionKind = .expense,
        category: UUID? = nil,
        subcategory: UUID? = nil,
        currency: Currency? = nil,
        accountId: UUID? = nil,
        merchant: String? = nil,
        recurringRuleId: UUID? = nil
    ) async throws -> Transaction {
        let now = Date()
        let date = Calendar.current.date(byAdding: .day, value: -daysAgo, to: now) ?? now
        let tx = Transaction(
            id: UUID(),
            money: Money(amountMinor: minor, currency: currency ?? fixture.currency),
            kind: kind,
            date: date,
            accountId: accountId ?? fixture.account.id,
            categoryId: category,
            subcategoryId: subcategory,
            originalMerchantName: merchant,
            comment: "",
            needsReview: false,
            recurringRuleId: recurringRuleId
        )
        try await fixture.store.save(tx)
        return tx
    }

    @discardableResult
    private func saveAccount(_ fixture: Fixture, name: String) async throws -> Account {
        let account = Account(
            id: UUID(), workspaceId: fixture.workspace.id, name: name,
            iconAsset: "creditcard.fill", currency: fixture.currency,
            initialBalance: Money(amountMinor: 0, currency: fixture.currency), sortOrder: 9
        )
        try await (fixture.store as any AccountStore).save(account)
        return account
    }

    @discardableResult
    private func saveRule(
        _ fixture: Fixture,
        name: String,
        minor: Int,
        dayOfMonth: Int = 15,
        category: UUID? = nil
    ) async throws -> RecurringRule {
        let rule = RecurringRule(
            id: UUID(),
            name: name,
            money: Money(amountMinor: minor, currency: fixture.currency),
            kind: .expense,
            accountId: fixture.account.id,
            categoryId: category,
            comment: "",
            schedule: .monthly(day: dayOfMonth),
            nextFireDate: Calendar.current.date(byAdding: .day, value: 20, to: Date()) ?? Date()
        )
        try await (fixture.store as any RecurringRuleStore).save(rule)
        return rule
    }

    private func saveCategory(
        _ fixture: Fixture,
        name: String,
        parent: UUID? = nil,
        icon: String = "tag",
        colorHex: UInt32 = 0x11_22_33
    ) async throws -> Rolyn.Category {
        let category = Rolyn.Category(
            id: UUID(), workspaceId: fixture.workspace.id, name: name,
            icon: icon, colorHex: colorHex, parentId: parent
        )
        try await (fixture.store as any CategoryStore).save(category)
        return category
    }

    // MARK: - Period

    /// "All time" used to mean ±50 years around today: 36 525 buckets, a chart
    /// that could not be read and a daily average of zero. The period has to be
    /// the span the data occupies, which means asking the store for it.
    func testAllTimeCoversTheDataAndNothingElse() async throws {
        let fixture = try await makeFixture()
        try await save(fixture, minor: 10_00, daysAgo: 10)
        try await save(fixture, minor: 20_00, daysAgo: 0)

        let viewModel = await makeViewModel(fixture)
        await viewModel.selectPeriod(.allTime)

        XCTAssertEqual(viewModel.granularity, .day, "eleven days still read as daily bars")
        XCTAssertEqual(viewModel.chartBars.count, 11, "the period equals the data interval, not half a century")
        XCTAssertEqual(viewModel.chartBars.first?.expenseMinor, 10_00)
        XCTAssertEqual(viewModel.chartBars.last?.expenseMinor, 20_00)
    }

    /// A year and a half of daily bars is 500 unreadable stripes and work every
    /// frame. A long period must fold up without losing any money.
    func testALongPeriodFoldsIntoWiderBuckets() async throws {
        let fixture = try await makeFixture()
        try await save(fixture, minor: 10_00, daysAgo: 500)
        try await save(fixture, minor: 20_00, daysAgo: 0)

        let viewModel = await makeViewModel(fixture)
        await viewModel.selectPeriod(.allTime)

        XCTAssertEqual(viewModel.granularity, .month, "500 days fold into months")
        XCTAssertLessThanOrEqual(viewModel.chartBars.count, 62,
                                 "the chart has \(viewModel.chartBars.count) bars")
        XCTAssertEqual(viewModel.chartBars.reduce(0) { $0 + $1.expenseMinor }, 30_00,
                       "coarser buckets do not lose totals")
    }

    // MARK: - Bars

    /// Scrubbing the chart moves the selection every frame: if the tooltip
    /// formats money on the fly, that is exactly the regression banned here.
    func testChartBarsCarryFinishedText() async throws {
        let fixture = try await makeFixture()
        try await save(fixture, minor: 1_240_00, daysAgo: 1)

        let viewModel = await makeViewModel(fixture)

        let bar = try XCTUnwrap(viewModel.chartBars.first { $0.expenseMinor > 0 })
        XCTAssertEqual(bar.expenseText, Formatters.money(minor: 1_240_00, currency: fixture.currency))
        XCTAssertEqual(bar.incomeText, Formatters.money(minor: 0, currency: fixture.currency))
        XCTAssertTrue(viewModel.chartBars.allSatisfy { !$0.title.isEmpty },
                      "every bar has a title for the tooltip")
        XCTAssertEqual(viewModel.chartBars.map(\.start), viewModel.chartBars.map(\.start).sorted())
    }

    /// The ghost series is drawn behind the current one, so its bars must match
    /// in width and count, otherwise the two rows do not line up on the axis.
    func testPreviousBarsMatchTheCurrentGranularity() async throws {
        let fixture = try await makeFixture()
        settings.comparePeriods = true
        try await save(fixture, minor: 10_00, daysAgo: 1)
        try await save(fixture, minor: 30_00, daysAgo: 35)

        let viewModel = await makeViewModel(fixture)

        XCTAssertEqual(viewModel.chartBars.count, 30, "\"Last 30 days\" — thirty bars")
        XCTAssertEqual(viewModel.previousChartBars.count, viewModel.chartBars.count)
        XCTAssertEqual(viewModel.previousChartBars.reduce(0) { $0 + $1.expenseMinor }, 30_00,
                       "the previous period is computed, not discarded after comparison")
        let ghostEnd = try XCTUnwrap(viewModel.previousChartBars.last?.start)
        let currentStart = try XCTUnwrap(viewModel.chartBars.first?.start)
        XCTAssertLessThan(ghostEnd, currentStart, "the ghost sits strictly before the current period")
    }

    /// A period with no transactions means "nothing to draw", not "every day was
    /// zero". A full set of zero buckets reads as a stray ruler on the chart.
    func testAnEmptyPreviousPeriodDrawsNoGhostAtAll() async throws {
        let fixture = try await makeFixture()
        settings.comparePeriods = true
        try await save(fixture, minor: 10_00, daysAgo: 1)

        let viewModel = await makeViewModel(fixture)

        XCTAssertFalse(viewModel.chartBars.isEmpty, "the current period exists")
        XCTAssertTrue(viewModel.previousChartBars.isEmpty,
                      "nothing moved in the previous period — there is no ghost to show")
        XCTAssertNotNil(viewModel.comparison,
                        "the comparison stays: growth from zero is a fact too")
    }

    func testComparisonScaleIncludesLargerPreviousPeakEvenWithNoCurrentActivity() async throws {
        settings.comparePeriods = true
        let fixture = try await makeFixture()
        try await save(fixture, minor: 825_000, daysAgo: 35, kind: .income)
        let viewModel = await makeViewModel(fixture)
        XCTAssertEqual(viewModel.maxValueMinor, 825_000)
        XCTAssertTrue(viewModel.hasComparison)
        XCTAssertTrue(viewModel.chartBars.allSatisfy { $0.expenseMinor == 0 && $0.incomeMinor == 0 })

        try await save(fixture, minor: 130_000, daysAgo: 8)
        await viewModel.reload()
        XCTAssertEqual(viewModel.maxValueMinor, 825_000)

        settings.comparePeriods = false
        await viewModel.start()
        XCTAssertEqual(viewModel.maxValueMinor, 130_000)
    }

    func testComparisonOffLeavesNoGhostSeries() async throws {
        let fixture = try await makeFixture()
        settings.comparePeriods = false
        try await save(fixture, minor: 10_00, daysAgo: 1)

        let viewModel = await makeViewModel(fixture)

        XCTAssertTrue(viewModel.previousChartBars.isEmpty)
        XCTAssertNil(viewModel.comparison)
    }

    // MARK: - Insights

    /// The daily average divides by elapsed days, not by every day of the
    /// period. The caption must name the divisor actually used: "across every day
    /// of the month" on the 16th halves the average.
    func testTheDailyAverageCaptionNamesTheDivisorItActuallyUsed() async throws {
        let fixture = try await makeFixture()
        try await save(fixture, minor: 30_00, daysAgo: 4)

        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        func shifted(_ days: Int) -> Date {
            calendar.date(byAdding: .day, value: days, to: today) ?? today
        }

        let viewModel = await makeViewModel(fixture)

        await viewModel.selectPeriod(.custom(shifted(-5)...shifted(-3)))
        let finished = try XCTUnwrap(viewModel.insights.first { $0.id == "daily" })
        XCTAssertEqual(finished.caption, "Across every day of the period",
                       "the period is entirely in the past — divided by all of its days")

        await viewModel.selectPeriod(.custom(shifted(-3)...shifted(5)))
        let running = try XCTUnwrap(viewModel.insights.first { $0.id == "daily" })
        XCTAssertEqual(running.caption, "Across the days so far",
                       "the period is still running — future days are not in the divisor")
    }

    // MARK: - Drill-in

    /// Expanding a category redraws a list already in memory. The synchronous
    /// signature is the proof: a trip to the store would not fit it.
    func testExpandingACategoryAddsChildrenWithoutAQuery() async throws {
        let fixture = try await makeFixture()
        let home = try await saveCategory(fixture, name: "Home")
        let rent = try await saveCategory(fixture, name: "Rent", parent: home.id)
        try await save(fixture, minor: 75_000, daysAgo: 1, category: home.id, subcategory: rent.id)

        let viewModel = await makeViewModel(fixture)
        XCTAssertEqual(viewModel.categories.map(\.name), ["Home"])
        XCTAssertTrue(viewModel.categories[0].isExpandable)
        XCTAssertFalse(viewModel.categories[0].isExpanded)

        viewModel.toggleExpanded(home.id)

        XCTAssertEqual(viewModel.categories.map(\.name), ["Home", "Rent"])
        XCTAssertEqual(viewModel.categories.map(\.depth), [0, 1])
        XCTAssertTrue(viewModel.categories[0].isExpanded)
        XCTAssertEqual(viewModel.rootCategories.map(\.name), ["Home"],
                       "the donut and \"top categories\" read only the top level")

        viewModel.toggleExpanded(home.id)
        XCTAssertEqual(viewModel.categories.map(\.name), ["Home"], "tapping again closes it")
    }

    /// A row's colour is the category's own colour, not its position: the row
    /// and its donut slice read one value, not a shared index. Expanding
    /// therefore recolours nothing, and row order keeps the children grouped
    /// between the parent and the next root.
    func testEachRowCarriesItsOwnCategoryColourThroughADrillIn() async throws {
        let fixture = try await makeFixture()
        let home = try await saveCategory(fixture, name: "Home", colorHex: 0xE8_73_4A)
        let rent = try await saveCategory(fixture, name: "Rent", parent: home.id,
                                          colorHex: 0x7C_B3_42)
        let food = try await saveCategory(fixture, name: "Food", colorHex: 0xFF_C4_32)
        try await save(fixture, minor: 75_000, daysAgo: 1, category: home.id, subcategory: rent.id)
        try await save(fixture, minor: 3_000, daysAgo: 1, category: home.id)
        try await save(fixture, minor: 13_000, daysAgo: 1, category: food.id)

        let viewModel = await makeViewModel(fixture)
        XCTAssertEqual(viewModel.categories.map(\.name), ["Home", "Food"])
        XCTAssertEqual(viewModel.categories.map(\.colorHex), [0xE8_73_4A, 0xFF_C4_32])

        viewModel.toggleExpanded(home.id)

        XCTAssertEqual(viewModel.categories.map(\.name), ["Home", "Rent", "Other", "Food"],
                       "children sit between the parent and the next root — that is the group")
        XCTAssertEqual(viewModel.categories.map(\.colorHex),
                       [0xE8_73_4A, 0x7C_B3_42, 0xE8_73_4A, 0xFF_C4_32],
                       "a subcategory carries its own colour, the remainder the parent's, Food is untouched")
        XCTAssertEqual(viewModel.rootCategories.map(\.colorHex), [0xE8_73_4A, 0xFF_C4_32],
                       "the donut is coloured with the same values")
    }

    /// The engine leaves the remainder row unnamed: only the screen knows it
    /// reads under the parent's name, where "Home inside Home" is noise.
    func testTheParentsOwnSpendingIsCalledOther() async throws {
        let fixture = try await makeFixture()
        let home = try await saveCategory(fixture, name: "Home", icon: "house", colorHex: 0x44_55_66)
        let rent = try await saveCategory(fixture, name: "Rent", parent: home.id)
        try await save(fixture, minor: 75_000, daysAgo: 1, category: home.id, subcategory: rent.id)
        try await save(fixture, minor: 3_000, daysAgo: 1, category: home.id)

        let viewModel = await makeViewModel(fixture)
        viewModel.toggleExpanded(home.id)

        let remainder = try XCTUnwrap(viewModel.categories.last)
        XCTAssertEqual(remainder.name, "Other")
        XCTAssertEqual(remainder.categoryId, home.id)
        XCTAssertEqual(remainder.parentId, home.id)
        XCTAssertEqual(remainder.icon, "house", "icon and colour stay the parent's")
        XCTAssertEqual(remainder.colorHex, 0x44_55_66)
        XCTAssertFalse(remainder.isExpanded, "a remainder row does not expand itself")

        let ids = viewModel.categories.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "row ids are unique: \(ids)")
        XCTAssertEqual(viewModel.totalText,
                       Formatters.money(minor: 78_000, currency: fixture.currency),
                       "the total counts the top level, not parent plus its children")
    }

    /// Switching expense/income used to trigger a full reload() — six queries to
    /// redraw a list that is already loaded.
    func testSwitchingKindRebuildsFromMemoryAndCollapsesRows() async throws {
        let fixture = try await makeFixture()
        let home = try await saveCategory(fixture, name: "Home")
        let rent = try await saveCategory(fixture, name: "Rent", parent: home.id)
        let salary = try await saveCategory(fixture, name: "Salary")
        try await save(fixture, minor: 75_000, daysAgo: 1, category: home.id, subcategory: rent.id)
        try await save(fixture, minor: 500_000, daysAgo: 1, kind: .income, category: salary.id)

        let viewModel = await makeViewModel(fixture)
        viewModel.toggleExpanded(home.id)
        XCTAssertEqual(viewModel.categories.count, 2)

        viewModel.kind = .income

        XCTAssertEqual(viewModel.categories.map(\.name), ["Salary"])
        XCTAssertTrue(viewModel.expanded.isEmpty, "the expanded rows belonged to the other side")
        XCTAssertEqual(viewModel.totalText,
                       Formatters.money(minor: 500_000, currency: fixture.currency))
    }

    // MARK: - Foreign currency

    /// The app does no conversion, so a foreign currency simply dropped out of
    /// every total. Silently — indistinguishable from data loss on screen.
    func testForeignRowsAreNamedInsteadOfVanishing() async throws {
        let fixture = try await makeFixture()
        let euro = Currency(code: "EUR", minorUnitExponent: 2)
        let side = Account(
            id: UUID(), workspaceId: fixture.workspace.id, name: "Euro Account",
            iconAsset: "creditcard.fill", currency: euro,
            initialBalance: Money(amountMinor: 0, currency: euro), sortOrder: 9
        )
        try await (fixture.store as any AccountStore).save(side)
        try await save(fixture, minor: 10_00, daysAgo: 1)
        try await save(fixture, minor: 90_00, daysAgo: 1, currency: euro, accountId: side.id)

        let viewModel = await makeViewModel(fixture)

        let notice = try XCTUnwrap(viewModel.foreignNotice, "money dropped out of the total — it must be reported")
        XCTAssertTrue(notice.contains("EUR"), "the currency is named: \(notice)")
        XCTAssertTrue(notice.contains("1"), "the row count too: \(notice)")
        XCTAssertEqual(viewModel.expenseText,
                       Formatters.money(minor: 10_00, currency: fixture.currency),
                       "the total itself still counts only its own currency")
    }

    func testNothingIsSaidWhenEveryRowIsInThePeriodsCurrency() async throws {
        let fixture = try await makeFixture()
        try await save(fixture, minor: 10_00, daysAgo: 1)

        let viewModel = await makeViewModel(fixture)

        XCTAssertNil(viewModel.foreignNotice)
        XCTAssertNil(viewModel.errorText, "a successful load leaves no error message")
        XCTAssertTrue(viewModel.isLoaded)
    }

    // MARK: - Filter

    /// Category and minimum amount are questions the daily aggregate cannot
    /// answer, so they come from transactions already on screen. The proof: a row
    /// saved to the store *after* loading must not enter the recompute — if it
    /// did, the database was queried.
    func testACategoryFilterRefoldsWhatIsAlreadyInMemory() async throws {
        let fixture = try await makeFixture()
        let food = try await saveCategory(fixture, name: "Food")
        let home = try await saveCategory(fixture, name: "Home")
        try await save(fixture, minor: 100_00, daysAgo: 1, category: food.id)
        try await save(fixture, minor: 300_00, daysAgo: 1, category: home.id)

        let viewModel = await makeViewModel(fixture)
        XCTAssertEqual(viewModel.categories.count, 2)

        try await save(fixture, minor: 900_00, daysAgo: 1, category: food.id)

        await viewModel.applyFilter(StatsFilter(categoryIds: [food.id]))

        XCTAssertEqual(viewModel.categories.map(\.name), ["Food"])
        XCTAssertEqual(viewModel.totalText,
                       Formatters.money(minor: 100_00, currency: fixture.currency),
                       "we rebuilt what is already in memory — no new row was read from the store")
        XCTAssertEqual(viewModel.expenseText,
                       Formatters.money(minor: 100_00, currency: fixture.currency),
                       "cash flow narrowed with the list: one card filtered, the other not — the worst state")
    }

    /// The account is the only thing the daily aggregate can do, and "All time"
    /// is computed from the data bounds of the selected accounts. So the account
    /// filter changes the queries themselves, not just the reduction.
    func testAnAccountFilterGoesBackToTheStore() async throws {
        let fixture = try await makeFixture()
        let side = try await saveAccount(fixture, name: "Euro Account")
        try await save(fixture, minor: 100_00, daysAgo: 1)
        try await save(fixture, minor: 300_00, daysAgo: 1, accountId: side.id)

        let viewModel = await makeViewModel(fixture)
        XCTAssertEqual(viewModel.expenseText,
                       Formatters.money(minor: 400_00, currency: fixture.currency))

        try await save(fixture, minor: 50_00, daysAgo: 1, accountId: side.id)

        await viewModel.applyFilter(StatsFilter(accountIds: [side.id]))

        XCTAssertEqual(viewModel.expenseText,
                       Formatters.money(minor: 350_00, currency: fixture.currency),
                       "the account filter re-queries the period, so it sees a row added after loading")
    }

    /// A narrowed screen must say so itself: otherwise a puzzling number is
    /// explained by a filter nobody remembers.
    func testTheScreenSaysWhetherAndHowItIsNarrowed() async throws {
        let fixture = try await makeFixture()
        let food = try await saveCategory(fixture, name: "Food")
        try await save(fixture, minor: 100_00, daysAgo: 1, category: food.id)

        let viewModel = await makeViewModel(fixture)
        XCTAssertFalse(viewModel.isFilterActive)
        XCTAssertNil(viewModel.filterSummary, "nothing is narrowed — nothing to say")

        await viewModel.applyFilter(StatsFilter(categoryIds: [food.id], minAmountMinor: 50_00))

        XCTAssertTrue(viewModel.isFilterActive)
        let summary = try XCTUnwrap(viewModel.filterSummary)
        XCTAssertTrue(summary.contains("Food"), "one category is named: \(summary)")
        XCTAssertTrue(
            summary.contains(Formatters.money(minor: 50_00, currency: fixture.currency)),
            "the threshold is stated in money: \(summary)"
        )

        await viewModel.resetFilter()
        XCTAssertFalse(viewModel.isFilterActive)
        XCTAssertNil(viewModel.filterSummary)
    }

    // MARK: - Merchants

    /// The merchant list is drawn with the same rows as everything else: rank,
    /// transaction count and share are finished text, not "\(index + 1)" in body.
    func testMerchantRowsCarryFinishedText() async throws {
        let fixture = try await makeFixture()
        try await save(fixture, minor: 60_00, daysAgo: 1, merchant: "QQ WIDGET CO 0001")
        try await save(fixture, minor: 40_00, daysAgo: 2, merchant: "qq widget co 0002")
        try await save(fixture, minor: 100_00, daysAgo: 3)

        let viewModel = await makeViewModel(fixture)

        let top = try XCTUnwrap(viewModel.merchantRows.first)
        XCTAssertEqual(top.rank, "1", "the rank is computed in the model, not in ForEach")
        XCTAssertFalse(top.name.isEmpty)
        XCTAssertFalse(top.amountText.isEmpty)
        XCTAssertTrue(top.percentText.hasSuffix("%"), "the share is already formatted: \(top.percentText)")
        XCTAssertTrue(viewModel.merchantRows.allSatisfy { !$0.countText.isEmpty })
        XCTAssertEqual(viewModel.merchantRows.map(\.share), viewModel.merchantRows.map(\.share).sorted(by: >),
                       "the ranking is sorted by size")

        let widgets = try XCTUnwrap(viewModel.merchantRows.first { $0.countText == "2 operations" })
        XCTAssertEqual(widgets.amountText,
                       Formatters.money(minor: 100_00, currency: fixture.currency),
                       "two terminal numbers of one merchant — one row")
        XCTAssertFalse(viewModel.merchantHeaderText.isEmpty)
    }

    /// The filter must reach the merchants too: a tab where categories are
    /// narrowed but "who was paid" is not shows two different periods at once.
    func testTheMerchantRankingHonoursTheFilter() async throws {
        let fixture = try await makeFixture()
        let food = try await saveCategory(fixture, name: "Food")
        try await save(fixture, minor: 60_00, daysAgo: 1, category: food.id, merchant: "QQ WIDGET CO")
        try await save(fixture, minor: 500_00, daysAgo: 1, merchant: "ZZ OTHER SHOP")

        let viewModel = await makeViewModel(fixture)
        XCTAssertEqual(viewModel.merchantRows.count, 2)

        await viewModel.applyFilter(StatsFilter(categoryIds: [food.id]))

        XCTAssertEqual(viewModel.merchantRows.count, 1, "a merchant outside the selected category leaves with it")
        XCTAssertEqual(viewModel.merchantRows.first?.amountText,
                       Formatters.money(minor: 60_00, currency: fixture.currency))
    }

    // MARK: - Recurring

    /// The subscriptions share is computed from what the rules actually charged
    /// inside the period. A monthly amount divided by a week would give "180% of
    /// the period" — a meaningless number.
    func testTheRecurringShareIsAFractionOfWhatThePeriodActuallySpent() async throws {
        let fixture = try await makeFixture()
        let rule = try await saveRule(fixture, name: "Gym", minor: 100_00, dayOfMonth: 15)
        try await save(fixture, minor: 100_00, daysAgo: 1, recurringRuleId: rule.id)
        try await save(fixture, minor: 300_00, daysAgo: 2)

        let viewModel = await makeViewModel(fixture)

        XCTAssertEqual(viewModel.recurringMonthlyText,
                       Formatters.money(minor: 100_00, currency: fixture.currency),
                       "the header answers \"how much do I owe each month\"")
        XCTAssertEqual(viewModel.recurringCountText, "1 rule, every month")
        XCTAssertEqual(viewModel.recurringShare, 0.25, accuracy: 0.0001,
                       "100 of 400 — a quarter of the period")
        XCTAssertTrue((0...1).contains(viewModel.recurringShare),
                      "the share is in 0…1: \(viewModel.recurringShare)")
        let shareText = try XCTUnwrap(viewModel.recurringShareText)
        XCTAssertTrue(shareText.contains("25%"), "the share is written in words: \(shareText)")

        let row = try XCTUnwrap(viewModel.recurringRows.first)
        XCTAssertEqual(row.name, "Gym")
        XCTAssertEqual(row.amountText, Formatters.money(minor: 100_00, currency: fixture.currency))
        XCTAssertTrue(row.caption.contains("Day 15"), "the charge day is named: \(row.caption)")
    }

    // MARK: - Budgets

    /// The limit is monthly, the on-screen period is whatever was chosen.
    /// Comparing them is fine, silently equating them is not — the card must
    /// name the mismatch.
    func testBudgetsSayWhenTheirMonthIsNotThePeriodOnScreen() async throws {
        let fixture = try await makeFixture()
        let food = try await saveCategory(fixture, name: "Food")
        try await fixture.store.saveBudget(Budget(
            id: UUID(), workspaceId: fixture.workspace.id, categoryId: food.id,
            limit: Money(amountMinor: 1_000_00, currency: fixture.currency)
        ))
        // Today is the only day guaranteed to be in both "this month" and "the
        // last seven days", whatever the calendar date is.
        try await save(fixture, minor: 200_00, daysAgo: 0, category: food.id)

        let viewModel = await makeViewModel(fixture)

        await viewModel.selectPeriod(.thisMonth)
        XCTAssertNil(viewModel.budgetNotice, "the period matched the budget month — no caveat needed")
        XCTAssertEqual(viewModel.budgetRows.count, 1)
        XCTAssertEqual(viewModel.budgetRows[0].spentText,
                       Formatters.money(minor: 200_00, currency: fixture.currency))

        await viewModel.selectPeriod(.last7Days)
        let notice = try XCTUnwrap(viewModel.budgetNotice,
                                   "a week against a monthly limit — that must be said")
        XCTAssertTrue(notice.contains("7 days"), "the caveat names the period length: \(notice)")
    }

    /// An empty period must not crash the screen: there simply are no cards, not
    /// "no data, so divide by zero".
    func testAPeriodWithNoBudgetsMerchantsOrRulesRendersEmpty() async throws {
        let fixture = try await makeFixture()

        let viewModel = await makeViewModel(fixture)

        XCTAssertTrue(viewModel.isLoaded)
        XCTAssertNil(viewModel.errorText)
        XCTAssertTrue(viewModel.budgetRows.isEmpty)
        XCTAssertTrue(viewModel.merchantRows.isEmpty)
        XCTAssertTrue(viewModel.recurringRows.isEmpty)
        XCTAssertTrue(viewModel.categories.isEmpty)
        XCTAssertNil(viewModel.recurringShareText, "there is no share of zero — it is not zero percent")
        XCTAssertEqual(viewModel.recurringShare, 0)
        XCTAssertFalse(viewModel.canExport, "there is nothing to export — the button does not pretend to work")
    }

    // MARK: - Export

    /// The export answers exactly the question the screen does: this period,
    /// these filters. Otherwise the file and the picture describe different rows.
    func testTheExportCarriesExactlyThePeriodAndFilterOnScreen() async throws {
        let fixture = try await makeFixture()
        let food = try await saveCategory(fixture, name: "Food")
        let inside = try await save(fixture, minor: 100_00, daysAgo: 1, category: food.id)
        let other = try await save(fixture, minor: 300_00, daysAgo: 2)
        let outside = try await save(fixture, minor: 700_00, daysAgo: 300, category: food.id)

        let viewModel = await makeViewModel(fixture)
        let wholePeriod = await viewModel.prepareExport()
        let all = try XCTUnwrap(wholePeriod)
        XCTAssertEqual(all.operationCount, 2, "the period is \"last 30 days\", not all history")
        XCTAssertTrue(all.csv.contains(inside.id.uuidString.lowercased()))
        XCTAssertTrue(all.csv.contains(other.id.uuidString.lowercased()))
        XCTAssertFalse(all.csv.contains(outside.id.uuidString.lowercased()))
        XCTAssertFalse(all.filename.contains("filtered"))

        await viewModel.applyFilter(StatsFilter(categoryIds: [food.id]))
        let filteredPeriod = await viewModel.prepareExport()
        let narrowed = try XCTUnwrap(filteredPeriod)
        XCTAssertEqual(narrowed.operationCount, 1)
        XCTAssertTrue(narrowed.csv.contains(inside.id.uuidString.lowercased()))
        XCTAssertFalse(narrowed.csv.contains(other.id.uuidString.lowercased()))
        XCTAssertTrue(narrowed.filename.contains("filtered"),
                      "the file name does not lie about its contents: \(narrowed.filename)")
    }

    // MARK: - Per-category delta

    /// The overall delta says the period changed; the per-row delta says which
    /// category changed it. That is the number people come here for.
    func testACategoryRowSaysHowFarItMovedSinceTheLastPeriod() async throws {
        let fixture = try await makeFixture()
        settings.comparePeriods = true
        let food = try await saveCategory(fixture, name: "Food")
        try await save(fixture, minor: 300_00, daysAgo: 1, category: food.id)
        try await save(fixture, minor: 100_00, daysAgo: 35, category: food.id)

        let viewModel = await makeViewModel(fixture)

        let row = try XCTUnwrap(viewModel.categories.first { $0.name == "Food" })
        XCTAssertEqual(row.deltaText,
                       Formatters.money(minor: 200_00, currency: fixture.currency),
                       "300 vs 100 — a difference, not a new total")
        XCTAssertTrue(row.deltaIsUp)
        XCTAssertFalse(row.deltaIsGood, "expense growth reads the same as in the legend — bad")
    }

    /// A new category has a base of zero, and a percentage against zero is not a
    /// number. So the badge carries the whole amount, not "+∞%".
    func testACategoryWithNoPastReportsItsWholeAmountAsARise() async throws {
        let fixture = try await makeFixture()
        settings.comparePeriods = true
        let food = try await saveCategory(fixture, name: "Food")
        let home = try await saveCategory(fixture, name: "Home")
        try await save(fixture, minor: 300_00, daysAgo: 1, category: food.id)
        try await save(fixture, minor: 900_00, daysAgo: 35, category: home.id)

        let viewModel = await makeViewModel(fixture)

        let row = try XCTUnwrap(viewModel.categories.first { $0.name == "Food" })
        XCTAssertEqual(row.deltaText,
                       Formatters.money(minor: 300_00, currency: fixture.currency))
        XCTAssertTrue(row.deltaIsUp)
    }

    /// The previous period is what you compare against, not a source of rows. A
    /// category absent from the current period does not appear even for a delta.
    func testACategoryThatOnlyExistedLastPeriodIsNotARow() async throws {
        let fixture = try await makeFixture()
        settings.comparePeriods = true
        let food = try await saveCategory(fixture, name: "Food")
        let home = try await saveCategory(fixture, name: "Home")
        try await save(fixture, minor: 300_00, daysAgo: 1, category: food.id)
        try await save(fixture, minor: 900_00, daysAgo: 35, category: home.id)

        let viewModel = await makeViewModel(fixture)

        XCTAssertEqual(viewModel.categories.map(\.name), ["Food"])
        XCTAssertEqual(viewModel.rootCategories.map(\.name), ["Food"])
    }

    /// Comparison is off — there is nothing to compare. A badge with a direction
    /// pulled from thin air is worse than no badge.
    func testWithoutAPreviousPeriodNoRowCarriesADelta() async throws {
        let fixture = try await makeFixture()
        settings.comparePeriods = false
        let food = try await saveCategory(fixture, name: "Food")
        try await save(fixture, minor: 300_00, daysAgo: 1, category: food.id)
        try await save(fixture, minor: 100_00, daysAgo: 35, category: food.id)

        let viewModel = await makeViewModel(fixture)

        XCTAssertFalse(viewModel.categories.isEmpty)
        XCTAssertTrue(viewModel.categories.allSatisfy { $0.deltaText == nil },
                      "with no previous period no row has a delta")
    }

    /// The delta is computed by the same rules as the row above it. Reducing the
    /// previous period past the filter would compare different sets of rows.
    func testTheCategoryDeltaIsFoldedOverTheSameFilterAsTheRow() async throws {
        let fixture = try await makeFixture()
        settings.comparePeriods = true
        let food = try await saveCategory(fixture, name: "Food")
        try await save(fixture, minor: 300_00, daysAgo: 1, category: food.id)
        try await save(fixture, minor: 40_00, daysAgo: 35, category: food.id)
        try await save(fixture, minor: 100_00, daysAgo: 36, category: food.id)

        let viewModel = await makeViewModel(fixture)
        XCTAssertEqual(viewModel.categories.first?.deltaText,
                       Formatters.money(minor: 160_00, currency: fixture.currency),
                       "with no filter the previous period base is 140")

        await viewModel.applyFilter(StatsFilter(minAmountMinor: 50_00))

        XCTAssertEqual(viewModel.categories.first?.deltaText,
                       Formatters.money(minor: 200_00, currency: fixture.currency),
                       "the threshold dropped 40 in the previous period too — the base became 100")
    }
}

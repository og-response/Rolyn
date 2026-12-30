import XCTest
@testable import Rolyn

final class BudgetRolloverTests: XCTestCase {
    private let settings = PeriodSettings.default
    private let food = UUID()
    private let account = UUID()
    private var calendar: Calendar { settings.calendar() }

    private var categories: [Rolyn.Category] {
        [Rolyn.Category(id: food, name: "Food", icon: "fork.knife", colorHex: 0xFFC432)]
    }

    private func date(_ month: Int, _ day: Int, year: Int = 2026) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    private func monthStart(_ month: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: 1))!
    }

    private func expense(_ major: Int, _ month: Int, _ day: Int) -> Transaction {
        Transaction(id: UUID(), money: Money(amountMinor: major * 100, currency: .pln), kind: .expense,
                    date: date(month, day), accountId: account, categoryId: food, comment: "",
                    needsReview: false, recurringRuleId: nil)
    }

    private func budget(since month: Int?, base: Int = 0) -> Budget {
        Budget(id: UUID(), categoryId: food, limit: Money(amountMinor: 100_000, currency: .pln),
               rollover: month.map { .init(since: monthStart($0), baseMinor: base) })
    }

    private func carried(_ budget: Budget, _ transactions: [Transaction], offset: Int = 0) -> Int {
        BudgetEngine.carriedMinor(into: offset, budget: budget, transactions: transactions,
                                  categories: categories, now: date(12, 15), settings: settings)
    }

    func testUnspentMoneyAddsUpAndOverspendingStopsAtZero() {
        let budget = budget(since: 9)
        XCTAssertEqual(carried(budget, [expense(700, 9, 5), expense(900, 10, 5), expense(1_200, 11, 30)]), 20_000)
        XCTAssertEqual(carried(budget, [expense(900, 9, 1), expense(5_000, 10, 5), expense(950, 11, 5)]), 5_000)
    }

    func testMonthBoundariesAndEarlierMonths() {
        let budget = budget(since: 11)
        XCTAssertEqual(carried(budget, [expense(900, 10, 31), expense(100, 11, 1), expense(100, 11, 30), expense(500, 12, 1)]), 80_000)
        XCTAssertEqual(carried(budget, [expense(100, 11, 2)], offset: -1), 0)
        XCTAssertEqual(carried(budget, [], offset: -2), 0)
        XCTAssertEqual(carried(self.budget(since: nil), [expense(100, 11, 2)]), 0)
    }

    func testCarriedMoneyRaisesTheLimit() throws {
        var budget = budget(since: 11)
        budget.carriedMinor = 20_000
        let month = StatsPeriod.thisMonth.range(now: date(12, 15), settings: settings)
        let progress = try XCTUnwrap(BudgetEngine.progress(
            budgets: [budget], transactions: [expense(1_100, 12, 3)], categories: categories,
            range: month, now: date(12, 15), calendar: calendar
        ).first)
        XCTAssertEqual(progress.limitMinor, 120_000)
        XCTAssertEqual(progress.remainingMinor, 10_000)
        XCTAssertFalse(progress.isOver)
    }

    func testChangingTheLimitKeepsWhatWasSaved() {
        var budget = budget(since: 9)
        budget.carriedMinor = 30_000
        let same = budget.edited(categoryId: food, limit: budget.limit, rollsOver: true, monthStart: monthStart(12))
        XCTAssertEqual(same.rollover, budget.rollover)

        let raised = budget.edited(categoryId: food, limit: Money(amountMinor: 200_000, currency: .pln),
                                   rollsOver: true, monthStart: monthStart(12))
        XCTAssertEqual(raised.rollover, .init(since: monthStart(12), baseMinor: 30_000))
        XCTAssertEqual(carried(raised, [expense(100, 10, 1)]), 30_000)

        let other = budget.edited(categoryId: UUID(), limit: budget.limit, rollsOver: true, monthStart: monthStart(12))
        XCTAssertEqual(other.rollover, .init(since: monthStart(12)))
        XCTAssertNil(budget.edited(categoryId: food, limit: budget.limit, rollsOver: false, monthStart: monthStart(12)).rollover)
    }

    @MainActor
    func testSavedBudgetCarriesOverInTheStoreAndSurvivesBackup() async throws {
        let store = RolynStore(modelContainer: try DataStack.makeContainer(inMemory: true))
        try await store.save(Workspace(id: Workspace.defaultId, name: "Personal"))
        try await store.saveBudget(budget(since: 10, base: 1_500))
        try await store.saveBudget(budget(since: nil))
        let saved = try await store.budgets(workspaceId: Workspace.defaultId)
        XCTAssertEqual(saved.compactMap(\.rollover), [.init(since: monthStart(10), baseMinor: 1_500)])

        let archive = try await store.makeBackupArchive(createdAt: date(12, 15))
        XCTAssertEqual(archive.version, 2)
        let restored = RolynStore(modelContainer: try DataStack.makeContainer(inMemory: true))
        try await restored.restore(from: try BackupArchive.decode(archive.encoded()))
        let copy = try await restored.budgets(workspaceId: nil)
        XCTAssertEqual(Set(copy), Set(saved))
    }
}

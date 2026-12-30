import XCTest
@testable import Rolyn

final class BalanceAdjustmentTests: XCTestCase {
    private let calendar = Calendar.current

    private func store() throws -> RolynStore {
        RolynStore(modelContainer: try DataStack.makeContainer(inMemory: true))
    }

    private func account(currency: Currency = .pln, initial: Int = 0) -> Account {
        Account(
            id: UUID(), workspaceId: Workspace.defaultId, name: "Card", iconAsset: "",
            currency: currency, initialBalance: Money(amountMinor: initial, currency: currency), sortOrder: 1
        )
    }

    private func transaction(
        _ kind: TransactionKind, _ minor: Int, account: Account, date: Date, id: UUID = UUID()
    ) -> Transaction {
        Transaction(
            id: id, money: Money(amountMinor: minor, currency: account.currency), kind: kind,
            date: date, accountId: account.id, categoryId: nil, comment: "",
            needsReview: false, recurringRuleId: nil
        )
    }

    private func day(_ offset: Int, hour: Int = 10) -> Date {
        let start = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_780_000_000))
        let moved = calendar.date(byAdding: .day, value: offset, to: start)!
        return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: moved)!
    }

    func testAdjustmentMovesBalanceBothWaysAndLeavesIncomeAndExpenseAlone() {
        let card = account()
        for minor in [2_500, -2_500] {
            let entry = transaction(.adjustment, minor, account: card, date: day(0))
            let deltas = SummaryAggregator.deltas(for: entry, calendar: calendar)
            XCTAssertEqual(deltas.map(\.transferMinor), [minor])
            XCTAssertEqual(deltas.map(\.incomeMinor), [0])
            XCTAssertEqual(deltas.map(\.expenseMinor), [0])
            XCTAssertEqual(SummaryAggregator.deltas(for: entry, sign: -1, calendar: calendar).map(\.transferMinor), [-minor])
            XCTAssertEqual(SummaryAggregator.balanceEffect(of: entry, on: card.id), minor)
            XCTAssertEqual(SummaryAggregator.balanceEffect(of: entry, on: UUID()), 0)
        }
    }

    func testStoreKeepsSignedAdjustmentThroughSaveEditAndDelete() async throws {
        let store = try store(), card = account(initial: 10_000)
        try await store.save(card)
        try await store.save(transaction(.expense, 3_000, account: card, date: day(0)))
        let id = UUID()
        try await store.save(transaction(.adjustment, -1_250, account: card, date: day(0), id: id))
        var balance = try await store.balancesByAccount(accountIds: [card.id])[card.id]
        XCTAssertEqual(balance, 5_750)

        let saved = try await store.recent(limit: 10).first { $0.id == id }
        XCTAssertEqual(saved?.kind, .adjustment)
        XCTAssertEqual(saved?.money.amountMinor, -1_250)
        XCTAssertNil(saved?.categoryId)

        try await store.save(transaction(.adjustment, 400, account: card, date: day(1), id: id))
        balance = try await store.balancesByAccount(accountIds: [card.id])[card.id]
        XCTAssertEqual(balance, 7_400)

        try await store.delete(id: id)
        balance = try await store.balancesByAccount(accountIds: [card.id])[card.id]
        XCTAssertEqual(balance, 7_000)
    }

    func testRecordedBalanceIgnoresLaterOperationsAndTheEditedEntry() {
        let card = account(), other = account()
        let edited = transaction(.adjustment, 700, account: card, date: day(0))
        let rows = [
            edited,
            transaction(.expense, 300, account: card, date: day(0, hour: 23)),
            transaction(.expense, 1_000, account: card, date: day(1, hour: 0)),
            transaction(.income, 5_000, account: card, date: day(3)),
            transaction(.transfer(toAccountId: card.id), 250, account: other, date: day(2)),
        ]
        let recorded = BalanceAdjustment.recordedBalance(
            currentMinor: 20_000, transactions: rows, accountId: card.id,
            through: day(0), excluding: edited.id, calendar: calendar
        )
        XCTAssertEqual(recorded, 20_000 + 1_000 - 5_000 - 250 - 700)
    }

    func testEntryDateUsesNowTodayNoonForPastDaysAndKeepsTheOriginalTime() {
        let now = day(0, hour: 15)
        XCTAssertEqual(BalanceAdjustment.entryDate(for: day(0, hour: 1), now: now, calendar: calendar), now)
        XCTAssertEqual(BalanceAdjustment.entryDate(for: day(4), now: now, calendar: calendar), now)
        XCTAssertEqual(BalanceAdjustment.entryDate(for: day(-3, hour: 1), now: now, calendar: calendar), day(-3, hour: 12))
        XCTAssertEqual(
            BalanceAdjustment.entryDate(for: day(-3, hour: 1), now: now, original: day(-3, hour: 8), calendar: calendar),
            day(-3, hour: 8)
        )
    }

    func testReportsAndChartsLeaveAdjustmentsOut() {
        let card = account()
        let rows = [
            transaction(.expense, 1_000, account: card, date: day(0)),
            transaction(.adjustment, -90_000, account: card, date: day(0)),
            transaction(.adjustment, 90_000, account: card, date: day(0)),
        ]
        let cycle = calendar.startOfDay(for: day(0))...day(0, hour: 23)
        let report = FinancialReport.build(.init(
            cycles: [cycle], transactions: rows, categories: [], merchants: [], rules: [],
            balancePoints: [], currency: .pln, now: day(0, hour: 23)
        ))
        XCTAssertEqual(report.cycles.map(\.expenseMinor), [1_000])
        XCTAssertEqual(report.cycles.map(\.incomeMinor), [0])
        XCTAssertEqual(report.cycles.map(\.operationCount), [1])
    }

    func testBackupUsesTheOldestVersionThatCanHoldItsData() async throws {
        let store = try store(), card = account(initial: 1_000)
        try await store.save(Workspace(id: Workspace.defaultId, name: "Personal"))
        try await store.save(card)
        try await store.save(transaction(.expense, 100, account: card, date: day(0)))
        let plain = try await store.makeBackupArchive(createdAt: day(1))
        XCTAssertEqual(plain.version, 1)

        try await store.save(transaction(.adjustment, -300, account: card, date: day(0)))
        let archive = try await store.makeBackupArchive(createdAt: day(1))
        XCTAssertEqual(archive.version, 2)
        let decoded = try BackupArchive.decode(archive.encoded())

        let target = try self.store()
        try await target.restore(from: decoded)
        let balance = try await target.balancesByAccount(accountIds: [card.id])[card.id]
        XCTAssertEqual(balance, 600)
        let kinds = try await target.recent(limit: 10).map(\.kind)
        XCTAssertEqual(kinds.filter { $0 == .adjustment }.count, 1)
    }

    func testCSVRoundTripKeepsTheSignAndTheKind() async throws {
        let card = account()
        let rows = [
            transaction(.adjustment, -1_250, account: card, date: day(0)),
            transaction(.adjustment, 900, account: card, date: day(1)),
        ]
        let csv = TransactionExporter.makeCSV(transactions: rows, accounts: [card], categories: []).csv
        XCTAssertTrue(csv.contains("balance adjustment"))
        let plan = try TransactionImporter.parse(csv: csv)
        XCTAssertEqual(plan.rows.map(\.kind), [.adjustment, .adjustment])
        XCTAssertEqual(plan.rows.map(\.money.amountMinor), [-1_250, 900])

        let store = try store()
        try await store.save(Workspace(id: Workspace.defaultId, name: "Personal"))
        try await store.save(card)
        let resolved = try await store.resolve(plan: plan)
        let result = try await store.apply(plan: resolved)
        XCTAssertEqual(result.imported, 2)
        let balance = try await store.balancesByAccount(accountIds: nil).values.reduce(0, +)
        XCTAssertEqual(balance, -350)
        let imported = try await store.recent(limit: 10)
        XCTAssertTrue(imported.allSatisfy { $0.kind == .adjustment && $0.categoryId == nil && !$0.needsReview })
    }

    @MainActor
    func testViewModelSavesOnlyTheDifferenceAndEditsInPlace() async throws {
        let deps = AppDependencies(inMemory: true)
        try await deps.bootstrap()
        let accounts: [Account] = try await deps.accounts.all(workspaceId: nil)
        let card = try XCTUnwrap(accounts.first)
        try await deps.transactions.save(transaction(.income, 10_000, account: card, date: deps.clock.now.addingTimeInterval(-60)))

        let model = AdjustBalanceViewModel(deps: deps, account: card)
        await model.load()
        let recorded = try XCTUnwrap(model.recordedMinor)
        XCTAssertFalse(model.canSave, "nothing changed yet")
        model.engine = CalculatorEngine(magnitudeOf: Money(amountMinor: recorded + 1_234, currency: card.currency))
        XCTAssertEqual(model.differenceMinor, 1_234)
        let firstSave = await model.save()
        let saved = try XCTUnwrap(firstSave)
        XCTAssertEqual(saved.kind, .adjustment)

        let editor = AdjustBalanceViewModel(deps: deps, account: card, editing: saved)
        await editor.load()
        XCTAssertEqual(editor.recordedMinor, recorded)
        XCTAssertEqual(editor.differenceMinor, 1_234)
        editor.engine = CalculatorEngine(magnitudeOf: Money(amountMinor: 500, currency: card.currency))
        editor.isNegative = true
        XCTAssertEqual(editor.differenceMinor, -500 - recorded)
        let edited = await editor.save()
        XCTAssertEqual(edited?.id, saved.id)
        let balance = try await deps.transactions.balancesByAccount(accountIds: [card.id])[card.id]
        XCTAssertEqual(balance, -500)

        let home = HomeViewModel(deps: deps, settings: .shared)
        await home.refresh()
        let today = try XCTUnwrap(home.operationDays.first)
        let row = try XCTUnwrap(today.rows.first { $0.id == saved.id })
        XCTAssertEqual(row.title, "Adjustment")
        XCTAssertEqual(row.subtitle, card.name)
        XCTAssertEqual(row.iconSymbol, "plusminus")
        XCTAssertFalse(row.isIncome || row.isTransfer)
        XCTAssertEqual(today.totalText, Formatters.money(minor: 10_000, currency: card.currency, forceSign: true))
    }
}

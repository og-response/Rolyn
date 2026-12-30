import XCTest
@testable import Rolyn

@MainActor
final class ExchangeRateTests: XCTestCase {
    private let calendar = Calendar(identifier: .gregorian)

    private func day(_ iso: String) -> Date {
        ExchangeRateTable.date(day: ExchangeRateTable.dayNumber(iso: iso)!, calendar: calendar)
    }

    private func quote(_ iso: String, _ rate: String) -> ExchangeRateTable.Quote {
        .init(day: ExchangeRateTable.dayNumber(iso: iso)!, zloty: Decimal(string: rate)!)
    }

    private func makeStore() throws -> RolynStore {
        RolynStore(modelContainer: try DataStack.makeContainer(inMemory: true))
    }

    private var table: ExchangeRateTable {
        ExchangeRateTable(quotes: [
            "EUR": [quote("2026-12-01", "4.00"), quote("2026-12-10", "4.20"), quote("2026-12-28", "4.40")],
            "USD": [quote("2026-12-01", "3.50"), quote("2026-12-28", "4.00")],
        ])
    }

    private func account(_ name: String, _ currency: Currency, minor: Int, main: Bool = false, counted: Bool = true) -> Account {
        Account(id: UUID(), name: name, iconAsset: "creditcard.fill", currency: currency,
                initialBalance: Money(amountMinor: minor, currency: currency), sortOrder: main ? 0 : 1,
                includeInBalance: counted, isMain: main)
    }

    private func operation(
        _ minor: Int, _ currency: Currency, _ kind: TransactionKind = .expense, on date: Date,
        account: UUID = UUID(), category: UUID? = nil, received: Money? = nil
    ) -> Transaction {
        Transaction(id: UUID(), money: Money(amountMinor: minor, currency: currency), kind: kind, date: date,
                    accountId: account, categoryId: category, subcategoryId: nil, merchantId: nil,
                    originalMerchantName: nil, categorizationSource: .automatic, categorizationConfidence: .high,
                    comment: "", needsReview: false, recurringRuleId: nil, received: received)
    }

    func testDayNumbersRoundTrip() {
        XCTAssertEqual(ExchangeRateTable.dayNumber(iso: "1970-01-01"), 0)
        XCTAssertEqual(ExchangeRateTable.dayNumber(iso: "2000-03-01"), 11_017)
        for iso in ["2024-02-29", "2026-12-31", "1999-12-31", "2100-03-01"] {
            XCTAssertEqual(ExchangeRateTable.iso(day: ExchangeRateTable.dayNumber(iso: iso)!), iso)
        }
        XCTAssertNil(ExchangeRateTable.dayNumber(iso: "2026-13-01"))
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = TimeZone(identifier: "Asia/Bangkok")!
        let day = ExchangeRateTable.dayNumber(iso: "2026-12-29")!
        XCTAssertEqual(ExchangeRateTable.dayNumber(ExchangeRateTable.date(day: day, calendar: buddhist), calendar: buddhist), day)
        XCTAssertEqual(ExchangeRateTable.dayNumber(Date(timeIntervalSince1970: 1_798_545_600), calendar: buddhist), day)
    }

    func testRateUsesTheLastQuoteOnOrBeforeTheDay() {
        XCTAssertEqual(table.rate(from: .eur, to: .pln, on: day("2026-12-10"), calendar: calendar), Decimal(string: "4.20"))
        XCTAssertEqual(table.rate(from: .eur, to: .pln, on: day("2026-12-12"), calendar: calendar), Decimal(string: "4.20"))
        XCTAssertEqual(table.rate(from: .eur, to: .pln), Decimal(string: "4.40"))
        XCTAssertEqual(table.rate(from: .eur, to: .pln, on: day("2027-02-01"), calendar: calendar), Decimal(string: "4.40"))
    }

    func testMissingRatesAreNeverGuessed() {
        XCTAssertNil(table.rate(from: .eur, to: .pln, on: day("2026-11-30"), calendar: calendar))
        XCTAssertNil(table.rate(from: .usd, to: .pln, on: day("2026-12-20"), calendar: calendar))
        XCTAssertNil(table.rate(from: CurrencyCatalog.currency(code: "GBP"), to: .pln))
        XCTAssertEqual(ExchangeRateTable.empty.rate(from: .eur, to: .eur), 1)
    }

    func testCrossRatesAndTheFixedLev() throws {
        XCTAssertEqual(table.rate(from: .eur, to: .usd), Decimal(string: "1.1"))
        let lev = CurrencyCatalog.currency(code: "BGN")
        let levs = try XCTUnwrap(table.convert(Money(amountMinor: 10_000, currency: .eur), to: lev))
        XCTAssertEqual(levs.amountMinor, 19_558)
    }

    func testConversionRespectsMinorUnits() throws {
        let yen = CurrencyCatalog.currency(code: "JPY")
        let rates = ExchangeRateTable(quotes: ["JPY": [quote("2026-12-28", "0.025")]])
        XCTAssertEqual(rates.convert(Money(amountMinor: 10_000, currency: .pln), to: yen)?.amountMinor, 4_000)
        XCTAssertEqual(rates.convert(Money(amountMinor: 4_000, currency: yen), to: .pln)?.amountMinor, 10_000)
    }

    func testTransactionsConvertAtTheirOwnDayAndKeepUnknownOnes() {
        let pound = CurrencyCatalog.currency(code: "GBP")
        let rows = [
            operation(1_000, .eur, on: day("2026-12-02")), operation(1_000, .eur, on: day("2026-12-29")),
            operation(1_000, pound, on: day("2026-12-29")),
        ]
        let converted = table.converted(rows, to: .pln, calendar: calendar)
        XCTAssertEqual(converted.map(\.money.amountMinor), [4_000, 4_400, 1_000])
        XCTAssertEqual(converted.map(\.money.currency.code), ["PLN", "PLN", "GBP"])
        XCTAssertEqual(converted.map(\.id), rows.map(\.id))
    }

    func testTotalCardAddsConvertedAccountsAndSaysSo() {
        let zloty = account("Card", .pln, minor: 100_000, main: true)
        let euro = account("Euro", .eur, minor: 10_000)
        let hidden = account("Hidden", .eur, minor: 99_900, counted: false)
        let spent = DailySummary(day: day("2026-12-10"), accountId: euro.id, currency: .eur,
                                 incomeMinor: 0, expenseMinor: 1_000, transferMinor: 0)
        func total(_ rates: ExchangeRateTable) -> HomeBalanceModel.BalanceCardModel {
            HomeBalanceModel.cards(accounts: [zloty, euro, hidden], balances: [:], summaries: [spent], days: 30,
                                   endingAt: day("2026-12-29"), calendar: calendar, rates: rates)[0]
        }
        let converted = total(table)
        XCTAssertEqual(converted.balanceMinor, 144_000)
        XCTAssertEqual(converted.points.last?.valueMinor, 144_000)
        XCTAssertEqual(converted.points.first?.valueMinor, 148_400)
        XCTAssertEqual(converted.spentText, Formatters.money(minor: 4_200, currency: .pln))
        XCTAssertEqual(converted.note, "Converted at rates from \(Formatters.shortDate(day("2026-12-28")))")

        let plain = total(.empty)
        XCTAssertEqual(plain.balanceMinor, 100_000)
        XCTAssertEqual(plain.spentText, Formatters.money(minor: 0, currency: .pln))
        XCTAssertEqual(plain.note, "EUR not included")
    }

    func testFreeToSpendCountsTheSameAccountsAsTheTotal() async throws {
        let deps = AppDependencies(inMemory: true)
        try await deps.bootstrap()
        let accounts: [Account] = try await deps.accounts.all(workspaceId: nil)
        let main = try XCTUnwrap(accounts.first)
        let foreign: Currency = main.currency == .eur ? .pln : .eur
        try await deps.accounts.save(Account(
            id: UUID(), workspaceId: main.workspaceId, name: "Travel", iconAsset: "creditcard.fill", currency: foreign,
            initialBalance: Money(amountMinor: 10_000, currency: foreign), sortOrder: -1,
            includeInBalance: true, isMain: false
        ))
        deps.useExchangeRates(.sample(now: deps.clock.now))
        let model = HomeViewModel(deps: deps, settings: .shared)
        await model.refresh()

        let total = try XCTUnwrap(model.balance.cards.first)
        let free = try XCTUnwrap(model.freeToSpend)
        XCTAssertNotEqual(total.balanceMinor, 0)
        XCTAssertEqual(free.amountMinor, total.balanceMinor)
        XCTAssertEqual(free.history.last?.valueMinor, total.balanceMinor)
        XCTAssertEqual(free.amountText, Formatters.money(minor: free.amountMinor, currency: main.currency))
        XCTAssertNotNil(model.balance.totalNote)
    }

    func testRatesAreRequestedForPaymentsInCurrenciesWithoutAnAccount() {
        let card = account("Card", .pln, minor: 100, main: true)
        func rule(_ currency: Currency, account: UUID) -> RecurringRule {
            RecurringRule(id: UUID(), name: "Rent", money: Money(amountMinor: 100_00, currency: currency), kind: .expense,
                          accountId: account, categoryId: nil, comment: "", schedule: .monthly(day: 5),
                          nextFireDate: day("2027-01-05"))
        }
        let music = Subscription(name: "Music", amount: Money(amountMinor: 20_00, currency: .usd), cadence: .monthly,
                                 nextChargeDate: day("2027-01-02"), colorHex: 0)
        let otherWorkspace = rule(CurrencyCatalog.currency(code: "GBP"), account: UUID())
        XCTAssertEqual(
            HomeViewModel.paymentCurrencies(accounts: [card], rules: [rule(.eur, account: card.id), otherWorkspace],
                                            subscriptions: [music]),
            ["EUR", "USD"]
        )
    }

    func testOneCurrencyNeedsNoNote() {
        let card = account("Card", .pln, minor: 100, main: true)
        let total = HomeBalanceModel.cards(accounts: [card], balances: [:], summaries: [], days: 7,
                                           endingAt: day("2026-12-29"), calendar: calendar, rates: table)[0]
        XCTAssertNil(total.note)
    }

    func testBudgetCountsForeignSpendingOnlyWithARate() {
        let category = UUID()
        let budget = Budget(id: UUID(), workspaceId: Workspace.defaultId, categoryId: category,
                            limit: Money(amountMinor: 50_000, currency: .pln))
        let rows = [operation(1_000, .eur, on: day("2026-12-10"), category: category),
                    operation(500, .pln, on: day("2026-12-11"), category: category)]
        func spent(_ rates: ExchangeRateTable) -> Int? {
            BudgetEngine.progress(budgets: [budget], transactions: rows, categories: [],
                                  range: day("2026-12-01")...day("2026-12-31"), now: day("2026-12-29"),
                                  calendar: calendar, rates: rates).first?.spentMinor
        }
        XCTAssertEqual(spent(table), 4_700)
        XCTAssertEqual(spent(.empty), 500)
    }

    func testNetWorthKeepsTheOriginalAmountNextToTheConvertedOne() {
        let zloty = account("Card", .pln, minor: 10_000, main: true)
        let euro = account("Euro", .eur, minor: 10_000)
        let worth = NetWorth.make(accounts: [zloty, euro], balances: [:], transactions: [], loan: nil,
                                  currency: .pln, now: day("2026-12-29"), calendar: calendar, rates: table)
        XCTAssertEqual(worth.netMinor, 54_000)
        XCTAssertEqual(worth.holdings.map(\.original), [nil, Money(amountMinor: 10_000, currency: .eur)])
        XCTAssertEqual(worth.history.last?.netMinor, 54_000)
        XCTAssertEqual(worth.conversion?.missing, [])
    }

    func testCSVAddsMainCurrencyColumnsOnlyForForeignRows() {
        let zloty = account("Card", .pln, minor: 0, main: true)
        let euro = account("Euro", .eur, minor: 0)
        let own = operation(500, .pln, on: day("2026-12-11"), account: zloty.id)
        let foreign = operation(1_000, .eur, on: day("2026-12-10"), account: euro.id)
        let early = operation(1_000, .eur, on: day("2026-01-10"), account: euro.id)
        let plain = TransactionExporter.makeCSV(
            transactions: [own], accounts: [zloty], categories: [], mainCurrency: .pln, rates: table
        ).csv
        XCTAssertFalse(plain.contains("Main currency"))
        let lines = TransactionExporter.makeCSV(
            transactions: [own, foreign, early], accounts: [zloty, euro], categories: [], mainCurrency: .pln, rates: table
        ).csv.split(whereSeparator: \.isNewline).map(String.init)
        XCTAssertTrue(lines[0].hasSuffix("Main currency amount,Main currency"), lines[0])
        XCTAssertTrue(lines.contains { $0.hasSuffix("42.00,PLN") }, lines.joined(separator: "\n"))
        XCTAssertTrue(lines.contains { $0.hasSuffix("5.00,PLN") })
        XCTAssertTrue(lines.contains { $0.hasSuffix(",,") })
    }

    func testTransferBetweenCurrenciesMovesEachBalanceInItsOwnCurrency() async throws {
        let deps = AppDependencies(inMemory: true)
        try await deps.bootstrap()
        let accounts: [Account] = try await deps.accounts.all()
        let cash = try XCTUnwrap(accounts.first)
        let euro = account("Euro", .eur, minor: 0)
        try await deps.accounts.save(euro)
        deps.useExchangeRates(.sample(now: Date()))

        let viewModel = AddTransactionViewModel(deps: deps)
        await viewModel.load()
        viewModel.selectedAccountId = cash.id
        viewModel.kind = .transfer
        viewModel.engine = CalculatorEngine(magnitudeOf: Money(amountMinor: 42_500, currency: .pln))
        XCTAssertTrue(viewModel.isCrossCurrency)
        XCTAssertTrue(viewModel.canSave)
        XCTAssertEqual(viewModel.makeTransaction()?.received, Money(amountMinor: 10_000, currency: .eur))
        XCTAssertEqual(viewModel.transferRateText, "1 EUR = 4.25 PLN")

        viewModel.isEditingReceived = true
        for digit in [9, 9] { viewModel.editAmount { $0.inputDigit(digit) } }
        XCTAssertEqual(viewModel.transferRateText, "1 EUR = 4.2929 PLN · your rate")
        XCTAssertTrue(viewModel.canUseOfficialRate)
        let saved = try XCTUnwrap(viewModel.makeTransaction())
        XCTAssertEqual(saved.money, Money(amountMinor: 42_500, currency: .pln))
        XCTAssertEqual(saved.received, Money(amountMinor: 9_900, currency: .eur))

        try await deps.transactions.save(saved)
        let balances = try await deps.transactions.balancesByAccount(accountIds: nil)
        XCTAssertEqual(balances[cash.id], -42_500)
        XCTAssertEqual(balances[euro.id], 9_900)
        let stored = try await deps.transactions.recent(limit: 1, accountIds: nil)
        XCTAssertEqual(stored.first, saved)

        let editor = AddTransactionViewModel(deps: deps, editing: saved)
        await editor.load()
        XCTAssertEqual(editor.makeTransaction()?.received, saved.received)

        try await deps.transactions.delete(id: saved.id)
        let after = try await deps.transactions.balancesByAccount(accountIds: nil)
        XCTAssertEqual(after[euro.id], 0)
    }

    func testTransferWithoutARateAsksForTheReceivedAmount() async throws {
        let deps = AppDependencies(inMemory: true)
        try await deps.bootstrap()
        try await deps.accounts.save(account("Euro", .eur, minor: 0))
        let viewModel = AddTransactionViewModel(deps: deps)
        await viewModel.load()
        viewModel.kind = .transfer
        viewModel.engine.inputDigit(5)
        XCTAssertFalse(viewModel.canSave)
        XCTAssertNil(viewModel.makeTransaction())
        XCTAssertEqual(viewModel.transferRateText, "No rate for this date. Enter the received amount.")
        viewModel.isEditingReceived = true
        viewModel.editAmount { $0.inputDigit(1) }
        XCTAssertEqual(viewModel.makeTransaction()?.received?.amountMinor, 100)
    }

    func testCrossCurrencyTransferSurvivesBackupAndCSV() async throws {
        let store = try makeStore()
        try await store.save(Workspace(id: Workspace.defaultId, name: "Personal"))
        let cash = account("Cash", .pln, minor: 0, main: true)
        let euro = account("Euro", .eur, minor: 0)
        try await store.save(cash)
        try await store.save(euro)
        let transfer = operation(42_500, .pln, .transfer(toAccountId: euro.id), on: day("2026-12-10"),
                                 account: cash.id, received: Money(amountMinor: 9_900, currency: .eur))
        try await store.save(transfer)

        let archive = try await store.makeBackupArchive(createdAt: day("2026-12-29"))
        XCTAssertEqual(archive.version, 2)
        let restored = try makeStore()
        try await restored.restoreSafely(from: try BackupArchive.decode(archive.encoded()), createdAt: Date()) { _ in }
        let rows = try await restored.recent(limit: 1, accountIds: nil)
        XCTAssertEqual(rows.first?.received, transfer.received)

        let csv = TransactionExporter.makeCSV(transactions: [transfer], accounts: [cash, euro], categories: []).csv
        XCTAssertTrue(csv.contains("Received amount,Received currency"))
        let plan = try TransactionImporter.parse(csv: csv)
        XCTAssertEqual(plan.rows.first?.received, transfer.received)
        let target = try makeStore()
        try await target.save(account("Cash", .pln, minor: 0, main: true))
        let result = try await target.apply(plan: try await target.resolve(plan: plan))
        XCTAssertEqual(result.imported, 1)
        let balances = try await target.balancesByAccount(accountIds: nil)
        XCTAssertEqual(Set(balances.values), [-42_500, 9_900])
    }

    func testStoreFetchesOnlyWhatItLacksAndWorksOffline() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "rates-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let calls = CallLog()
        let store = ExchangeRateStore(fileURL: file) { url in
            await calls.add(url.absoluteString)
            let body = #"{"table":"A","code":"EUR","rates":[{"no":"1","effectiveDate":"2026-12-28","mid":4.4313}]}"#
            return (Data(body.utf8), 200)
        }
        let changed = await store.update(codes: ["PLN", "EUR", "BGN"], since: day("2026-12-20"), now: day("2026-12-28"), calendar: calendar)
        XCTAssertTrue(changed)
        let urls = await calls.urls
        XCTAssertEqual(urls, ["https://api.nbp.pl/api/exchangerates/rates/a/eur/2026-12-06/2026-12-28/?format=json"])
        let rate = await store.table.rate(from: .eur, to: .pln)
        XCTAssertEqual(rate, Decimal(string: "4.4313"))

        let again = await store.update(codes: ["PLN", "EUR"], since: day("2026-12-20"), now: day("2026-12-28"), calendar: calendar)
        XCTAssertFalse(again)
        let count = await calls.urls.count
        XCTAssertEqual(count, 1)

        let offline = ExchangeRateStore(fileURL: file) { _ in throw URLError(.notConnectedToInternet) }
        let updated = await offline.update(codes: ["PLN", "EUR"], since: day("2026-12-20"), now: day("2026-12-30"), calendar: calendar)
        XCTAssertFalse(updated)
        let cached = await offline.table.rate(from: .eur, to: .pln)
        XCTAssertEqual(cached, Decimal(string: "4.4313"))
    }

    func testStoreSplitsLongHistoryAndPicksTheWeeklyTable() async {
        let calls = CallLog()
        let file = FileManager.default.temporaryDirectory.appending(path: "rates-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = ExchangeRateStore(fileURL: file) { url in
            await calls.add(url.absoluteString)
            return (Data(), 404)
        }
        _ = await store.update(codes: ["PLN", "GEL", "XXX"], since: day("2025-01-01"), now: day("2026-12-28"), calendar: calendar)
        let urls = await calls.urls
        XCTAssertEqual(urls.count, 3)
        XCTAssertTrue(urls.allSatisfy { $0.contains("/rates/b/gel/") })
    }

    func testAFailedDownloadIsTriedAgainWhenTheNetworkIsBack() async {
        let file = FileManager.default.temporaryDirectory.appending(path: "rates-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let bank = FakeBank(quotes: ["2026-12-28": "4.4313"], isOffline: true)
        let store = ExchangeRateStore(fileURL: file) { url in try await bank.answer(url) }
        let offline = await store.update(codes: ["PLN", "EUR"], since: nil, now: day("2026-12-28"), calendar: calendar)
        XCTAssertFalse(offline)

        await bank.goOnline()
        let aMinuteLater = day("2026-12-28").addingTimeInterval(60)
        let online = await store.update(codes: ["PLN", "EUR"], since: nil, now: aMinuteLater, calendar: calendar)
        XCTAssertTrue(online)
        let rate = await store.table.rate(from: .eur, to: .pln)
        XCTAssertEqual(rate, Decimal(string: "4.4313"))
    }

    func testADayThatWasAskedForTooEarlyIsAskedForAgain() async {
        let file = FileManager.default.temporaryDirectory.appending(path: "rates-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let bank = FakeBank(quotes: ["2026-12-18": "4.10"])
        let store = ExchangeRateStore(fileURL: file) { url in try await bank.answer(url) }
        _ = await store.update(codes: ["PLN", "EUR"], since: nil, now: day("2026-12-21"), calendar: calendar)
        let early = await store.table.rate(from: .eur, to: .pln, on: day("2026-12-21"), calendar: calendar)
        XCTAssertEqual(early, Decimal(string: "4.10"))

        await bank.publish("4.20", on: "2026-12-21")
        await bank.publish("4.30", on: "2026-12-22")
        _ = await store.update(codes: ["PLN", "EUR"], since: nil, now: day("2026-12-22"), calendar: calendar)
        let monday = await store.table.rate(from: .eur, to: .pln, on: day("2026-12-21"), calendar: calendar)
        XCTAssertEqual(monday, Decimal(string: "4.20"))
    }

    private actor FakeBank {
        private var quotes: [String: String]
        private var isOffline: Bool

        init(quotes: [String: String], isOffline: Bool = false) {
            self.quotes = quotes
            self.isOffline = isOffline
        }

        func goOnline() { isOffline = false }
        func publish(_ rate: String, on day: String) { quotes[day] = rate }

        func answer(_ url: URL) throws -> (Data, Int) {
            if isOffline { throw URLError(.notConnectedToInternet) }
            let days = url.pathComponents.filter { ExchangeRateTable.dayNumber(iso: $0) != nil }
            let rates = quotes.keys.sorted().filter { days[0] <= $0 && $0 <= days[1] }.map {
                #"{"no":"1","effectiveDate":"\#($0)","mid":\#(quotes[$0]!)}"#
            }
            guard !rates.isEmpty else { return (Data(), 404) }
            let list = rates.joined(separator: ",")
            return (Data(#"{"table":"A","code":"EUR","rates":[\#(list)]}"#.utf8), 200)
        }
    }

    private actor CallLog {
        var urls: [String] = []
        func add(_ url: String) { urls.append(url) }
    }
}

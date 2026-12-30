import XCTest
@testable import Rolyn

@MainActor
final class HomeAccountScopeTests: XCTestCase {

    func testTotalSkipsExcludedAndForeignCurrencyAccounts() {
        let pln = account(name: "Primary Account", currency: .pln)
        let cash = account(name: "Cash", currency: .pln)
        let savings = account(name: "Savings", currency: .pln, includeInBalance: false)
        let euro = account(name: "Euro Account", currency: Currency(code: "EUR", minorUnitExponent: 2))

        let total = HomeBalanceModel.totalBalance(
            accounts: [pln, cash, savings, euro],
            balances: [pln.id: 500_00, cash.id: 120_50, savings.id: 900_00, euro.id: 300_00],
            currency: .pln
        )

        XCTAssertEqual(total, 620_50)
    }

    func testTotalFallsBackToInitialBalance() {
        let opened = account(name: "New", currency: .pln, initialMinor: 250_00)

        let total = HomeBalanceModel.totalBalance(
            accounts: [opened],
            balances: [:],
            currency: .pln
        )

        XCTAssertEqual(total, 250_00)
    }

    /// The pager opens on the workspace total and then walks the accounts in
    /// the order the user arranged them.
    func testCardsLeadWithTheTotalThenEachAccount() {
        let main = account(name: "Primary Account", currency: .pln, isMain: true)
        let cash = account(name: "Cash", currency: .pln, sortOrder: 1)

        let cards = HomeBalanceModel.cards(
            accounts: [main, cash],
            balances: [main.id: 500_00, cash.id: 120_50],
            summaries: [],
            days: 30,
            endingAt: anchorDate
        )

        XCTAssertEqual(cards.map(\.title), ["Total balance", "Primary Account", "Cash"])
        XCTAssertNil(cards.first?.accountId)
        XCTAssertEqual(cards.map(\.id).first, "all")
        XCTAssertEqual(cards[0].balanceWhole, "620", "the first card is the workspace total")
        XCTAssertEqual(cards[1].balanceWhole, "500")
    }

    /// An account kept out of the total still owns its money — it just is not
    /// added to anybody else's number.
    func testExcludedAccountKeepsItsOwnCard() {
        let main = account(name: "Primary Account", currency: .pln, isMain: true)
        let savings = account(name: "Savings", currency: .pln, sortOrder: 1, includeInBalance: false)

        let cards = HomeBalanceModel.cards(
            accounts: [main, savings],
            balances: [main.id: 500_00, savings.id: 900_00],
            summaries: [],
            days: 30,
            endingAt: anchorDate
        )

        XCTAssertEqual(cards[0].balanceWhole, "500", "Savings is not part of the total")
        XCTAssertEqual(cards[2].title, "Savings")
        XCTAssertEqual(cards[2].balanceWhole, "900", "but the card does have its own balance")
    }

    /// There is no conversion in the app, so a foreign account is dropped from
    /// the total and shown in its own currency instead.
    func testForeignAccountIsShownInItsOwnCurrency() {
        let euro = Currency(code: "EUR", minorUnitExponent: 2)
        let main = account(name: "Primary Account", currency: .pln, isMain: true)
        let euroAccount = account(name: "Euro Account", currency: euro, sortOrder: 1)

        let cards = HomeBalanceModel.cards(
            accounts: [main, euroAccount],
            balances: [main.id: 500_00, euroAccount.id: 300_00],
            summaries: [],
            days: 30,
            endingAt: anchorDate
        )

        XCTAssertEqual(cards[0].balanceWhole, "500")
        XCTAssertEqual(
            cards[2].balanceWhole + cards[2].balanceFraction,
            Formatters.money(minor: 300_00, currency: euro)
        )
    }

    func testCardWithoutTransactionsFallsBackToItsOpeningBalance() {
        let opened = account(name: "New", currency: .pln, initialMinor: 250_00, isMain: true)

        let cards = HomeBalanceModel.cards(
            accounts: [opened],
            balances: [:],
            summaries: [],
            days: 30,
            endingAt: anchorDate
        )

        XCTAssertEqual(cards[1].balanceWhole, "250")
        XCTAssertEqual(cards[1].points.count, 30, "the chart still draws, just flat")
    }

    /// Every card counts only its own days — this is the whole point of asking
    /// the store once for the entire workspace.
    func testIncomeAndSpentCountOnlyTheCardsOwnDays() {
        let main = account(name: "Primary Account", currency: .pln, isMain: true)
        let cash = account(name: "Cash", currency: .pln, sortOrder: 1)
        let summaries = [
            summary(account: main, incomeMinor: 400_00, expenseMinor: 100_00),
            summary(account: cash, incomeMinor: 0, expenseMinor: 50_00),
        ]

        let cards = HomeBalanceModel.cards(
            accounts: [main, cash],
            balances: [main.id: 300_00, cash.id: -50_00],
            summaries: summaries,
            days: 30,
            endingAt: anchorDate
        )

        XCTAssertEqual(cards[1].incomeText, Formatters.money(minor: 400_00, currency: .pln))
        XCTAssertEqual(cards[1].spentText, Formatters.money(minor: 100_00, currency: .pln))
        XCTAssertEqual(cards[2].incomeText, Formatters.money(minor: 0, currency: .pln))
        XCTAssertEqual(cards[2].spentText, Formatters.money(minor: 50_00, currency: .pln))
        XCTAssertEqual(
            cards[0].spentText,
            Formatters.money(minor: 150_00, currency: .pln),
            "the total card sums both accounts"
        )
    }

    /// The chart is a walk backwards from the balance the card shows, so its
    /// last point has to be that balance.
    func testChartEndsOnTheBalanceTheCardShows() {
        let main = account(name: "Primary Account", currency: .pln, isMain: true)

        let cards = HomeBalanceModel.cards(
            accounts: [main],
            balances: [main.id: 300_00],
            summaries: [summary(account: main, incomeMinor: 400_00, expenseMinor: 100_00)],
            days: 30,
            endingAt: anchorDate
        )

        XCTAssertEqual(cards[1].points.last?.valueMinor, 300_00)
    }

    /// The pager holds its page by id, so a refresh must not renumber the
    /// cards under the user's finger.
    func testCardIdsAreStableAcrossRebuilds() {
        let main = account(name: "Primary Account", currency: .pln, isMain: true)
        let cash = account(name: "Cash", currency: .pln, sortOrder: 1)
        let build = {
            HomeBalanceModel.cards(
                accounts: [main, cash],
                balances: [main.id: 500_00, cash.id: 120_50],
                summaries: [],
                days: 30,
                endingAt: self.anchorDate
            )
        }

        XCTAssertEqual(build().map(\.id), build().map(\.id))
        XCTAssertEqual(build().map(\.id), ["all", main.id.uuidString, cash.id.uuidString])
    }

    /// The cards are built once per refresh, not once per frame — a swipe only
    /// re-points the pager at an array that already exists. What this guards is
    /// that widening the query to the whole workspace stays a rounding error
    /// against the 250 ms budget `HomePerformanceTests` holds `refresh()` to.
    func testBuildingEveryCardStaysWellUnderTheRefreshBudget() {
        let accounts = (0..<8).map { index in
            account(name: "Account \(index)", currency: .pln, sortOrder: index, isMain: index == 0)
        }
        let balances = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, 1_000_00) })
        let summaries = accounts.flatMap { account in
            (0..<30).map { day in
                summary(account: account, incomeMinor: 100 * day, expenseMinor: 50 * day, dayOffset: -day)
            }
        }

        let builds = 20
        var sink = 0
        let start = ContinuousClock.now
        for _ in 0..<builds {
            let cards = HomeBalanceModel.cards(
                accounts: accounts,
                balances: balances,
                summaries: summaries,
                days: 30,
                endingAt: anchorDate
            )
            sink += cards.count
        }
        let elapsed = ContinuousClock.now - start
        let ms = Double(elapsed.components.seconds) * 1_000
            + Double(elapsed.components.attoseconds) / 1e15
        let perBuild = ms / Double(builds)

        print(String(format: "PERF cards build: %.2f ms for 9 cards", perBuild))
        XCTAssertEqual(sink, builds * (accounts.count + 1))
        XCTAssertLessThan(perBuild, 25, "building the cards is noticeable next to refresh(): \(perBuild) ms")
    }

    // MARK: - Scrub tips

    /// The panel under the finger claims to show what the balance did that day,
    /// but the series only records where it stood — so the step has to be the
    /// difference from the point before it.
    func testDayChangeIsTheStepFromThePreviousPoint() {
        let tips = HomeBalanceModel.tips(points: series([100_00, 120_00, 90_00]), currency: .pln)

        XCTAssertEqual(
            tips[1].changeText,
            Formatters.money(minor: 20_00, currency: .pln, forceSign: true),
            "the day the balance rose by 20"
        )
        XCTAssertEqual(
            tips[2].changeText,
            Formatters.money(minor: -30_00, currency: .pln, forceSign: true),
            "and the day it fell by 30"
        )
        XCTAssertEqual(
            tips[2].balanceText,
            Formatters.money(minor: 90_00, currency: .pln),
            "the tooltip balance is the point's own value, not the sum of steps"
        )
    }

    /// The window opens on money carried in from before it, not on a day that
    /// earned the whole balance: the first point has no predecessor, so it
    /// reports nothing rather than a jump the size of the account.
    func testFirstPointReportsNoChange() {
        let tips = HomeBalanceModel.tips(points: series([5_000_00, 5_010_00]), currency: .pln)

        XCTAssertEqual(
            tips[0].changeText,
            Formatters.money(minor: 0, currency: .pln),
            "the first point does not invent a jump to the full balance"
        )
        XCTAssertEqual(tips[0].balanceText, Formatters.money(minor: 5_000_00, currency: .pln))
    }

    func testFlatSeriesReportsZeroEveryDay() {
        let tips = HomeBalanceModel.tips(points: series([700_00, 700_00, 700_00]), currency: .pln)
        let zero = Formatters.money(minor: 0, currency: .pln)

        XCTAssertEqual(tips.map(\.changeText), [zero, zero, zero], "with no account activity there are no changes")
    }

    /// A brand-new account with a one-day window: the difference has nothing to
    /// look back at, and the scrub still has to find a point under the finger.
    func testSinglePointSeriesStillProducesOneTip() {
        let tips = HomeBalanceModel.tips(points: series([42_00]), currency: .pln)

        XCTAssertEqual(tips.count, 1)
        XCTAssertEqual(tips[0].changeText, Formatters.money(minor: 0, currency: .pln))
        XCTAssertEqual(tips[0].valueMinor, 42_00, "the marker is placed at the tooltip value")
        XCTAssertTrue(HomeBalanceModel.tips(points: [], currency: .pln).isEmpty)
    }

    /// The line is drawn from `points` and the scrub resolves against `tips`.
    /// A tips array that is shorter, or ordered differently, would leave days
    /// on the chart that no finger can select.
    func testEveryCardCarriesOneTipPerPoint() {
        let main = account(name: "Primary Account", currency: .pln, isMain: true)
        let cash = account(name: "Cash", currency: .pln, sortOrder: 1)

        let cards = HomeBalanceModel.cards(
            accounts: [main, cash],
            balances: [main.id: 500_00, cash.id: 120_50],
            summaries: [summary(account: main, incomeMinor: 400_00, expenseMinor: 100_00)],
            days: 30,
            endingAt: anchorDate
        )

        for card in cards {
            XCTAssertEqual(
                card.tips.count,
                card.points.count,
                "every chart point must have its own tooltip: \(card.title)"
            )
            XCTAssertEqual(
                card.tips.map(\.day),
                card.points.map(\.day),
                "tooltips are in the same order as the points: \(card.title)"
            )
            XCTAssertEqual(
                card.tips.map(\.valueMinor),
                card.points.map(\.valueMinor),
                "and carry the same value: \(card.title)"
            )
        }
    }

    private var anchorDate: Date { Date(timeIntervalSince1970: 1_753_000_000) }

    /// Consecutive days from the anchor, carrying the balances given.
    private func series(_ values: [Int]) -> [BalancePoint] {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: anchorDate)
        return values.enumerated().compactMap { offset, value in
            calendar.date(byAdding: .day, value: offset, to: start)
                .map { BalancePoint(day: $0, valueMinor: value) }
        }
    }

    private func summary(
        account: Account,
        incomeMinor: Int,
        expenseMinor: Int,
        dayOffset: Int = 0
    ) -> DailySummary {
        let day = Calendar.current.date(byAdding: .day, value: dayOffset, to: anchorDate) ?? anchorDate
        return DailySummary(
            day: Calendar.current.startOfDay(for: day),
            accountId: account.id,
            currency: account.currency,
            incomeMinor: incomeMinor,
            expenseMinor: expenseMinor
        )
    }

    func testDraftContinuesSortOrderAndInheritsCurrency() {
        let euro = Currency(code: "EUR", minorUnitExponent: 2)
        let existing = [
            account(name: "Euro Account", currency: euro, sortOrder: 0),
            account(name: "Cash", currency: euro, sortOrder: 4),
        ]

        let workspaceId = UUID()
        let draft = Account.draft(after: existing, workspaceId: workspaceId)

        XCTAssertEqual(draft.workspaceId, workspaceId)
        XCTAssertEqual(draft.sortOrder, 5)
        XCTAssertEqual(draft.currency, euro)
        XCTAssertEqual(draft.initialBalance.amountMinor, 0)
        XCTAssertTrue(draft.includeInBalance)
        XCTAssertTrue(draft.name.isEmpty)
    }

    private func account(
        name: String,
        currency: Currency,
        initialMinor: Int = 0,
        sortOrder: Int = 0,
        includeInBalance: Bool = true,
        isMain: Bool = false
    ) -> Account {
        Account(
            id: UUID(),
            name: name,
            iconAsset: "creditcard.fill",
            currency: currency,
            initialBalance: Money(amountMinor: initialMinor, currency: currency),
            sortOrder: sortOrder,
            includeInBalance: includeInBalance,
            isMain: isMain
        )
    }
}

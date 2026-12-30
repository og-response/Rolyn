import Foundation
import Observation

/// The balance pager and the flat "hero" figures that ride under the focused
/// card (balance, chart, income/spent, the change badge).
///
/// `HomeViewModel` owns the scope (which account/workspace is focused) and feeds
/// this model the data a refresh already holds; the pure card builders are the
/// tested part and stay far below a frame.
@MainActor
@Observable
final class HomeBalanceModel {

    /// One page of the balance pager: the workspace total, or one account.
    ///
    /// Everything on it is already formatted — the pager is a swipe away from
    /// the frame budget, so `body` must not compute anything. `id` is stable
    /// across rebuilds so a `refresh()` never moves the page under the finger.
    struct BalanceCardModel: Identifiable, Hashable {
        /// nil — "All".
        let accountId: UUID?
        var title: String
        var balanceWhole: String
        var balanceFraction: String
        var balanceMinor: Int = 0
        var incomeText: String
        var spentText: String
        var changePercentText: String?
        var isChangePositive: Bool
        var points: [BalancePoint]
        /// The same series again, with the three strings the scrub panel shows.
        /// Empty while the card is the pre-store snapshot, whose currency is
        /// unknown — the line still draws, it just cannot be scrubbed yet.
        var tips: [BalanceTip]
        /// The top-right chip on the hero: workspace-or-account name and the
        /// currency, e.g. "Personal · PLN". Empty on the pre-store snapshot.
        var chipLabel: String = ""
        /// The account's own icon, for the selector pill. Empty on "All" and the
        /// pre-store snapshot, which draw their own glyph instead.
        var iconAsset: String = ""
        var iconColorHex: UInt32 = 0
        var imageData: Data?
        var note: String?

        var id: String { accountId?.uuidString ?? "all" }
    }

    /// One day of the balance line, ready to sit under a finger.
    ///
    /// Built once with the card rather than under the drag: a scrub changes the
    /// selection on every frame it moves, and a formatter on that path is a
    /// dropped frame. `valueMinor` rides along so the marker can be placed from
    /// the tip alone, without indexing back into `points`.
    struct BalanceTip: Identifiable, Hashable {
        var id: Date { day }
        var day: Date
        var valueMinor: Int
        var dayTitle: String
        var changeText: String
        var balanceText: String
    }

    // MARK: - Published state

    private(set) var balanceText: String = ""
    private(set) var balanceWhole: String = ""
    private(set) var balanceFraction: String = ""
    private(set) var chartPoints: [BalancePoint] = []
    private(set) var incomeText: String = ""
    private(set) var spentText: String = ""
    private(set) var changePercentText: String?
    private(set) var isChangePositive = true
    private(set) var cards: [BalanceCardModel] = []
    /// Current balance per account (initial balance + its transactions), kept so
    /// the "Your balance" editor can show and round-trip the real figure.
    private(set) var accountBalances: [UUID: Int] = [:]

    var accountCards: [BalanceCardModel] {
        cards.filter { $0.accountId != nil && !$0.title.isEmpty }
    }

    var totalNote: String? { cards.first { $0.accountId == nil }?.note }

    func focusedCard(_ id: String) -> BalanceCardModel? {
        cards.first { $0.id == id } ?? cards.first
    }

    // MARK: - Updates

    /// Rebuild every page from a completed refresh, then mirror `focusedCardId`.
    func rebuild(
        accounts: [Account],
        balances: [UUID: Int],
        summaries: [DailySummary],
        days: Int,
        endingAt now: Date,
        workspaceName: String,
        calendar: Calendar,
        focusedCardId: String,
        rates: ExchangeRateTable = .empty
    ) {
        accountBalances = balances
        cards = Self.cards(
            accounts: accounts,
            balances: balances,
            summaries: summaries,
            days: days,
            endingAt: now,
            workspaceName: workspaceName,
            calendar: calendar,
            rates: rates
        )
        focus(focusedCardId)
    }

    /// The workspace has no accounts yet — nothing to page through.
    func clearCards() {
        cards = []
    }

    /// Mirrors the open card onto the flat fields the predict sheet and the
    /// snapshot cache still read. Cheap to call the instant the scope changes,
    /// before the round-trip that will rebuild the cards.
    func focus(_ focusedCardId: String) {
        guard let card = cards.first(where: { $0.id == focusedCardId }) ?? cards.first else { return }
        balanceWhole = card.balanceWhole
        balanceFraction = card.balanceFraction
        balanceText = card.balanceWhole + card.balanceFraction
        chartPoints = card.points
        incomeText = card.incomeText
        spentText = card.spentText
        changePercentText = card.changePercentText
        isChangePositive = card.isChangePositive
    }

    /// The pre-store placeholder from the on-disk snapshot: one card at the id
    /// the scroll will rest on, so the pager has a page to draw before the store
    /// answers. The real cards replace it without moving anything.
    func applyColdStart(balanceText: String, chartPoints: [BalancePoint], accountId: UUID?) {
        self.balanceText = balanceText
        (balanceWhole, balanceFraction) = Self.split(balanceText, exponent: 2)
        self.chartPoints = chartPoints
        cards = [BalanceCardModel(
            accountId: accountId,
            title: accountId == nil ? "Total balance" : "",
            balanceWhole: balanceWhole,
            balanceFraction: balanceFraction,
            incomeText: "",
            spentText: "",
            changePercentText: nil,
            isChangePositive: true,
            points: chartPoints,
            tips: []
        )]
    }

    // MARK: - Pure builders

    /// Every page of the pager, from data the refresh already holds.
    ///
    /// `DailySummary` carries its `accountId`, so one query over the whole
    /// workspace answers for all the cards at once — swiping never goes back to
    /// the database. Pure on purpose: this is the part worth testing, and it
    /// has to stay far below a frame.
    static func cards(
        accounts: [Account],
        balances: [UUID: Int],
        summaries: [DailySummary],
        days: Int,
        endingAt now: Date,
        workspaceName: String = "",
        calendar: Calendar = .current,
        rates: ExchangeRateTable = .empty
    ) -> [BalanceCardModel] {
        guard let anchor = accounts.first(where: \.isMain) ?? accounts.first else { return [] }

        // "All" is a fixed statement about the workspace, so its currency is the
        // main account's — not whichever card happens to be open.
        let primary = anchor.currency
        let countedIds = Set(countedAccounts(accounts, rates: rates).map(\.id))
        var byAccount: [UUID: [DailySummary]] = [:]
        byAccount.reserveCapacity(accounts.count)
        var counted: [DailySummary] = []
        for summary in summaries {
            byAccount[summary.accountId, default: []].append(summary)
            if countedIds.contains(summary.accountId) { counted.append(summary) }
        }

        let totalMinor = totalBalance(accounts: accounts, balances: balances, currency: primary, rates: rates)
        var total = card(
            accountId: nil,
            title: "Total balance",
            chipName: workspaceName,
            balanceMinor: totalMinor,
            currency: primary,
            summaries: rates.converted(counted, to: primary, atRateOf: .distantFuture, calendar: calendar),
            flows: rates.converted(counted, to: primary, calendar: calendar).filter { $0.currency == primary },
            days: days,
            endingAt: now,
            calendar: calendar
        )
        total.note = rates.conversion(
            of: Set(accounts.filter(\.includeInBalance).map(\.currency.code)), to: primary, calendar: calendar
        )?.text
        var result: [BalanceCardModel] = [total]

        result.append(contentsOf: accounts.map { account in
            // An account left out of the total still owns its own balance.
            card(
                accountId: account.id,
                title: account.name,
                chipName: account.name,
                balanceMinor: balances[account.id] ?? account.initialBalance.amountMinor,
                currency: account.currency,
                summaries: (byAccount[account.id] ?? []).filter { $0.currency == account.currency },
                days: days,
                endingAt: now,
                calendar: calendar,
                iconAsset: account.iconAsset,
                iconColorHex: account.iconColorHex,
                imageData: account.imageData
            )
        })
        return result
    }

    private static func card(
        accountId: UUID?,
        title: String,
        chipName: String,
        balanceMinor: Int,
        currency: Currency,
        summaries: [DailySummary],
        flows: [DailySummary]? = nil,
        days: Int,
        endingAt now: Date,
        calendar: Calendar,
        iconAsset: String = "",
        iconColorHex: UInt32 = 0,
        imageData: Data? = nil
    ) -> BalanceCardModel {
        let points = BalanceSeriesBuilder.series(
            currentBalanceMinor: balanceMinor,
            summaries: summaries,
            days: days,
            endingAt: now,
            calendar: calendar
        )
        let (whole, fraction) = split(
            Formatters.money(minor: balanceMinor, currency: currency),
            exponent: currency.minorUnitExponent
        )
        let change = change(currentMinor: balanceMinor, points: points)
        let flows = flows ?? summaries
        return BalanceCardModel(
            accountId: accountId,
            title: title,
            balanceWhole: whole,
            balanceFraction: fraction,
            balanceMinor: balanceMinor,
            incomeText: Formatters.money(
                minor: flows.reduce(0) { $0 + $1.incomeMinor },
                currency: currency
            ),
            spentText: Formatters.money(
                minor: flows.reduce(0) { $0 + $1.expenseMinor },
                currency: currency
            ),
            changePercentText: change.text,
            isChangePositive: change.isPositive,
            points: points,
            tips: tips(points: points, currency: currency),
            chipLabel: chipName.isEmpty ? currency.code : "\(chipName) · \(currency.code)",
            iconAsset: iconAsset,
            iconColorHex: iconColorHex,
            imageData: imageData
        )
    }

    /// What the scrub panel says about each day: its date, the step the balance
    /// took that day, and where the balance stood once it had.
    ///
    /// The step is the difference from the previous point — `BalancePoint`
    /// carries a running balance, not a delta. The first point has no
    /// predecessor: its value is money carried in from before the window opened,
    /// not something that happened on that day, so it reports no change rather
    /// than a fabricated jump the size of the whole balance.
    static func tips(points: [BalancePoint], currency: Currency) -> [BalanceTip] {
        var previousMinor: Int?
        return points.map { point in
            let changeMinor = previousMinor.map { point.valueMinor - $0 } ?? 0
            previousMinor = point.valueMinor
            return BalanceTip(
                day: point.day,
                valueMinor: point.valueMinor,
                dayTitle: Formatters.dayMonthFull(point.day),
                changeText: Formatters.money(
                    minor: changeMinor,
                    currency: currency,
                    forceSign: true
                ),
                balanceText: Formatters.money(minor: point.valueMinor, currency: currency)
            )
        }
    }

    static func totalCurrency(_ accounts: [Account]) -> Currency? {
        (accounts.first(where: \.isMain) ?? accounts.first)?.currency
    }

    static func countedAccounts(_ accounts: [Account], rates: ExchangeRateTable = .empty) -> [Account] {
        guard let currency = totalCurrency(accounts) else { return [] }
        return accounts.filter { $0.includeInBalance && rates.rate(from: $0.currency, to: currency) != nil }
    }

    static func totalBalance(
        accounts: [Account],
        balances: [UUID: Int],
        currency: Currency,
        rates: ExchangeRateTable = .empty
    ) -> Int {
        accounts.filter(\.includeInBalance).reduce(0) { total, account in
            let balance = Money(
                amountMinor: balances[account.id] ?? account.initialBalance.amountMinor, currency: account.currency
            )
            return Money.saturatedAdd(total, rates.convert(balance, to: currency)?.amountMinor ?? 0)
        }
    }

    /// How far the balance moved across the chart window. Anything under a
    /// tenth of a percent is noise and reads better as no badge at all.
    static func change(currentMinor: Int, points: [BalancePoint]) -> (text: String?, isPositive: Bool) {
        guard let first = points.first?.valueMinor, first != 0 else { return (nil, true) }
        let delta = (Double(currentMinor) - Double(first))
            / Double(Money.saturatedMagnitude(first)) * 100
        guard delta.isFinite, abs(delta) >= 0.1 else { return (nil, true) }
        return (String(format: "%.1f%%", abs(delta)), delta >= 0)
    }

    static func split(_ text: String, exponent: Int) -> (String, String) {
        guard exponent > 0 else { return (text, "") }
        guard let separatorIndex = text.lastIndex(where: { $0 == "," || $0 == "." }) else {
            return (text, "")
        }
        // The last separator is the decimal point only when exactly `exponent`
        // digits follow it — the rest of the tail is the symbol, as in
        // "8 234,56 zł". Grouping runs in threes, so this is what stops a
        // zero-decimal amount — "¥1,234" — from being torn into "¥1" + ",234"
        // when the caller could not say which currency the text was in.
        let digits = text[text.index(after: separatorIndex)...].prefix(while: \.isNumber)
        guard digits.count == exponent else { return (text, "") }
        return (String(text[text.startIndex..<separatorIndex]), String(text[separatorIndex...]))
    }
}

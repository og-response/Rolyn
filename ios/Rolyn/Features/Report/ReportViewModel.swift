import Foundation
import Observation

/// Loads three month cycles (the user's own month start day — a salary cycle
/// when it is set to payday), folds them into a `FinancialReport` off the main
/// actor, and writes every sentence the screen shows. The view does no
/// arithmetic and no formatting.
@MainActor
@Observable
final class ReportViewModel {

    static let cycleCount = 3

    private(set) var report: FinancialReport?
    private(set) var errorText: String?
    private(set) var isLoaded = false
    private(set) var offset = 0
    private(set) var convertedCodes: [String] = []
    var showsPaywall = false

    private let deps: AppDependencies
    private let settings: AppSettings
    @ObservationIgnored private var generation: UInt64 = 0

    init(deps: AppDependencies, settings: AppSettings? = nil) {
        self.deps = deps
        self.settings = settings ?? .shared
    }

    var canGoForward: Bool { offset < 0 }

    func start() async {
        do {
            try await deps.bootstrap()
        } catch {
            errorText = Self.loadFailure
            return
        }
        await reload()
    }

    func previous() async {
        guard FreeTier.isPro() else { showsPaywall = true; return }
        offset -= 1
        await reload()
    }

    func next() async {
        guard canGoForward else { return }
        offset += 1
        await reload()
    }

    func reload() async {
        guard deps.isStoreReady else { return }
        generation &+= 1
        let requested = generation
        do {
            let now = deps.clock.now
            let periodSettings = settings.periodSettings
            let calendar = periodSettings.calendar()
            let scope = try await deps.activeScope(settings: settings)
            let accountIds = scope.accountIds
            let currency = scope.anchorAccount?.currency ?? settings.mainCurrency

            let cycles = (0..<Self.cycleCount).map { index in
                StatsPeriod.thisMonth.range(
                    offset: offset - (Self.cycleCount - 1 - index), now: now, settings: periodSettings
                )
            }
            guard let first = cycles.first, let last = cycles.last else { return }
            // The balance walks back from today's figure, so its daily rows have
            // to reach today even when the report looks at older cycles.
            let balanceRange = first.lowerBound...max(now, last.upperBound)

            async let transactionsRequest = deps.transactions.inRange(
                first.lowerBound...last.upperBound, accountIds: accountIds
            )
            async let categoriesRequest = deps.categories.all(workspaceId: scope.workspace.id)
            async let merchantsRequest = deps.merchants.allMerchants()
            async let rulesRequest = deps.recurringRules.all()
            async let summariesRequest = deps.transactions.summaries(in: balanceRange, accountIds: accountIds)
            async let balancesRequest = deps.transactions.balancesByAccount(accountIds: accountIds)
            let (transactions, categories, merchants, rules, summaries, balances) = try await (
                transactionsRequest, categoriesRequest, merchantsRequest, rulesRequest,
                summariesRequest, balancesRequest
            )
            guard requested == generation else { return }

            // The same accounts Home adds into its total: in scope, counted in
            // the balance, and in the report's currency.
            let scopeIds = Set(accountIds)
            let rates = deps.totalRates(settings: settings)
            let balanceAccounts = scope.accounts.filter {
                scopeIds.contains($0.id) && rates.rate(from: $0.currency, to: currency) != nil
                    && ($0.includeInBalance || scope.selectedAccountId == $0.id)
            }
            let balanceIds = Set(balanceAccounts.map(\.id))
            let balanceMinor = balanceAccounts.reduce(0) { total, account in
                let balance = Money(
                    amountMinor: balances[account.id] ?? account.initialBalance.amountMinor, currency: account.currency
                )
                return Money.saturatedAdd(total, rates.convert(balance, to: currency)?.amountMinor ?? 0)
            }
            let input = FinancialReport.Input(
                cycles: cycles,
                transactions: rates.converted(transactions, to: currency, calendar: calendar),
                categories: categories,
                merchants: merchants,
                rules: rules.filter { scopeIds.contains($0.accountId) },
                balancePoints: Self.balancePoints(
                    balanceMinor: balanceMinor,
                    summaries: rates.converted(
                        summaries.filter { balanceIds.contains($0.accountId) },
                        to: currency, atRateOf: .distantFuture, calendar: calendar
                    ).filter { $0.currency == currency },
                    from: first.lowerBound, to: last.upperBound, now: now, calendar: calendar
                ),
                currency: currency,
                now: now
            )
            let built = await Task.detached(priority: .userInitiated) {
                FinancialReport.build(input)
            }.value
            guard requested == generation else { return }
            report = built
            convertedCodes = rates.quotes.isEmpty
                ? [] : Set(transactions.map(\.money.currency.code)).subtracting([currency.code]).sorted()
            errorText = nil
            isLoaded = true
        } catch {
            guard requested == generation else { return }
            errorText = Self.loadFailure
        }
    }

    /// Daily balance from the first cycle's start to the last cycle's end,
    /// never past today: a future day has no balance yet.
    private static func balancePoints(
        balanceMinor: Int, summaries: [DailySummary],
        from start: Date, to end: Date, now: Date, calendar: Calendar
    ) -> [BalancePoint] {
        let firstDay = calendar.startOfDay(for: start)
        let today = calendar.startOfDay(for: now)
        let days = (calendar.dateComponents([.day], from: firstDay, to: today).day ?? 0) + 1
        let lastDay = calendar.startOfDay(for: min(end, now))
        return BalanceSeriesBuilder.series(
            currentBalanceMinor: balanceMinor, summaries: summaries,
            days: days, endingAt: now, calendar: calendar
        )
        .filter { $0.day >= firstDay && $0.day <= lastDay }
    }

    private static let loadFailure = "The report could not be loaded. Try again."

    // MARK: - Text

    func money(_ minor: Int, sign: Bool = false) -> String {
        Formatters.money(minor: minor, currency: report?.currency ?? .pln, forceSign: sign)
    }

    /// Whole units for chart labels and KPI tiles: "13 160 zł".
    func wholeMoney(_ minor: Int) -> String {
        Formatters.wholeMoney(minor: minor, currency: report?.currency ?? .pln)
    }

    func percent(_ value: Double) -> String {
        value.formatted(.percent.precision(.fractionLength(value < 0.1 ? 1 : 0)))
    }

    func cycleTitle(_ index: Int) -> String {
        guard let cycle = report?.cycles[safe: index] else { return "" }
        return "\(Formatters.dayMonth(cycle.range.lowerBound)) – \(Formatters.dayMonth(cycle.range.upperBound))"
    }

    /// One line under the chart axis: "17 Aug".
    func cycleShortTitle(_ index: Int) -> String {
        guard let cycle = report?.cycles[safe: index] else { return "" }
        return Formatters.dayMonth(cycle.range.lowerBound)
    }

    var rangeTitle: String {
        guard let first = report?.cycles.first, let last = report?.cycles.last else { return "" }
        let end = min(last.range.upperBound, deps.clock.now)
        return "\(Formatters.dayMonthFull(first.range.lowerBound)) – \(Formatters.dayMonthFull(end))"
    }

    /// Takeaways in Markdown so the figures can be bold. Each one is skipped
    /// when the data cannot back it.
    var takeaways: [AttributedString] {
        guard let report, !report.isEmpty else { return [] }
        var lines: [String] = []

        if let top = report.categories.first {
            lines.append("**\(escaped(top.name))** took **\(percent(report.share(of: top.totalMinor)))** of spending — **\(money(top.totalMinor))** over \(report.cycles.count) cycles.")
        }
        if let big = report.largestExpenses.first, report.largestExpenses.count > 1 {
            let without = Money.saturatedSubtract(report.cycles[big.cycleIndex].expenseMinor, big.amountMinor)
            lines.append("The largest single expense was **\(escaped(big.title))** at **\(money(big.amountMinor))**. Without it, the \(cycleTitle(big.cycleIndex)) cycle would have cost **\(money(without))**.")
        }
        if let growth = report.biggestGrowth, let pair = report.comparedCycles {
            lines.append("**\(escaped(growth.name))** grew the most: **\(money(growth.deltaMinor, sign: true))** in the cycle from \(cycleShortTitle(pair.latest)) against the one before.")
        }
        let net = report.totalNetMinor
        if report.totalIncomeMinor > 0 {
            lines.append(net >= 0
                ? "Income covered spending with **\(money(net))** to spare."
                : "Spending ran **\(money(-net))** above income.")
        }
        return lines.compactMap { try? AttributedString(markdown: $0) }
    }

    func markdown(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text)) ?? AttributedString(text)
    }

    func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "*", with: "\\*").replacingOccurrences(of: "_", with: "\\_")
    }

    var footnote: String {
        var text = "Transfers between your accounts are not counted as income or spending. Cycles start on day \(settings.periodSettings.startDayOfMonth) of each month — change it in Settings to match your payday."
        if let skipped = report?.skippedForeignCount, skipped > 0 {
            text += " \(skipped) operation\(skipped == 1 ? "" : "s") in other currencies are left out."
        } else if !convertedCodes.isEmpty {
            text += " Amounts in \(convertedCodes.joined(separator: ", ")) are converted at each day's rate."
        }
        return text
    }
}

// MARK: - Chart and table rows

extension ReportViewModel {

    struct SeriesPoint: Identifiable {
        var id: String { "\(cycle)-\(series)" }
        var cycle: String
        var series: String
        var valueMinor: Int
        var label: String
    }

    struct CategoryBar: Identifiable {
        var id: String { name }
        var name: String
        var valueMinor: Int
        var label: String
        var rank: Int
    }

    struct ChangeBar: Identifiable {
        var id: UUID
        var name: String
        var deltaMinor: Int
        var label: String
    }

    static let otherName = "Other"
    private static let stackedCategories = 5
    private static let barCategories = 8

    /// Income and spending side by side, one pair per cycle.
    var cycleBars: [SeriesPoint] {
        guard let report else { return [] }
        return report.cycles.indices.flatMap { index -> [SeriesPoint] in
            let cycle = report.cycles[index]
            return [
                SeriesPoint(cycle: cycleShortTitle(index), series: "Income",
                            valueMinor: cycle.incomeMinor, label: compact(cycle.incomeMinor)),
                SeriesPoint(cycle: cycleShortTitle(index), series: "Spending",
                            valueMinor: cycle.expenseMinor, label: compact(cycle.expenseMinor)),
            ]
        }
    }

    /// The top categories stacked per cycle, the rest folded into "Other".
    /// A user category that is itself called "Other" joins the bucket, so the
    /// legend and the chart never show two series with one name.
    private func split(_ limit: Int) -> (top: [FinancialReport.CategoryLine], rest: [FinancialReport.CategoryLine]) {
        guard let report else { return ([], []) }
        let named = report.categories.filter { $0.name != Self.otherName }
        let top = Array(named.prefix(limit))
        let topIds = Set(top.map(\.id))
        return (top, report.categories.filter { !topIds.contains($0.id) })
    }

    var stackedNames: [String] {
        let (top, rest) = split(Self.stackedCategories)
        return top.map(\.name) + (rest.isEmpty ? [] : [Self.otherName])
    }

    var stackedBars: [SeriesPoint] {
        guard let report else { return [] }
        let (top, rest) = split(Self.stackedCategories)
        return report.cycles.indices.flatMap { index -> [SeriesPoint] in
            var points = top.map {
                SeriesPoint(cycle: cycleShortTitle(index), series: $0.name,
                            valueMinor: $0.perCycleMinor[index], label: "")
            }
            if !rest.isEmpty {
                let other = rest.reduce(0) { Money.saturatedAdd($0, $1.perCycleMinor[index]) }
                points.append(SeriesPoint(cycle: cycleShortTitle(index), series: Self.otherName,
                                          valueMinor: other, label: ""))
            }
            return points
        }
    }

    var categoryBars: [CategoryBar] {
        let (top, others) = split(Self.barCategories)
        var bars = top.enumerated().map { rank, line in
            CategoryBar(name: line.name, valueMinor: line.totalMinor, label: compact(line.totalMinor), rank: rank)
        }
        let rest = others.reduce(0) { Money.saturatedAdd($0, $1.totalMinor) }
        if rest > 0 {
            bars.append(CategoryBar(name: Self.otherName, valueMinor: rest, label: compact(rest), rank: bars.count))
        }
        return bars
    }

    var changeBars: [ChangeBar] {
        guard let report else { return [] }
        return report.changes.prefix(6).map {
            ChangeBar(id: $0.id, name: $0.name, deltaMinor: $0.deltaMinor,
                      label: ($0.deltaMinor > 0 ? "+" : "")
                        + Formatters.wholeMoney(minor: $0.deltaMinor, currency: report.currency))
        }
    }

    /// Bare number in whole units, for table cells under a currency header.
    /// The whole-unit money figure without its symbol, so table columns use
    /// the same digit grouping as every headline figure.
    func amount(_ minor: Int) -> String {
        wholeMoney(minor)
            .replacingOccurrences(of: currencySymbol, with: "")
            .trimmingCharacters(in: .whitespaces)
    }

    /// "12.5k" style for bar tops, where a full figure would collide.
    func compact(_ minor: Int) -> String {
        let unit = pow(10.0, Double(report?.currency.minorUnitExponent ?? 2))
        return (Double(minor) / unit).formatted(.number.notation(.compactName).precision(.significantDigits(1...3)))
    }

    var currencySymbol: String {
        Formatters.wholeMoney(minor: 0, currency: report?.currency ?? .pln)
            .replacingOccurrences(of: "0", with: "").trimmingCharacters(in: .whitespaces)
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

import Foundation
import Observation
import os

/// Everything the Predict / Insights screens show: the balance trajectory and
/// forecast band, the "what's driving this" rows, the copy that explains the
/// method, and the retrospective insight tiles.
///
/// `HomeViewModel` feeds it the focused account's scope on every refresh; the
/// model owns its own task, selected period and latest-wins generation, so a
/// period switch never races a Home refresh and vice versa.
@MainActor
@Observable
final class HomeForecastModel {

    // MARK: - Nested view models

    struct ForecastDriver: Identifiable, Hashable {
        let id: String
        var title: String
        var value: String
        var detail: String
        var icon: String
        var isPositive: Bool?
    }

    struct ForecastEvent: Hashable {
        var day: Date
        var valueMinor: Int
        var title: String
    }

    struct PredictionHighlight: Hashable {
        var title: String
        var amountText: String
        var iconSymbol: String
        var iconColorHex: UInt32
        var imageData: Data?
    }

    /// The focused account's scope, captured on each `reload` so a later period
    /// switch can re-run without asking Home again.
    struct Scope: Sendable {
        var accountId: UUID
        var currency: Currency
        var workspaceId: UUID?
        var showsAllAccounts: Bool
        var accountName: String
        var initialBalanceMinor: Int
    }

    // MARK: - Published state

    private(set) var predictionActualPoints: [BalancePoint] = []
    private(set) var predictionForecastPoints: [BalancePoint] = []
    private(set) var predictionLowPoints: [BalancePoint] = []
    private(set) var predictionHighPoints: [BalancePoint] = []
    private(set) var actualSpendingPoints: [BalancePoint] = []
    private(set) var projectedSpendingPoints: [BalancePoint] = []
    private(set) var spendingLowPoints: [BalancePoint] = []
    private(set) var spendingHighPoints: [BalancePoint] = []
    private(set) var forecastDateRangeText = ""
    private(set) var remainingBalanceTitle = "Balance today"
    private(set) var predictedBalanceText: String = ""
    private(set) var predictedBalanceCaptionText: String = ""
    private(set) var projectedSpentText: String = ""
    private(set) var projectedSpendDetailText: String = "At your current pace"
    private(set) var lowestBalanceText: String = ""
    private(set) var lowestBalanceDetailText: String = "No dip expected"
    private(set) var lowestBalanceIsNegative = false
    private(set) var forecastStateText: String = ""
    private(set) var forecastExplanationText: String = ""
    private(set) var predictionPeriodText: String = ""
    private(set) var period: StatsPeriod = .thisMonth
    private(set) var isLoading = false
    private(set) var spendingTrendValueText: String = "—"
    private(set) var spendingTrendDetailText: String = "Waiting for training data"
    private(set) var largestExpense: PredictionHighlight?
    private(set) var largestIncome: PredictionHighlight?
    /// Retrospective tiles for the Insights screen, folded from the period's own
    /// transactions alongside the highlights so nothing is recomputed in `body`.
    private(set) var dailyAverageSpendingText: String = "—"
    private(set) var mostExpensiveDayText: String = "—"
    private(set) var mostExpensiveDayCaptionText: String = ""
    private(set) var weekendShareText: String = "0%"
    private(set) var transactionCountText: String = "0"
    /// The category used most often — reuses the highlight shape (name in
    /// `title`, its count in `amountText`) so the tile draws like the others.
    private(set) var mostUsedCategory: PredictionHighlight?
    private(set) var noSpendingStreakText: String = "—"
    private(set) var noSpendingStreakCaption: String = ""
    private(set) var emergencyCoverageText: String = "—"
    private(set) var emergencyCoverageCaption: String = ""
    /// Share of this period's income that was kept, for the hero savings bar.
    private(set) var savedShareText: String = ""
    private(set) var savedRatio: Double = 0

    private(set) var predictedDeltaText: String = ""
    private(set) var predictedSubtitleText: String = ""
    private(set) var isPredictedDeltaPositive = true
    private(set) var availableToSpendText: String = ""
    private(set) var safeDailyText: String = ""
    private(set) var expectedExpensesText: String = ""
    private(set) var expectedDailyText: String = ""
    private(set) var forecastDrivers: [ForecastDriver] = []
    private(set) var forecastEvent: ForecastEvent?

    // MARK: - Private state

    private let deps: AppDependencies
    private let settings: AppSettings
    private var task: Task<Void, Never>?
    /// Only the newest run may publish — mirrors `HomeViewModel.refreshGeneration`.
    private var generation: UInt64 = 0
    private var scope: Scope?
    private static let log = Logger(subsystem: "com.ostinos.rolyn", category: "home.forecast")

    init(deps: AppDependencies, settings: AppSettings) {
        self.deps = deps
        self.settings = settings
    }

    // MARK: - Loading

    /// Stop the in-flight run. Home calls this at the top of a refresh so a stale
    /// forecast can't publish while the new scope is still being fetched.
    func cancel() {
        task?.cancel()
    }

    /// Home resolved the focused account and its balance — rebuild the forecast.
    func reload(currentBalanceMinor: Int, scope: Scope, categories: [Category], now: Date) {
        self.scope = scope
        generation &+= 1
        let generation = self.generation
        let period = self.period
        task?.cancel()
        isLoading = true
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let input = try await loadInput(
                    period: period,
                    accountId: scope.accountId,
                    currency: scope.currency,
                    now: now
                )
                guard !Task.isCancelled,
                      generation == self.generation,
                      self.period == period else { return }
                let calendar = settings.periodSettings.calendar()
                let forecast = await Self.forecast(
                    currentBalanceMinor: currentBalanceMinor,
                    input: input,
                    accountId: scope.accountId,
                    now: now,
                    calendar: calendar
                )
                guard !Task.isCancelled,
                      generation == self.generation,
                      self.period == period else { return }
                applyPrediction(
                    currentBalanceMinor: currentBalanceMinor,
                    currency: scope.currency,
                    input: input,
                    now: now,
                    calendar: calendar,
                    forecast: forecast
                )
                updatePredictionHighlights(
                    transactions: input.transactions,
                    allTransactions: input.allTransactions,
                    summaries: input.summaries,
                    categories: categories,
                    currency: scope.currency,
                    currentBalanceMinor: currentBalanceMinor,
                    range: input.periodRange,
                    now: now,
                    calendar: calendar
                )
                isLoading = false
            } catch {
                guard !Task.isCancelled, generation == self.generation else { return }
                Self.log.error("prediction failed: \(String(describing: error))")
                isLoading = false
            }
        }
    }

    func selectPeriod(_ newPeriod: StatsPeriod) async {
        guard newPeriod != period, let scope else { return }

        let previousPeriod = period
        period = newPeriod
        generation &+= 1
        let generation = self.generation
        task?.cancel()
        isLoading = true

        do {
            let now = deps.clock.now
            async let balancesRequest = deps.transactions.balancesByAccount(
                accountIds: [scope.accountId]
            )
            async let categoriesRequest = deps.categories.all(workspaceId: scope.workspaceId)
            async let inputRequest = loadInput(
                period: newPeriod,
                accountId: scope.accountId,
                currency: scope.currency,
                now: now
            )

            let (balances, categories, input) = try await (
                balancesRequest,
                categoriesRequest,
                inputRequest
            )
            guard !Task.isCancelled, generation == self.generation, period == newPeriod else { return }

            let balance = balances[scope.accountId] ?? scope.initialBalanceMinor
            let calendar = settings.periodSettings.calendar()
            let forecast = await Self.forecast(
                currentBalanceMinor: balance,
                input: input,
                accountId: scope.accountId,
                now: now,
                calendar: calendar
            )
            guard !Task.isCancelled, generation == self.generation, period == newPeriod else { return }
            applyPrediction(
                currentBalanceMinor: balance,
                currency: scope.currency,
                input: input,
                now: now,
                calendar: calendar,
                forecast: forecast
            )
            updatePredictionHighlights(
                transactions: input.transactions,
                allTransactions: input.allTransactions,
                summaries: input.summaries,
                categories: categories,
                currency: scope.currency,
                currentBalanceMinor: balance,
                range: input.periodRange,
                now: now,
                calendar: calendar
            )
            isLoading = false
        } catch {
            guard generation == self.generation, period == newPeriod else { return }
            period = previousPeriod
            isLoading = false
        }
    }

    // MARK: - Input

    private struct PredictionInput: Sendable {
        var summaries: [DailySummary]
        var transactions: [Transaction]
        /// Every transaction for the account, so "Most used category" reflects all
        /// time rather than only the period on screen.
        var allTransactions: [Transaction]
        var recurringRules: [RecurringRule]
        var periodRange: ClosedRange<Date>
    }

    private func loadInput(
        period: StatsPeriod,
        accountId: UUID,
        currency: Currency,
        now: Date
    ) async throws -> PredictionInput {
        let periodSettings = settings.periodSettings
        let periodRange = period.range(now: now, settings: periodSettings)
        let calendar = periodSettings.calendar()
        let today = calendar.startOfDay(for: now)
        let loadStart = calendar.date(
            byAdding: .day,
            value: -364,
            to: min(calendar.startOfDay(for: periodRange.lowerBound), today)
        ) ?? today
        let loadRange = loadStart...max(periodRange.upperBound, now)

        async let summariesRequest = deps.transactions.summaries(
            in: loadRange,
            accountId: accountId
        )
        async let transactionsRequest = deps.transactions.inRange(
            periodRange,
            accountId: accountId
        )
        async let recurringRequest = deps.recurringRules.all()
        async let allTransactionsRequest = loadAllTimeTransactions(
            accountId: accountId,
            fallback: periodRange
        )

        let (summaries, transactions, recurringRules, allTransactions) = try await (
            summariesRequest,
            transactionsRequest,
            recurringRequest,
            allTransactionsRequest
        )
        return PredictionInput(
            summaries: summaries.filter { $0.currency == currency },
            transactions: transactions,
            allTransactions: allTransactions,
            recurringRules: recurringRules.filter { rule in
                guard rule.money.currency == currency else { return false }
                if rule.accountId == accountId { return true }
                if case .transfer(let targetId) = rule.kind { return targetId == accountId }
                return false
            },
            periodRange: periodRange
        )
    }

    /// The account's whole history, for all-time insight tiles. Falls back to the
    /// period when the ledger has no bounds yet (empty account).
    private func loadAllTimeTransactions(
        accountId: UUID,
        fallback: ClosedRange<Date>
    ) async throws -> [Transaction] {
        let range = try await deps.transactions.dateBounds(accountId: accountId) ?? fallback
        return try await deps.transactions.inRange(range, accountId: accountId)
    }

    /// The forecast itself is pure computation over value types, so it runs off
    /// the main actor — on a real ledger it is tens of milliseconds, and it used
    /// to land on main right after launch, exactly where a first navigation
    /// wants the frame.
    private static func forecast(
        currentBalanceMinor: Int,
        input: PredictionInput,
        accountId: UUID,
        now: Date,
        calendar: Calendar
    ) async -> BalanceForecast {
        await Task.detached(priority: .userInitiated) {
            BalanceForecaster.build(
                currentBalanceMinor: currentBalanceMinor,
                summaries: input.summaries,
                recurringRules: input.recurringRules,
                accountId: accountId,
                periodRange: input.periodRange,
                now: now,
                calendar: calendar
            )
        }.value
    }

    // MARK: - Applying a forecast

    private func applyPrediction(
        currentBalanceMinor: Int,
        currency: Currency,
        input: PredictionInput,
        now: Date,
        calendar: Calendar,
        forecast: BalanceForecast
    ) {

        remainingBalanceTitle = forecast.hasProjection ? "Left after spending"
            : (forecast.horizon == .closed ? "Closing balance" : "Balance today")
        actualSpendingPoints = forecast.actualSpending
        projectedSpendingPoints = forecast.projectedSpending
        spendingLowPoints = forecast.spendingLow
        spendingHighPoints = forecast.spendingHigh
        forecastDateRangeText = forecast.hasProjection
            ? "Today – \(Formatters.shortDate(forecast.endDay ?? now))"
            : "Selected period"
        predictionActualPoints = forecast.actual
        predictionForecastPoints = forecast.hasProjection ? forecast.projected : []
        predictionLowPoints = forecast.hasProjection ? forecast.low : []
        predictionHighPoints = forecast.hasProjection ? forecast.high : []

        predictedBalanceText = Formatters.money(minor: forecast.endBalanceMinor, currency: currency)
        predictedBalanceCaptionText = (scope?.showsAllAccounts ?? false)
            ? "\(Self.balanceCaption(for: forecast)) · \(scope?.accountName ?? "")"
            : Self.balanceCaption(for: forecast)
        forecastStateText = Self.stateText(for: forecast)

        projectedSpentText = Formatters.money(minor: forecast.projectedSpendMinor, currency: currency)
        applyLowestBalance(forecast, currency: currency)
        applyPaceCopy(forecast, currency: currency)
        applyForecastSummary(forecast, input: input, currency: currency, now: now, calendar: calendar)

        predictionPeriodText = period.title(
            now: now, settings: settings.periodSettings
        )
    }

    private func applyForecastSummary(
        _ forecast: BalanceForecast,
        input: PredictionInput,
        currency: Currency,
        now: Date,
        calendar: Calendar
    ) {
        let endDay = calendar.startOfDay(for: forecast.endDay ?? input.periodRange.upperBound)
        let today = calendar.startOfDay(for: now)
        let daysLeft = max(1, (calendar.dateComponents([.day], from: today, to: endDay).day ?? 0) + 1)

        let delta = Money.saturatedSubtract(
            forecast.endBalanceMinor,
            forecast.currentBalanceMinor
        )
        isPredictedDeltaPositive = delta >= 0
        let deltaPart = "\(delta >= 0 ? "+" : "−")\(Formatters.money(minor: Money.saturatedMagnitude(delta), currency: currency)) from today"
        predictedDeltaText = forecast.hasProjection ? deltaPart : ""
        predictedSubtitleText = forecast.hasProjection
            ? "\(Formatters.shortDate(forecast.endDay ?? endDay)) · \(deltaPart)"
            : Self.balanceCaption(for: forecast)

        let remainingIncome = max(
            0,
            Money.saturatedSubtract(
                forecast.projectedIncomeMinor,
                forecast.incomeSoFarMinor
            )
        )
        let safeDaily = ForecastInsights.safeDailyMinor(
            currentBalanceMinor: forecast.currentBalanceMinor,
            remainingIncomeMinor: remainingIncome,
            scheduledSpendMinor: forecast.scheduledSpendMinor,
            daysLeft: daysLeft
        )
        availableToSpendText = Formatters.money(minor: forecast.currentBalanceMinor, currency: currency)
        let safeDailyValue = "\(Formatters.money(minor: safeDaily, currency: currency))/day"
        safeDailyText = forecast.hasProjection
            ? "\(safeDailyValue) until \(Formatters.shortDate(endDay))"
            : (scope?.accountName ?? "")

        let remainingSpend = forecast.projectedSpending.last?.valueMinor ?? 0
        expectedExpensesText = Formatters.money(minor: remainingSpend, currency: currency)
        let dailySpend: Int
        if case .learnedPace(_, _, let dailyRateMinor, _) = forecast.basis {
            dailySpend = dailyRateMinor
        } else {
            dailySpend = remainingSpend / daysLeft
        }
        expectedDailyText = "\(Formatters.money(minor: dailySpend, currency: currency))/day"

        applyForecastDrivers(
            forecast,
            input: input,
            currency: currency,
            now: now,
            calendar: calendar,
            safeDailyValue: safeDailyValue,
            endDay: endDay
        )
    }

    private func applyForecastDrivers(
        _ forecast: BalanceForecast,
        input: PredictionInput,
        currency: Currency,
        now: Date,
        calendar: Calendar,
        safeDailyValue: String,
        endDay: Date
    ) {
        var drivers: [ForecastDriver] = []

        if let pace = ForecastInsights.paceChange(
            summaries: input.summaries,
            currency: currency,
            range: input.periodRange,
            now: now,
            calendar: calendar
        ) {
            let percent = Money.saturatedInt((abs(pace.change) * 100).rounded())
            drivers.append(
                ForecastDriver(
                    id: "pace",
                    title: pace.isMeaningful
                        ? (pace.isSlower ? "Spending slower" : "Spending faster")
                        : "Pace steady",
                    value: pace.isMeaningful ? "\(pace.isSlower ? "−" : "+")\(percent)%" : "Same",
                    detail: "vs last period",
                    icon: pace.isSlower ? "arrow.down.right" : "arrow.up.right",
                    isPositive: paceSentiment(pace, forecast: forecast)
                )
            )
        }

        if forecast.hasProjection, let day = forecast.lowestBalanceDay {
            drivers.append(
                ForecastDriver(
                    id: "lowest",
                    title: forecast.shortfallDay == nil ? "Lowest balance" : "Runs out",
                    value: Formatters.money(minor: forecast.lowestBalanceMinor, currency: currency),
                    detail: Formatters.shortDate(day),
                    icon: forecast.lowestBalanceMinor < 0 ? "exclamationmark.triangle" : "arrow.down.to.line",
                    isPositive: forecast.lowestBalanceMinor < 0 ? false : nil
                )
            )
        }

        let nextIncome = ForecastInsights.nextIncome(
            expected: forecast.expectedIncome,
            rules: input.recurringRules,
            accountId: scope?.accountId ?? UUID(),
            currency: currency,
            in: input.periodRange,
            from: now,
            calendar: calendar
        )
        if let nextIncome {
            let amount = Formatters.money(minor: nextIncome.amountMinor, currency: currency)
            drivers.append(
                ForecastDriver(
                    id: "income",
                    title: "Next income",
                    value: "+\(amount)",
                    detail: Formatters.shortDate(nextIncome.day),
                    icon: "arrow.down.circle",
                    isPositive: true
                )
            )
        }
        applyForecastEvent(nextIncome, input: input, currency: currency, calendar: calendar)

        if forecast.hasProjection {
            drivers.append(
                ForecastDriver(
                    id: "safe",
                    title: "Spending room",
                    value: safeDailyValue,
                    detail: "until \(Formatters.shortDate(endDay))",
                    icon: "checkmark.shield",
                    isPositive: nil
                )
            )
        }

        forecastDrivers = drivers
    }

    private func paceSentiment(
        _ pace: ForecastInsights.PaceChange,
        forecast: BalanceForecast
    ) -> Bool? {
        guard pace.isMeaningful else { return nil }
        if pace.isSlower { return true }
        return forecast.shortfallDay != nil || forecast.lowestBalanceMinor < 0 ? false : nil
    }

    private func applyForecastEvent(
        _ income: ForecastInsights.IncomeEvent?,
        input: PredictionInput,
        currency: Currency,
        calendar: Calendar
    ) {
        guard let income,
              let point = predictionForecastPoints.first(
                  where: { calendar.isDate($0.day, inSameDayAs: income.day) }
              )
        else {
            forecastEvent = nil
            return
        }

        let name = input.recurringRules.first {
            guard case .income = $0.kind else { return false }
            return calendar.isDate($0.nextFireDate, inSameDayAs: income.day)
        }?.name
        let amount = Formatters.money(minor: income.amountMinor, currency: currency)
        forecastEvent = ForecastEvent(
            day: point.day,
            valueMinor: point.valueMinor,
            title: "\(name ?? "Income") +\(amount)"
        )
    }

    private func applyLowestBalance(_ forecast: BalanceForecast, currency: Currency) {
        lowestBalanceIsNegative = forecast.lowestBalanceMinor < 0
        guard forecast.hasProjection else {
            lowestBalanceText = ""
            lowestBalanceDetailText = "Needs a forecast to look ahead"
            return
        }
        lowestBalanceText = Formatters.money(minor: forecast.lowestBalanceMinor, currency: currency)
        if let shortfallDay = forecast.shortfallDay {
            lowestBalanceDetailText = "Runs out on \(Formatters.shortDate(shortfallDay))"
        } else if let day = forecast.lowestBalanceDay {
            lowestBalanceDetailText = "Lowest on \(Formatters.shortDate(day))"
        } else {
            lowestBalanceDetailText = "Balance never dips below today"
        }
    }

    private func applyPaceCopy(_ forecast: BalanceForecast, currency: Currency) {
        if forecast.horizon == .closed {
            applyClosedPeriodCopy(forecast, currency: currency)
            return
        }

        switch forecast.basis {
        case .learnedPace(let windowDays, let activeDays, let dailyRateMinor, let weekdayShaped):
            let rateText = Formatters.money(minor: dailyRateMinor, currency: currency)
            spendingTrendValueText = "\(rateText)/day"
            spendingTrendDetailText = weekdayShaped
                ? "Last \(windowDays) days, shaped by weekday"
                : "Last \(windowDays) days, \(activeDays) with spending"
            projectedSpendDetailText = forecast.scheduledSpendMinor > 0
                ? "\(rateText)/day + scheduled"
                : "\(rateText)/day over \(windowDays)d"
            forecastExplanationText = """
                Your everyday spending, learned from completed days, runs about \(rateText) a day\
                \(weekdayShaped ? ", adjusted for how much you usually spend on each weekday" : ""). \
                One-off large purchases are trimmed so a single receipt can't set the pace. \
                Scheduled payments land on their own dates, and the shaded band is how far \
                total spending may vary based on past spending variability. The remaining balance also includes expected income and transfers.
                """
        case .scheduledOnly:
            spendingTrendValueText = "—"
            spendingTrendDetailText = "Not enough spending history yet"
            projectedSpendDetailText = "Scheduled payments only"
            forecastExplanationText = """
                Your everyday pace needs a few more days of records, so only the payments \
                and income you've scheduled are projected — on their exact dates, with no \
                guessing in between.
                """
        case .noSignal(let observedDays, let requiredDays):
            spendingTrendValueText = "—"
            spendingTrendDetailText = "Waiting for spending history"
            projectedSpendDetailText = "Nothing to project yet"
            forecastExplanationText = """
                Predict learns from your own records — nothing is invented for you. \
                You have \(observedDays) day\(observedDays == 1 ? "" : "s") logged; it takes \
                spending on \(requiredDays) different days, or one scheduled payment, to \
                start projecting.
                """
        }

        guard forecast.expectedIncomeMinor > 0 else { return }
        let incomeText = Formatters.money(minor: forecast.expectedIncomeMinor, currency: currency)
        let days = forecast.expectedIncome
            .map { Self.ordinal($0.dayOfMonth) }
            .joined(separator: " and the ")
        forecastExplanationText += " Money you regularly receive on the \(days) is counted too — \(incomeText) ahead, recognized from your own history."
    }

    private func applyClosedPeriodCopy(_ forecast: BalanceForecast, currency: Currency) {
        projectedSpendDetailText = "Actual spend this period"
        if case .learnedPace(let windowDays, _, let dailyRateMinor, _) = forecast.basis {
            let rateText = Formatters.money(minor: dailyRateMinor, currency: currency)
            spendingTrendValueText = "\(rateText)/day"
            spendingTrendDetailText = "Last \(windowDays) days, up to today"
        } else {
            spendingTrendValueText = "—"
            spendingTrendDetailText = "Waiting for spending history"
        }
        forecastExplanationText = """
            This period is already closed, so everything here is what actually happened — \
            nothing is projected. Pick a period that includes today to see the forecast.
            """
    }

    private static func balanceCaption(for forecast: BalanceForecast) -> String {
        switch forecast.horizon {
        case .closed:
            return "Closing balance · period ended"
        case .ahead:
            guard let endDay = forecast.endDay, forecast.hasProjection else {
                return "Balance today · nothing projected"
            }
            return forecast.horizonToIncome
                ? "Expected by your next income · \(Formatters.shortDate(endDay))"
                : "Expected on \(Formatters.shortDate(endDay))"
        }
    }

    private static func stateText(for forecast: BalanceForecast) -> String {
        if case .closed = forecast.horizon {
            return "This period has already ended — nothing left to forecast"
        }
        switch forecast.basis {
        case .noSignal:
            return "Log a few days of spending to unlock the forecast"
        case .scheduledOnly:
            return "Scheduled payments only — your spending pace needs more history"
        case .learnedPace:
            guard forecast.hasProjection, case .ahead(let days) = forecast.horizon else {
                return ""
            }
            return forecast.horizonToIncome
                ? "Projected until your next income"
                : "Projected \(days) days ahead"
        }
    }

    // MARK: - Insight tiles

    private func updatePredictionHighlights(
        transactions: [Transaction],
        allTransactions: [Transaction],
        summaries: [DailySummary],
        categories: [Category],
        currency: Currency,
        currentBalanceMinor: Int,
        range: ClosedRange<Date>,
        now: Date,
        calendar: Calendar
    ) {
        let categoryById = Dictionary(first: categories)
        largestExpense = predictionHighlight(
            transactions: transactions,
            kind: .expense,
            categories: categoryById,
            currency: currency
        )
        largestIncome = predictionHighlight(
            transactions: transactions,
            kind: .income,
            categories: categoryById,
            currency: currency
        )
        applyInsightTiles(
            transactions: transactions,
            allTransactions: allTransactions,
            summaries: summaries,
            categoryById: categoryById,
            currency: currency,
            currentBalanceMinor: currentBalanceMinor,
            range: range,
            now: now,
            calendar: calendar
        )
    }

    /// The retrospective tiles the Insights screen shows under the forecast:
    /// what an average day costs, the priciest single day, and how much of what
    /// came in was kept. Daily-average and costliest-day come straight from
    /// `SpendingInsights` — the same tested engine the Statistics tab reads —
    /// rather than being re-derived here; only the savings share is local.
    private func applyInsightTiles(
        transactions: [Transaction],
        allTransactions: [Transaction],
        summaries: [DailySummary],
        categoryById: [UUID: Category],
        currency: Currency,
        currentBalanceMinor: Int,
        range: ClosedRange<Date>,
        now: Date,
        calendar: Calendar
    ) {
        // The loaded summaries reach a year back for the forecast; the engine's
        // daily average would otherwise divide a year of spending by the
        // period's days, so it is scoped to the window on screen first.
        let periodSummaries = summaries.filter { range.contains($0.day) }
        let summary = SpendingInsights.build(
            transactions: transactions,
            summaries: periodSummaries,
            range: range,
            now: now,
            currency: currency,
            calendar: calendar
        )
        dailyAverageSpendingText = Formatters.money(minor: summary.dailyAverageMinor, currency: currency)

        if let day = summary.costliestDay {
            mostExpensiveDayText = Formatters.money(minor: day.amountMinor, currency: currency)
            mostExpensiveDayCaptionText = calendar.isDateInToday(day.day)
                ? "Today"
                : Formatters.shortDate(day.day)
        } else {
            mostExpensiveDayText = "—"
            mostExpensiveDayCaptionText = "No spending yet"
        }

        weekendShareText = summary.costliestDay == nil
            ? "—"
            : "\(Int((summary.weekendShare * 100).rounded()))%"
        transactionCountText = "\(summary.transactionCount)"

        // All-time, not the period: the most-used category answers "what do I buy
        // most", which a single month distorts.
        if let busiest = SpendingInsights.busiestCategory(in: allTransactions, currency: currency),
           let category = categoryById[busiest.categoryId] {
            mostUsedCategory = PredictionHighlight(
                title: category.name,
                amountText: "\(busiest.count)",
                iconSymbol: category.icon,
                iconColorHex: category.colorHex,
                imageData: category.imageData
            )
        } else {
            mostUsedCategory = nil
        }

        if let streak = summary.noSpendingStreak {
            noSpendingStreakText = "\(streak.dayCount)"
            noSpendingStreakCaption = streak.dayCount == 1
                ? Formatters.shortDate(streak.start)
                : "\(Formatters.shortDate(streak.start)) – \(Formatters.shortDate(streak.end))"
        } else {
            noSpendingStreakText = "0"
            noSpendingStreakCaption = ""
        }

        // How many months the balance would last at this period's daily pace.
        // Undefined with nothing spent (nothing to run down) or an empty balance.
        let monthlyBurnMinor = summary.dailyAverageMinor * 30
        if monthlyBurnMinor > 0, currentBalanceMinor > 0 {
            let months = Double(currentBalanceMinor) / Double(monthlyBurnMinor)
            let monthsText = String(format: "%.1f", months)
            emergencyCoverageText = monthsText
            emergencyCoverageCaption = "Months of spending your balance covers"
        } else {
            emergencyCoverageText = "—"
            emergencyCoverageCaption = monthlyBurnMinor == 0 ? "No spending to measure against" : ""
        }

        // Kept = income that did not go back out. Undefined when nothing came in,
        // where a percentage would be a division by zero dressed up as a fact.
        var incomeMinor = 0
        var expenseMinor = 0
        for tx in transactions where tx.money.currency == currency {
            switch tx.kind {
            case .income: incomeMinor = Money.saturatedAdd(incomeMinor, tx.money.magnitudeMinor)
            case .expense: expenseMinor = Money.saturatedAdd(expenseMinor, tx.money.magnitudeMinor)
            case .transfer, .adjustment: break
            }
        }
        if incomeMinor > 0 {
            let kept = max(0, incomeMinor - expenseMinor)
            savedRatio = min(1, Double(kept) / Double(incomeMinor))
            savedShareText = "\(Int((savedRatio * 100).rounded()))% of income saved"
        } else {
            savedRatio = 0
            savedShareText = ""
        }
    }

    private func predictionHighlight(
        transactions: [Transaction],
        kind: StatsAggregator.BreakdownKind,
        categories: [UUID: Category],
        currency: Currency
    ) -> PredictionHighlight? {
        guard let transaction = transactions
            .filter({ $0.money.currency == currency && kind.matches($0.kind) })
            .max(by: { $0.money.magnitudeMinor < $1.money.magnitudeMinor }) else {
            return nil
        }

        let category = transaction.effectiveCategoryId.flatMap { categories[$0] }
        let fallbackTitle = transaction.comment.isEmpty
            ? (kind == .expense ? "Uncategorized" : "Income")
            : transaction.comment
        return PredictionHighlight(
            title: category?.name ?? fallbackTitle,
            amountText: Formatters.money(
                minor: transaction.money.magnitudeMinor,
                currency: currency
            ),
            iconSymbol: category?.icon ?? (kind == .expense ? "cart" : "banknote"),
            iconColorHex: category?.colorHex ?? (kind == .expense ? 0xF2544B : 0x12A970),
            imageData: category?.imageData
        )
    }

    private static func ordinal(_ day: Int) -> String {
        let suffix: String
        switch (day % 10, day % 100) {
        case (1, 11), (2, 12), (3, 13): suffix = "th"
        case (1, _): suffix = "st"
        case (2, _): suffix = "nd"
        case (3, _): suffix = "rd"
        default: suffix = "th"
        }
        return "\(day)\(suffix)"
    }
}

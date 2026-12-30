import Foundation

struct BalanceForecast: Hashable, Sendable {

    enum Basis: Hashable, Sendable {
        case learnedPace(
            windowDays: Int,
            activeDays: Int,
            dailyRateMinor: Int,
            weekdayShaped: Bool
        )
        case scheduledOnly
        case noSignal(observedDays: Int, requiredDays: Int)
    }

    enum Horizon: Hashable, Sendable {
        case ahead(days: Int)
        case closed
    }

    var actual: [BalancePoint]
    var projected: [BalancePoint]
    var low: [BalancePoint]
    var high: [BalancePoint]

    var currentBalanceMinor: Int
    var endBalanceMinor: Int
    var endDay: Date?
    var lowestBalanceMinor: Int
    var lowestBalanceDay: Date?
    var shortfallDay: Date?

    var spentSoFarMinor: Int
    var incomeSoFarMinor: Int
    var projectedSpendMinor: Int
    var projectedIncomeMinor: Int
    var scheduledSpendMinor: Int
    var scheduledIncomeMinor: Int
    var expectedIncomeMinor: Int
    var expectedIncome: [IncomeExpectation]

    var elapsedDays: Int
    var periodDays: Int
    var horizon: Horizon
    var basis: Basis
    /// The horizon was cut at (just past) the next income, not the rolling window.
    var horizonToIncome: Bool = false

    // Spending is independent of balance: income and transfers must never lower it.
    var actualSpending: [BalancePoint] = []
    var projectedSpending: [BalancePoint] = []
    var spendingLow: [BalancePoint] = []
    var spendingHigh: [BalancePoint] = []

    var hasProjection: Bool { projected.count > 1 }
}

enum BalanceForecaster {

    static let maxHorizonDays = 92
    static let paceWindowDays = 60
    static let shapedWindowDays = 28
    static let shapedActiveDays = 10
    static let flatWindowDays = 7
    static let flatActiveDays = 3
    /// Rolling projection window when no upcoming income anchors the horizon.
    static let fallbackHorizonDays = 30
    /// Days shown past the next income so the payday landing is visible.
    private static let incomeBufferDays = 3
    /// EWMA half-life for the daily rate: recent weeks weigh more, so a rising or
    /// falling spending trend shows up instead of a flat 60-day mean.
    private static let paceHalfLifeDays = 18.0
    private static let weekdayShrinkage = 4.0
    private static let bandZ = 1.2816

    /// - Parameters:
    static func build(
        currentBalanceMinor: Int,
        summaries: [DailySummary],
        recurringRules: [RecurringRule],
        accountId: UUID,
        periodRange: ClosedRange<Date>,
        now: Date,
        calendar: Calendar = .current
    ) -> BalanceForecast {
        let periodStart = calendar.startOfDay(for: periodRange.lowerBound)
        let periodEnd = calendar.startOfDay(for: periodRange.upperBound)
        let anchor = calendar.startOfDay(for: now)
        let periodDays = dayCount(from: periodStart, through: periodEnd, calendar: calendar)

        let byDay = index(summaries, calendar: calendar)

        let actualEnd = min(periodEnd, anchor)
        let hasFact = actualEnd >= periodStart
        let elapsedDays = hasFact
            ? dayCount(from: periodStart, through: actualEnd, calendar: calendar)
            : 0
        let actual: [BalancePoint]
        if hasFact {
            let displayStart = max(
                periodStart,
                calendar.date(byAdding: .day, value: -(maxHorizonDays - 1), to: actualEnd) ?? periodStart
            )
            actual = BalanceSeriesBuilder.series(
                currentBalanceMinor: currentBalanceMinor,
                summaries: summaries,
                days: dayCount(from: displayStart, through: anchor, calendar: calendar),
                endingAt: anchor,
                calendar: calendar
            )
            .filter { $0.day <= actualEnd }
        } else {
            actual = []
        }

        let factSpan = hasFact ? periodStart...actualEnd : nil
        let spentSoFar = factSpan.map { sum(byDay, in: $0, calendar: calendar, of: \.expenseMinor) } ?? 0
        let incomeSoFar = factSpan.map { sum(byDay, in: $0, calendar: calendar, of: \.incomeMinor) } ?? 0

        let forecastStart = calendar.date(byAdding: .day, value: 1, to: anchor) ?? anchor
        let horizonCap = calendar.date(
            byAdding: .day, value: maxHorizonDays, to: anchor
        ) ?? periodEnd

        // Income cadence learned from history — also anchors the horizon.
        let expectations = IncomePatternDetector.detect(
            incomeDays: summaries
                .filter { $0.incomeMinor > 0 }
                .map { (day: calendar.startOfDay(for: $0.day), amountMinor: $0.incomeMinor) },
            now: now,
            calendar: calendar
        )

        // The projection runs to the next income (a few days past it, so the
        // payday landing shows), else a rolling window — never the calendar
        // period end. A period already in the past stays closed.
        let periodInPast = periodEnd < anchor
        let horizonEnd: Date
        var horizonToIncome = false
        if periodInPast {
            horizonEnd = periodEnd
        } else if let incomeDay = nextIncomeDay(
            rules: recurringRules, accountId: accountId, expectations: expectations,
            from: forecastStart, through: horizonCap, calendar: calendar
        ) {
            let padded = calendar.date(
                byAdding: .day, value: incomeBufferDays, to: incomeDay
            ) ?? incomeDay
            horizonEnd = min(horizonCap, padded)
            horizonToIncome = true
        } else {
            let rolling = calendar.date(
                byAdding: .day, value: fallbackHorizonDays, to: anchor
            ) ?? horizonCap
            horizonEnd = min(horizonCap, rolling)
        }
        let futureDays = dates(from: forecastStart, through: horizonEnd, calendar: calendar)

        var forecast = BalanceForecast(
            actual: actual,
            projected: [],
            low: [],
            high: [],
            currentBalanceMinor: currentBalanceMinor,
            endBalanceMinor: actual.last?.valueMinor ?? currentBalanceMinor,
            endDay: actual.last?.day,
            lowestBalanceMinor: actual.last?.valueMinor ?? currentBalanceMinor,
            lowestBalanceDay: currentBalanceMinor < 0 ? anchor : nil,
            shortfallDay: currentBalanceMinor < 0 ? anchor : nil,
            spentSoFarMinor: spentSoFar,
            incomeSoFarMinor: incomeSoFar,
            projectedSpendMinor: spentSoFar,
            projectedIncomeMinor: incomeSoFar,
            scheduledSpendMinor: 0,
            scheduledIncomeMinor: 0,
            expectedIncomeMinor: 0,
            expectedIncome: [],
            elapsedDays: elapsedDays,
            periodDays: periodDays,
            horizon: .closed,
            basis: .noSignal(observedDays: 0, requiredDays: flatActiveDays)
        )

        var recordedSpend = spentSoFar
        forecast.actualSpending = actual.reversed().map { point in
            let result = BalancePoint(day: point.day, valueMinor: recordedSpend)
            recordedSpend = max(0, Money.saturatedSubtract(recordedSpend, byDay[point.day]?.expenseMinor ?? 0))
            return result
        }.reversed()

        // Today is incomplete: keep its actual balance, but train on closed days.
        let learningEnd = calendar.date(byAdding: .day, value: -1, to: anchor) ?? anchor
        let pace = SpendingPace.estimate(
            byDay: byDay,
            expenseRuleDays: scheduledExpenseDays(
                rules: recurringRules, accountId: accountId,
                endingAt: learningEnd, calendar: calendar
            ),
            endingAt: learningEnd,
            calendar: calendar
        )
        if let pace {
            forecast.basis = .learnedPace(
                windowDays: pace.windowDays,
                activeDays: pace.activeDays,
                dailyRateMinor: pace.dailyRateMinor,
                weekdayShaped: pace.weekdayShaped
            )
        } else {
            forecast.basis = .noSignal(
                observedDays: SpendingPace.observedDays(
                    byDay: byDay, endingAt: learningEnd, calendar: calendar
                ),
                requiredDays: flatActiveDays
            )
        }

        guard !futureDays.isEmpty else {
            return forecast
        }

        forecast.horizon = .ahead(days: futureDays.count)
        forecast.horizonToIncome = horizonToIncome

        let scheduled = scheduledFlows(
            rules: recurringRules,
            accountId: accountId,
            futureDays: futureDays,
            calendar: calendar
        )

        let expectedIncome = IncomePatternDetector.expectedFlows(
            expectations: expectations,
            futureDays: futureDays,
            skippedDaysOfMonth: recurringRules.compactMap { rule in
                guard case .income = rule.kind, rule.accountId == accountId,
                      case .monthly(let day) = rule.schedule else { return nil }
                return day
            },
            calendar: calendar
        )
        forecast.expectedIncome = expectations

        let scheduledSpend = scheduled.values.reduce(0) {
            Money.saturatedAdd($0, $1.expenseMinor)
        }
        let scheduledIncome = scheduled.values.reduce(0) {
            Money.saturatedAdd($0, $1.incomeMinor)
        }
        forecast.scheduledSpendMinor = scheduledSpend
        forecast.scheduledIncomeMinor = scheduledIncome

        let hasScheduledSignal = !scheduled.isEmpty || !expectedIncome.isEmpty
        guard pace != nil || hasScheduledSignal else {
            return forecast
        }
        if pace == nil {
            forecast.basis = .scheduledOnly
        }

        let dailyVariance = (pace?.dailySigma ?? 0) * (pace?.dailySigma ?? 0)
        var balance = currentBalanceMinor
        var variance = 0.0
        var futureSpend = 0
        var futureIncome = 0
        var expectedIncomeTotal = 0
        var projected = [BalancePoint(day: anchor, valueMinor: balance)]
        var low = projected
        var high = projected
        forecast.projectedSpending = [BalancePoint(day: anchor, valueMinor: 0)]
        forecast.spendingLow = forecast.projectedSpending
        forecast.spendingHigh = forecast.projectedSpending
        var lowest = (minor: balance, day: currentBalanceMinor < 0 ? Date?.some(anchor) : nil)

        for day in futureDays {
            let flow = scheduled[day] ?? ScheduledFlow()
            let expected = expectedIncome[day] ?? 0
            let irregular = pace?.expected(on: day, calendar: calendar) ?? 0

            futureSpend = Money.saturatedAdd(
                futureSpend, Money.saturatedAdd(irregular, flow.expenseMinor)
            )
            futureIncome = Money.saturatedAdd(
                futureIncome, Money.saturatedAdd(flow.incomeMinor, expected)
            )
            expectedIncomeTotal = Money.saturatedAdd(expectedIncomeTotal, expected)

            balance = Money.saturatedAdd(balance, flow.incomeMinor)
            balance = Money.saturatedAdd(balance, expected)
            balance = Money.saturatedAdd(balance, flow.transferDeltaMinor)
            balance = Money.saturatedSubtract(balance, irregular)
            balance = Money.saturatedSubtract(balance, flow.expenseMinor)

            variance += dailyVariance
            let band = Money.saturatedInt((bandZ * variance.squareRoot()).rounded())

            forecast.projectedSpending.append(BalancePoint(day: day, valueMinor: futureSpend))
            forecast.spendingLow.append(BalancePoint(
                day: day, valueMinor: max(0, Money.saturatedSubtract(futureSpend, band))
            ))
            forecast.spendingHigh.append(BalancePoint(
                day: day, valueMinor: Money.saturatedAdd(futureSpend, band)
            ))

            projected.append(BalancePoint(day: day, valueMinor: balance))
            low.append(BalancePoint(
                day: day, valueMinor: Money.saturatedSubtract(balance, band)
            ))
            high.append(BalancePoint(
                day: day, valueMinor: Money.saturatedAdd(balance, band)
            ))

            if balance < lowest.minor {
                lowest = (balance, day)
            }
            if forecast.shortfallDay == nil, balance < 0 {
                forecast.shortfallDay = day
            }
        }

        forecast.projected = projected
        forecast.low = low
        forecast.high = high
        forecast.endBalanceMinor = balance
        forecast.endDay = futureDays.last
        forecast.lowestBalanceMinor = lowest.minor
        forecast.lowestBalanceDay = lowest.day
        forecast.projectedSpendMinor = Money.saturatedAdd(spentSoFar, futureSpend)
        forecast.projectedIncomeMinor = Money.saturatedAdd(incomeSoFar, futureIncome)
        forecast.expectedIncomeMinor = expectedIncomeTotal

        return forecast
    }

    // MARK: - Recurring

    private struct ScheduledFlow {
        var expenseMinor = 0
        var incomeMinor = 0
        var transferDeltaMinor = 0
    }

    private static func scheduledFlows(
        rules: [RecurringRule],
        accountId: UUID,
        futureDays: [Date],
        calendar: Calendar
    ) -> [Date: ScheduledFlow] {
        guard let first = futureDays.first, let last = futureDays.last else { return [:] }
        var result: [Date: ScheduledFlow] = [:]
        for rule in rules {
            var fireDate = RecurringEngine.firstOccurrence(
                onOrAfter: first, schedule: rule.schedule, calendar: calendar
            )
            while fireDate <= last {
                var flow = result[fireDate] ?? ScheduledFlow()
                let amount = rule.money.magnitudeMinor
                switch rule.kind {
                case .expense where rule.accountId == accountId:
                    flow.expenseMinor = Money.saturatedAdd(flow.expenseMinor, amount)
                case .income where rule.accountId == accountId:
                    flow.incomeMinor = Money.saturatedAdd(flow.incomeMinor, amount)
                case .transfer where rule.accountId == accountId:
                    flow.transferDeltaMinor = Money.saturatedSubtract(flow.transferDeltaMinor, amount)
                case .transfer(let target) where target == accountId:
                    flow.transferDeltaMinor = Money.saturatedAdd(flow.transferDeltaMinor, amount)
                default:
                    break
                }
                result[fireDate] = flow
                fireDate = RecurringEngine.next(
                    after: fireDate, schedule: rule.schedule, calendar: calendar
                )
            }
        }
        return result
    }

    /// The earliest income day (scheduled rule or learned expectation) within
    /// `start...end`, used to anchor the projection horizon to the next payday.
    private static func nextIncomeDay(
        rules: [RecurringRule],
        accountId: UUID,
        expectations: [IncomeExpectation],
        from start: Date,
        through end: Date,
        calendar: Calendar
    ) -> Date? {
        guard start <= end else { return nil }
        var best: Date?
        func consider(_ day: Date) {
            guard day >= start, day <= end else { return }
            best = best.map { min($0, day) } ?? day
        }
        for rule in rules {
            guard case .income = rule.kind, rule.accountId == accountId else { continue }
            consider(
                RecurringEngine.firstOccurrence(
                    onOrAfter: start, schedule: rule.schedule, calendar: calendar
                )
            )
        }
        let startComps = calendar.dateComponents([.year, .month], from: start)
        for expectation in expectations {
            guard let year = startComps.year, let month = startComps.month else { continue }
            // `nextMonthly` always jumps a month, so take this month's occurrence
            // first and only roll forward when it has already passed.
            let thisMonth = RecurringEngine.clampedDate(
                year: year, month: month, day: expectation.dayOfMonth, calendar: calendar
            )
            consider(
                thisMonth >= start
                    ? thisMonth
                    : RecurringEngine.nextMonthly(
                        after: thisMonth, day: expectation.dayOfMonth, calendar: calendar
                    )
            )
        }
        return best
    }

    /// Scheduled expense charges per day across the pace window, so a recurring
    /// bill isn't counted twice — once in the learned pace and once as a flow.
    private static func scheduledExpenseDays(
        rules: [RecurringRule],
        accountId: UUID,
        endingAt anchor: Date,
        calendar: Calendar
    ) -> [Date: Int] {
        let first = calendar.date(
            byAdding: .day, value: -(paceWindowDays - 1), to: anchor
        ) ?? anchor
        var result: [Date: Int] = [:]
        for rule in rules {
            guard rule.accountId == accountId, case .expense = rule.kind else { continue }
            var occurrence = RecurringEngine.firstOccurrence(
                onOrAfter: first, schedule: rule.schedule, calendar: calendar
            )
            while occurrence <= anchor {
                result[occurrence] = Money.saturatedAdd(
                    result[occurrence] ?? 0, rule.money.magnitudeMinor
                )
                occurrence = RecurringEngine.next(
                    after: occurrence, schedule: rule.schedule, calendar: calendar
                )
            }
        }
        return result
    }

    // MARK: - Helpers

    private static func index(
        _ summaries: [DailySummary],
        calendar: Calendar
    ) -> [Date: DailySummary] {
        summaries.reduce(into: [Date: DailySummary]()) { result, summary in
            let day = calendar.startOfDay(for: summary.day)
            if var existing = result[day] {
                existing.incomeMinor = Money.saturatedAdd(existing.incomeMinor, summary.incomeMinor)
                existing.expenseMinor = Money.saturatedAdd(existing.expenseMinor, summary.expenseMinor)
                existing.transferMinor = Money.saturatedAdd(existing.transferMinor, summary.transferMinor)
                result[day] = existing
            } else {
                var copy = summary
                copy.day = day
                result[day] = copy
            }
        }
    }

    private static func sum(
        _ byDay: [Date: DailySummary],
        in range: ClosedRange<Date>,
        calendar: Calendar,
        of field: KeyPath<DailySummary, Int>
    ) -> Int {
        byDay.reduce(0) { total, pair in
            range.contains(pair.key)
                ? Money.saturatedAdd(total, pair.value[keyPath: field])
                : total
        }
    }

    static func dates(from start: Date, through end: Date, calendar: Calendar) -> [Date] {
        let first = calendar.startOfDay(for: start)
        let last = calendar.startOfDay(for: end)
        guard first <= last else { return [] }
        return (0..<dayCount(from: first, through: last, calendar: calendar))
            .compactMap { calendar.date(byAdding: .day, value: $0, to: first) }
    }

    static func dayCount(from start: Date, through end: Date, calendar: Calendar) -> Int {
        max(1, (calendar.dateComponents([.day], from: start, to: end).day ?? 0) + 1)
    }

    struct SpendingPace: Hashable, Sendable {
        var baseRate: Double
        var dailySigma: Double
        var weekdayFactors: [Int: Double]
        var windowDays: Int
        var activeDays: Int
        var weekdayShaped: Bool

        var dailyRateMinor: Int { Money.saturatedInt(baseRate.rounded()) }

        func expected(on day: Date, calendar: Calendar) -> Int {
            let factor = weekdayShaped
                ? weekdayFactors[calendar.component(.weekday, from: day)] ?? 1
                : 1
            return max(0, Money.saturatedInt((baseRate * factor).rounded()))
        }

        static func observedDays(
            byDay: [Date: DailySummary],
            endingAt anchor: Date,
            calendar: Calendar
        ) -> Int {
            window(byDay: byDay, endingAt: anchor, calendar: calendar).count
        }

        static func estimate(
            byDay: [Date: DailySummary],
            expenseRuleDays: [Date: Int],
            endingAt anchor: Date,
            calendar: Calendar
        ) -> SpendingPace? {
            let days = window(byDay: byDay, endingAt: anchor, calendar: calendar)
            guard days.count >= flatWindowDays else {
                return nil
            }

            let expenses = days.map { day -> (day: Date, minor: Int) in
                let raw = byDay[day]?.expenseMinor ?? 0
                let scheduled = expenseRuleDays[day] ?? 0
                return (day, max(0, raw - scheduled))
            }
            let active = expenses.map(\.minor).filter { $0 > 0 }.sorted()
            guard active.count >= flatActiveDays else {
                return nil
            }

            let p90 = percentile(active, numerator: 9, denominator: 10)
            let cap = max(1, Money.saturatedAdd(p90, p90))
            let capped = expenses.map { (day: $0.day, minor: min($0.minor, cap)) }

            // Exponentially-weighted daily rate: a day `age` days before the anchor
            // weighs 0.5^(age / halfLife), so recent spending drives the pace and a
            // trend is captured — not averaged away over the whole window.
            let weighted = capped.map { entry -> (day: Date, minor: Int, weight: Double) in
                let age = dayCount(from: entry.day, through: anchor, calendar: calendar) - 1
                return (entry.day, entry.minor, pow(0.5, Double(age) / paceHalfLifeDays))
            }
            let weightTotal = weighted.reduce(0.0) { $0 + $1.weight }
            guard weightTotal > 0 else { return nil }
            let baseRate = weighted.reduce(0.0) {
                $0 + $1.weight * Double($1.minor)
            } / weightTotal
            guard baseRate > 0 else {
                return nil
            }

            let variance = weighted.reduce(0.0) { partial, entry in
                let delta = Double(entry.minor) - baseRate
                return partial + entry.weight * delta * delta
            } / weightTotal

            let shaped = capped.count >= shapedWindowDays && active.count >= shapedActiveDays
            return SpendingPace(
                baseRate: baseRate,
                dailySigma: variance.squareRoot(),
                weekdayFactors: shaped
                    ? weekdayFactors(weighted, baseRate: baseRate, calendar: calendar)
                    : [:],
                windowDays: capped.count,
                activeDays: active.count,
                weekdayShaped: shaped
            )
        }

        private static func window(
            byDay: [Date: DailySummary],
            endingAt anchor: Date,
            calendar: Calendar
        ) -> [Date] {
            guard let firstRecord = byDay.keys.min(), firstRecord <= anchor else { return [] }
            let earliest = calendar.date(
                byAdding: .day, value: -(paceWindowDays - 1), to: anchor
            ) ?? anchor
            return dates(from: max(earliest, firstRecord), through: anchor, calendar: calendar)
        }

        private static func weekdayFactors(
            _ window: [(day: Date, minor: Int, weight: Double)],
            baseRate: Double,
            calendar: Calendar
        ) -> [Int: Double] {
            // EWMA-weighted per-weekday means, normalised to the (also EWMA) base
            // rate — so shaping rides on top of the trend instead of averaging it
            // back out to a flat weekday mean.
            var totals: [Int: Double] = [:]
            var weights: [Int: Double] = [:]
            for entry in window {
                let weekday = calendar.component(.weekday, from: entry.day)
                totals[weekday, default: 0] += entry.weight * Double(entry.minor)
                weights[weekday, default: 0] += entry.weight
            }
            return weights.reduce(into: [Int: Double]()) { result, pair in
                let (weekday, weightSum) = pair
                guard weightSum > 0 else { return }
                let mean = (totals[weekday] ?? 0) / weightSum
                let shrink = weightSum / (weightSum + weekdayShrinkage)
                result[weekday] = 1 + (mean / baseRate - 1) * shrink
            }
        }

        private static func percentile(_ sorted: [Int], numerator: Int, denominator: Int) -> Int {
            guard !sorted.isEmpty else { return 0 }
            return sorted[min(sorted.count - 1, (sorted.count - 1) * numerator / denominator)]
        }
    }
}

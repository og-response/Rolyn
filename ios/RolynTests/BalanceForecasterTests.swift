import XCTest
@testable import Rolyn

final class BalanceForecasterTests: XCTestCase {

    private let calendar = Calendar(identifier: .gregorian)
    private let accountId = UUID()

    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    private func summary(_ date: Date, income: Int = 0, expense: Int = 0) -> DailySummary {
        DailySummary(
            day: calendar.startOfDay(for: date), accountId: accountId, currency: .pln,
            incomeMinor: income, expenseMinor: expense
        )
    }

    private func steadyHistory(
        endingAt end: Date,
        days: Int,
        expense: Int = 1_000
    ) -> [DailySummary] {
        (0..<days).compactMap { offset in
            calendar.date(byAdding: .day, value: -offset, to: end).map {
                summary($0, expense: expense)
            }
        }
    }

    private func build(
        balance: Int,
        summaries: [DailySummary],
        rules: [RecurringRule] = [],
        period: ClosedRange<Date>,
        now: Date
    ) -> BalanceForecast {
        BalanceForecaster.build(
            currentBalanceMinor: balance,
            summaries: summaries,
            recurringRules: rules,
            accountId: accountId,
            periodRange: period,
            now: now,
            calendar: calendar
        )
    }

    func testUnfinishedTodayDoesNotChangeLearnedSpendingPace() {
        let now = day(2026, 8, 10)
        let yesterday = day(2026, 8, 9)
        let history = steadyHistory(endingAt: yesterday, days: 40)
        let morning = build(balance: 100_000, summaries: history,
                            period: day(2026, 8, 1)...day(2026, 8, 31), now: now)
        let evening = build(balance: 100_000,
                            summaries: history + [summary(now, expense: 50_000)],
                            period: day(2026, 8, 1)...day(2026, 8, 31), now: now)
        XCTAssertEqual(morning.basis, evening.basis)
        XCTAssertEqual(morning.projected, evening.projected)
    }

    func testSpendingForecastAccumulatesOnlyFutureExpenses() {
        let now = day(2026, 8, 1)
        let rules = [
            RecurringRule(id: UUID(), name: "Rent", money: Money(amountMinor: 3_000, currency: .pln),
                          kind: .expense, accountId: accountId, categoryId: nil, comment: "",
                          schedule: .monthly(day: 5), nextFireDate: day(2026, 8, 5)),
            RecurringRule(id: UUID(), name: "Salary", money: Money(amountMinor: 9_000, currency: .pln),
                          kind: .income, accountId: accountId, categoryId: nil, comment: "",
                          schedule: .monthly(day: 7), nextFireDate: day(2026, 8, 7)),
            RecurringRule(id: UUID(), name: "Move money", money: Money(amountMinor: 2_000, currency: .pln),
                          kind: .transfer(toAccountId: UUID()), accountId: accountId, categoryId: nil, comment: "",
                          schedule: .monthly(day: 8), nextFireDate: day(2026, 8, 8)),
        ]
        let result = build(balance: 10_000, summaries: [summary(now, expense: 500)], rules: rules,
                           period: now...day(2026, 8, 31), now: now)
        XCTAssertEqual(result.projectedSpending.first?.valueMinor, 0)
        XCTAssertEqual(result.projectedSpending.last?.valueMinor, 3_000)
        XCTAssertEqual(result.actualSpending.last?.valueMinor, 500)
        XCTAssertEqual(result.endBalanceMinor, 14_000)
        XCTAssertEqual(result.projectedSpending.map(\.day), result.projected.map(\.day))
        XCTAssertTrue(zip(result.projectedSpending, result.projectedSpending.dropFirst())
            .allSatisfy { $0.valueMinor <= $1.valueMinor })
    }

    func testHistoricalSpendingDoesNotFallOnIncomeDays() {
        let result = build(balance: 15_000,
                           summaries: [summary(day(2026, 7, 1), expense: 1_000),
                                       summary(day(2026, 7, 2), income: 9_000),
                                       summary(day(2026, 7, 3), expense: 2_000)],
                           period: day(2026, 7, 1)...day(2026, 7, 3), now: day(2026, 8, 1))
        XCTAssertEqual(result.actualSpending.map(\.valueMinor), [1_000, 1_000, 3_000])
        XCTAssertTrue(result.projectedSpending.isEmpty)
    }

    func testSeriesIsBalanceAndFallsWithSpending() {
        let now = day(2026, 8, 10)
        let history = steadyHistory(endingAt: now, days: 40)
        let result = build(
            balance: 100_000,
            summaries: history,
            period: day(2026, 8, 1)...day(2026, 8, 31),
            now: now
        )

        XCTAssertEqual(result.actual.last?.valueMinor, 100_000, "the right edge of actuals is the current balance")
        XCTAssertGreaterThan(
            result.actual.first!.valueMinor, result.actual.last!.valueMinor,
            "the balance fell over a month of spending"
        )
        XCTAssertEqual(result.projected.first?.valueMinor, 100_000, "the forecast starts from actuals")
        XCTAssertLessThan(
            result.projected.last!.valueMinor, 100_000,
            "spending pulls the expected balance down, not up"
        )
        // No income signal → the rolling 30-day horizon, not the month end.
        XCTAssertEqual(result.projected.count, BalanceForecaster.fallbackHorizonDays + 1)
        XCTAssertEqual(Double(result.endBalanceMinor), 70_000, accuracy: 4_000)
    }

    func testClosedPeriodReportsClosedNotMissingData() {
        let now = day(2026, 8, 10)
        let history = steadyHistory(endingAt: now, days: 90)
        let result = build(
            balance: 100_000,
            summaries: history,
            period: day(2026, 7, 1)...day(2026, 7, 31),
            now: now
        )

        XCTAssertEqual(result.horizon, .closed)
        XCTAssertFalse(result.hasProjection)
        XCTAssertTrue(result.projected.isEmpty)
        XCTAssertEqual(result.actual.last?.day, calendar.startOfDay(for: day(2026, 7, 31)))
        XCTAssertEqual(result.endBalanceMinor, result.actual.last?.valueMinor)
    }

    func testPeriodEndingTodayStillProjects() {
        let period = day(2026, 9, 1)...day(2026, 9, 30)
        let history = steadyHistory(endingAt: day(2026, 9, 30), days: 60)

        let lastDay = build(balance: 100_000, summaries: history, period: period, now: day(2026, 9, 30))
        XCTAssertEqual(lastDay.horizon, .ahead(days: BalanceForecaster.fallbackHorizonDays))
        XCTAssertEqual(lastDay.projected.count, BalanceForecaster.fallbackHorizonDays + 1)
        XCTAssertEqual(lastDay.actual.last?.day, lastDay.projected.first?.day)

        let dayAfter = build(balance: 100_000, summaries: history, period: period, now: day(2026, 10, 1))
        XCTAssertEqual(dayAfter.horizon, .closed)
        XCTAssertFalse(dayAfter.hasProjection)
    }

    func testRollingHorizonIgnoresPeriodLengthWithoutIncome() {
        let now = day(2026, 8, 10)
        let history = steadyHistory(endingAt: now, days: 90)
        let result = build(
            balance: 100_000,
            summaries: history,
            period: day(1976, 8, 10)...day(2076, 8, 10),
            now: now
        )

        // A 100-year period no longer stretches the projection: with no income to
        // anchor it, the horizon is the rolling window, not the period end.
        guard case .ahead(let days) = result.horizon else {
            return XCTFail("expected a rolling horizon, got \(result.horizon)")
        }
        XCTAssertEqual(days, BalanceForecaster.fallbackHorizonDays)
        XCTAssertFalse(result.horizonToIncome)
        XCTAssertEqual(result.projected.count, BalanceForecaster.fallbackHorizonDays + 1)
        XCTAssertLessThanOrEqual(
            result.actual.count, BalanceForecaster.maxHorizonDays,
            "we also do not draw actuals 50 years back"
        )
    }

    func testShortHistoryStillProducesFlatPace() {
        let now = day(2026, 8, 10)
        let result = build(
            balance: 50_000,
            summaries: steadyHistory(endingAt: now, days: 8),
            period: day(2026, 8, 1)...day(2026, 8, 31),
            now: now
        )

        guard case .learnedPace(let windowDays, _, let rate, let shaped) = result.basis else {
            return XCTFail("expected a flat pace, got \(result.basis)")
        }
        XCTAssertEqual(windowDays, 7)
        XCTAssertEqual(rate, 1_000)
        XCTAssertFalse(shaped, "with eight days we do not build a weekday adjustment")
    }

    func testScheduledOnlyForecastWithoutSpendingHistory() {
        let now = day(2026, 8, 1)
        let rent = RecurringRule(
            id: UUID(), name: "Rent", money: Money(amountMinor: 3_000, currency: .pln),
            kind: .expense, accountId: accountId, categoryId: nil, comment: "",
            schedule: .monthly(day: 5), nextFireDate: day(2026, 8, 5)
        )
        let salary = RecurringRule(
            id: UUID(), name: "Salary", money: Money(amountMinor: 9_000, currency: .pln),
            kind: .income, accountId: accountId, categoryId: nil, comment: "",
            schedule: .monthly(day: 7), nextFireDate: day(2026, 8, 7)
        )

        let result = build(
            balance: 10_000,
            summaries: [],
            rules: [rent, salary],
            period: day(2026, 8, 1)...day(2026, 8, 10),
            now: now
        )

        XCTAssertEqual(result.basis, .scheduledOnly)
        XCTAssertTrue(result.hasProjection)
        XCTAssertEqual(result.scheduledSpendMinor, 3_000)
        XCTAssertEqual(result.scheduledIncomeMinor, 9_000)
        XCTAssertEqual(result.endBalanceMinor, 16_000)
        XCTAssertEqual(
            result.low.map(\.valueMinor), result.projected.map(\.valueMinor),
            "exact dates and amounts carry no uncertainty"
        )
    }

    func testNoSignalWhenNothingToLearnFrom() {
        let now = day(2026, 8, 1)
        let result = build(
            balance: 10_000,
            summaries: [],
            period: day(2026, 8, 1)...day(2026, 8, 10),
            now: now
        )

        guard case .noSignal(let observed, let required) = result.basis else {
            return XCTFail("expected no signal, got \(result.basis)")
        }
        XCTAssertEqual(observed, 0)
        XCTAssertEqual(required, BalanceForecaster.flatActiveDays)
        XCTAssertFalse(result.hasProjection)
    }

    func testPaceIgnoresDaysBeforeFirstRecord() {
        let now = day(2026, 8, 10)
        let result = build(
            balance: 100_000,
            summaries: steadyHistory(endingAt: now, days: 20),
            period: day(2026, 8, 1)...day(2026, 8, 31),
            now: now
        )

        guard case .learnedPace(let windowDays, let activeDays, let rate, _) = result.basis else {
            return XCTFail("expected a personal pace, got \(result.basis)")
        }
        XCTAssertEqual(windowDays, 19)
        XCTAssertEqual(activeDays, 19)
        XCTAssertEqual(rate, 1_000, "365 empty days do not lower the rate")
    }

    func testWeekdayShapingKeepsWeekendsExpensive() {
        let now = day(2026, 8, 10)
        let history = (0..<60).compactMap { offset -> DailySummary? in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: now) else { return nil }
            let weekday = calendar.component(.weekday, from: date)
            return summary(date, expense: weekday == 1 || weekday == 7 ? 3_000 : 300)
        }
        let result = build(
            balance: 500_000,
            summaries: history,
            period: day(2026, 8, 1)...day(2026, 8, 31),
            now: now
        )

        guard case .learnedPace(let windowDays, _, let rate, let shaped) = result.basis else {
            return XCTFail("expected a personal pace, got \(result.basis)")
        }
        XCTAssertEqual(windowDays, 59)
        XCTAssertTrue(shaped)
        XCTAssertEqual(Double(rate), 1_071, accuracy: 120)

        var weekendDrop = 0
        var weekdayDrop = 0
        for (index, point) in result.projected.enumerated() where index > 0 {
            let drop = result.projected[index - 1].valueMinor - point.valueMinor
            let weekday = calendar.component(.weekday, from: point.day)
            if weekday == 1 || weekday == 7 {
                weekendDrop = max(weekendDrop, drop)
            } else {
                weekdayDrop = max(weekdayDrop, drop)
            }
        }
        XCTAssertGreaterThan(weekendDrop, weekdayDrop, "a weekend day should cost more than a weekday")
    }

    func testPaceLeansOnRecentSpendingTrend() {
        let now = day(2026, 8, 10)
        // Older half spends 500/day, the recent half 1500/day. A flat mean is
        // 1000; the EWMA must lean toward the recent, faster pace.
        let history = (0..<60).compactMap { offset -> DailySummary? in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: now) else { return nil }
            return summary(date, expense: offset < 30 ? 1_500 : 500)
        }
        let result = build(
            balance: 500_000,
            summaries: history,
            period: day(2026, 8, 1)...day(2026, 8, 31),
            now: now
        )

        guard case .learnedPace(_, _, let rate, _) = result.basis else {
            return XCTFail("expected a personal pace, got \(result.basis)")
        }
        XCTAssertGreaterThan(rate, 1_200, "recent weeks weigh more than an even 1_000 mean")
        XCTAssertLessThan(rate, 1_500, "but older, slower days still pull it below the recent rate")
    }

    func testOutlierIsCappedNotIgnored() {
        let now = day(2026, 8, 10)
        var history = steadyHistory(endingAt: now, days: 40)
        history[1] = summary(day(2026, 8, 9), expense: 900_000)

        let result = build(
            balance: 500_000,
            summaries: history,
            period: day(2026, 8, 1)...day(2026, 8, 31),
            now: now
        )

        guard case .learnedPace(_, _, let rate, _) = result.basis else {
            return XCTFail("expected a personal pace, got \(result.basis)")
        }
        XCTAssertLessThan(rate, 3_000, "a one-off purchase is clipped at p90")
        XCTAssertGreaterThan(rate, 1_000, "but it is not dropped entirely")
    }

    func testRecurringExpenseIsNotDoubleCounted() {
        let now = day(2026, 8, 10)
        var history = steadyHistory(endingAt: now, days: 60)
        history = history.map { summary in
            calendar.component(.day, from: summary.day) == 5
                ? DailySummary(
                    day: summary.day, accountId: accountId, currency: .pln,
                    incomeMinor: 0, expenseMinor: summary.expenseMinor + 30_000
                )
                : summary
        }
        let rent = RecurringRule(
            id: UUID(), name: "Rent", money: Money(amountMinor: 30_000, currency: .pln),
            kind: .expense, accountId: accountId, categoryId: nil, comment: "",
            schedule: .monthly(day: 5), nextFireDate: day(2026, 9, 5)
        )

        let result = build(
            balance: 500_000,
            summaries: history,
            rules: [rent],
            period: day(2026, 8, 1)...day(2026, 8, 31),
            now: now
        )

        guard case .learnedPace(_, _, let rate, _) = result.basis else {
            return XCTFail("expected a personal pace, got \(result.basis)")
        }
        XCTAssertEqual(Double(rate), 1_000, accuracy: 250, "rent is subtracted from the pace")
        // The rolling horizon reaches into September, so the next rent (Sep 5) is
        // now a scheduled charge ahead — booked once, not double-counted in pace.
        XCTAssertEqual(result.scheduledSpendMinor, 30_000)
    }

    func testRecurringDay31IsRemovedFromPaceOnClampedFebruaryDate() {
        let now = day(2026, 3, 10)
        var history = steadyHistory(endingAt: now, days: 60)
        history = history.map { item in
            calendar.isDate(item.day, inSameDayAs: day(2026, 2, 28))
                ? summary(item.day, expense: item.expenseMinor + 30_000)
                : item
        }
        let rent = RecurringRule(
            id: UUID(), name: "Month-end rent",
            money: Money(amountMinor: 30_000, currency: .pln),
            kind: .expense, accountId: accountId, categoryId: nil, comment: "",
            schedule: .monthly(day: 31), nextFireDate: day(2026, 3, 31)
        )

        let result = build(
            balance: 500_000,
            summaries: history,
            rules: [rent],
            period: day(2026, 3, 1)...day(2026, 3, 31),
            now: now
        )

        guard case .learnedPace(_, _, let rate, _) = result.basis else {
            return XCTFail("expected learned pace, got \(result.basis)")
        }
        XCTAssertEqual(Double(rate), 1_000, accuracy: 250)
        XCTAssertEqual(result.scheduledSpendMinor, 30_000)
    }

    func testYearlyScheduledExpenseFallsInHorizon() {
        let now = day(2026, 8, 10)
        let insurance = RecurringRule(
            id: UUID(), name: "Insurance", money: Money(amountMinor: 120_000, currency: .pln),
            kind: .expense, accountId: accountId, categoryId: nil, comment: "",
            schedule: .yearly(month: 8, day: 20), nextFireDate: day(2026, 8, 20)
        )
        let result = build(
            balance: 500_000,
            summaries: steadyHistory(endingAt: now, days: 40),
            rules: [insurance],
            period: day(2026, 8, 1)...day(2026, 8, 31),
            now: now
        )

        // The Aug 20 charge sits inside the rolling 30-day horizon and is booked
        // once; a year-away charge would not appear.
        XCTAssertEqual(result.scheduledSpendMinor, 120_000)
    }

    func testAlreadyNegativeBalanceReportsShortfallTodayWithoutFutureSignal() {
        let now = day(2026, 8, 10)
        let result = build(
            balance: -100,
            summaries: [],
            period: now...now,
            now: now
        )

        XCTAssertEqual(result.shortfallDay, calendar.startOfDay(for: now))
        XCTAssertEqual(result.lowestBalanceMinor, -100)
        XCTAssertEqual(result.lowestBalanceDay, calendar.startOfDay(for: now))
    }

    func testUncertaintyBandWidensWithHorizon() {
        let now = day(2026, 8, 10)
        let history = (0..<60).compactMap { offset -> DailySummary? in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: now) else { return nil }
            return summary(date, expense: offset % 2 == 0 ? 200 : 1_800)
        }
        let result = build(
            balance: 200_000,
            summaries: history,
            period: day(2026, 8, 1)...day(2026, 8, 31),
            now: now
        )

        let widths = zip(result.high, result.low).map { $0.valueMinor - $1.valueMinor }
        XCTAssertEqual(widths.first, 0, "today there is no spread")
        XCTAssertGreaterThan(widths.last!, 0)
        XCTAssertTrue(zip(widths, widths.dropFirst()).allSatisfy { $0 <= $1 }, "the band does not narrow")
        XCTAssertTrue(
            zip(result.low, result.high).allSatisfy { $0.valueMinor <= $1.valueMinor },
            "the lower bound is not above the upper"
        )
    }

    func testShortfallDayIsReported() {
        let now = day(2026, 8, 10)
        let result = build(
            balance: 5_000,
            summaries: steadyHistory(endingAt: now, days: 40),
            period: day(2026, 8, 1)...day(2026, 8, 31),
            now: now
        )

        XCTAssertEqual(result.shortfallDay, calendar.startOfDay(for: day(2026, 8, 16)))
        XCTAssertLessThan(result.lowestBalanceMinor, 0)
        // Lowest sits at the end of the rolling horizon (30 days out), not month end.
        XCTAssertEqual(result.lowestBalanceDay, calendar.startOfDay(for: day(2026, 9, 9)))
    }

    func testRecognisedSalaryLiftsTheTrajectory() {
        let now = day(2026, 8, 10)
        var history = steadyHistory(endingAt: now, days: 120)
        for month in [5, 6, 7] {
            history.append(summary(day(2026, month, 25), income: 60_000))
        }

        let result = build(
            balance: 20_000,
            summaries: history,
            period: day(2026, 8, 1)...day(2026, 8, 31),
            now: now
        )

        XCTAssertEqual(result.expectedIncome.first?.dayOfMonth, 25)
        XCTAssertEqual(result.expectedIncomeMinor, 60_000, "the payout on the 25th falls within the horizon")
        XCTAssertNil(result.shortfallDay, "with the salary we do not go negative")
    }
}

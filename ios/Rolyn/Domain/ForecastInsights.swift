import Foundation

enum ForecastInsights {

    struct PaceChange: Hashable, Sendable {
        var change: Double
        var currentDailyMinor: Int
        var previousDailyMinor: Int

        var isSlower: Bool { change < 0 }
        var isMeaningful: Bool { abs(change) >= 0.05 }
    }

    static func paceChange(
        summaries: [DailySummary],
        currency: Currency,
        range: ClosedRange<Date>,
        now: Date,
        calendar: Calendar = .current
    ) -> PaceChange? {
        let start = calendar.startOfDay(for: range.lowerBound)
        let today = min(calendar.startOfDay(for: now), calendar.startOfDay(for: range.upperBound))
        guard today >= start else { return nil }

        let days = (calendar.dateComponents([.day], from: start, to: today).day ?? 0) + 1
        guard days > 0,
              let previousEnd = calendar.date(byAdding: .day, value: -1, to: start),
              let previousStart = calendar.date(byAdding: .day, value: -(days - 1), to: previousEnd)
        else { return nil }

        let current = spend(summaries, currency: currency, from: start, to: today, calendar: calendar)
        let previous = spend(
            summaries, currency: currency, from: previousStart, to: previousEnd, calendar: calendar
        )
        guard previous > 0, current > 0 else { return nil }

        let currentDaily = current / days
        let previousDaily = previous / days
        guard previousDaily > 0 else { return nil }

        return PaceChange(
            change: Double(currentDaily - previousDaily) / Double(previousDaily),
            currentDailyMinor: currentDaily,
            previousDailyMinor: previousDaily
        )
    }

    private static func spend(
        _ summaries: [DailySummary],
        currency: Currency,
        from start: Date,
        to end: Date,
        calendar: Calendar
    ) -> Int {
        summaries.reduce(0) { total, summary in
            guard summary.currency == currency else { return total }
            let day = calendar.startOfDay(for: summary.day)
            guard day >= start, day <= end else { return total }
            return total + summary.expenseMinor
        }
    }

    struct IncomeEvent: Hashable, Sendable {
        var day: Date
        var amountMinor: Int
        var isScheduled: Bool
    }

    static func nextIncome(
        expected: [IncomeExpectation],
        rules: [RecurringRule],
        accountId: UUID,
        currency: Currency,
        in range: ClosedRange<Date>,
        from now: Date,
        calendar: Calendar = .current
    ) -> IncomeEvent? {
        let today = calendar.startOfDay(for: now)
        let end = calendar.startOfDay(for: range.upperBound)
        guard today <= end else { return nil }

        var events: [IncomeEvent] = []

        for rule in rules {
            guard case .income = rule.kind,
                  rule.accountId == accountId,
                  rule.money.currency == currency else { continue }
            let day = calendar.startOfDay(for: rule.nextFireDate)
            guard day >= today, day <= end else { continue }
            events.append(
                IncomeEvent(day: day, amountMinor: rule.money.magnitudeMinor, isScheduled: true)
            )
        }

        for expectation in expected {
            guard let day = upcomingDay(
                ofMonth: expectation.dayOfMonth, from: today, until: end, calendar: calendar
            ) else { continue }
            events.append(
                IncomeEvent(
                    day: day,
                    amountMinor: Money.saturatedMagnitude(expectation.amountMinor),
                    isScheduled: false
                )
            )
        }

        return events.min {
            $0.day == $1.day ? ($0.isScheduled && !$1.isScheduled) : $0.day < $1.day
        }
    }

    private static func upcomingDay(
        ofMonth dayOfMonth: Int,
        from today: Date,
        until end: Date,
        calendar: Calendar
    ) -> Date? {
        for monthOffset in 0...1 {
            guard let month = calendar.date(byAdding: .month, value: monthOffset, to: today),
                  let candidate = clampedDay(dayOfMonth, inMonthOf: month, calendar: calendar)
            else { continue }
            if candidate >= today && candidate <= end { return candidate }
        }
        return nil
    }

    private static func clampedDay(_ day: Int, inMonthOf date: Date, calendar: Calendar) -> Date? {
        var components = calendar.dateComponents([.year, .month], from: date)
        components.day = 1
        guard let firstOfMonth = calendar.date(from: components),
              let monthDays = calendar.range(of: .day, in: .month, for: firstOfMonth)
        else { return nil }
        components.day = min(max(1, day), monthDays.count)
        return calendar.date(from: components).map { calendar.startOfDay(for: $0) }
    }

    static func safeDailyMinor(
        currentBalanceMinor: Int,
        remainingIncomeMinor: Int,
        scheduledSpendMinor: Int,
        daysLeft: Int
    ) -> Int {
        let free = currentBalanceMinor + remainingIncomeMinor - scheduledSpendMinor
        return max(0, free) / max(1, daysLeft)
    }
}

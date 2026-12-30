import Foundation

/// Facts a period already contains but never states: what a day costs on
/// average, which single expense dominated it, which day hurt, how much of it
/// happened at the weekend.
///
/// Pure and total: every field is either a number the data supports or nil.
/// Nothing here reads the clock or the calendar on its own — both arrive as
/// arguments, which is what makes the whole thing testable.
enum SpendingInsights {

    struct Summary: Hashable, Sendable {
        var dailyAverageMinor: Int
        var largest: LargestExpense?
        var costliestDay: CostliestDay?
        /// Share of spending that fell on Saturday or Sunday, 0…1.
        var weekendShare: Double
        var transactionCount: Int
        var busiestCategory: BusiestCategory?
        /// The longest run of consecutive days with no spending. Nil when every
        /// elapsed day of the period had at least one expense.
        var noSpendingStreak: NoSpendingStreak?
    }

    struct LargestExpense: Hashable, Sendable {
        var amountMinor: Int
        var categoryId: UUID?
        var day: Date
    }

    struct CostliestDay: Hashable, Sendable {
        var day: Date
        var amountMinor: Int
    }

    struct BusiestCategory: Hashable, Sendable {
        var categoryId: UUID
        var count: Int
        var amountMinor: Int
    }

    struct NoSpendingStreak: Hashable, Sendable {
        var dayCount: Int
        var start: Date
        var end: Date
    }

    static func build(
        transactions: [Transaction],
        summaries: [DailySummary],
        range: ClosedRange<Date>,
        now: Date,
        currency: Currency,
        calendar: Calendar = .current
    ) -> Summary {
        let expenses = transactions.filter {
            $0.kind == .expense && $0.money.currency == currency
        }
        let ownSummaries = summaries.filter { $0.currency == currency }

        return Summary(
            dailyAverageMinor: dailyAverage(
                summaries: ownSummaries, range: range, now: now, calendar: calendar
            ),
            largest: largest(expenses),
            costliestDay: costliestDay(summaries: ownSummaries, calendar: calendar),
            weekendShare: weekendShare(summaries: ownSummaries, calendar: calendar),
            transactionCount: expenses.count,
            busiestCategory: busiestCategory(expenses),
            noSpendingStreak: noSpendingStreak(
                summaries: ownSummaries, range: range, now: now, calendar: calendar
            )
        )
    }

    /// The longest unbroken run of days with no spending, over the days of the
    /// period that have already happened. The future is not a streak — it simply
    /// has not been spent in yet — so the walk stops at `now`.
    private static func noSpendingStreak(
        summaries: [DailySummary],
        range: ClosedRange<Date>,
        now: Date,
        calendar: Calendar
    ) -> NoSpendingStreak? {
        let spentDays = Set(
            summaries
                .filter { $0.expenseMinor > 0 }
                .map { calendar.startOfDay(for: $0.day) }
        )
        let start = calendar.startOfDay(for: range.lowerBound)
        let end = min(calendar.startOfDay(for: range.upperBound), calendar.startOfDay(for: now))
        guard start <= end else { return nil }

        var best: (count: Int, start: Date, end: Date)?
        var runStart: Date?
        var runCount = 0
        var day = start
        while day <= end {
            if spentDays.contains(day) {
                runStart = nil
                runCount = 0
            } else {
                if runStart == nil { runStart = day }
                runCount += 1
                if best == nil || runCount > best!.count {
                    best = (runCount, runStart ?? day, day)
                }
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        guard let best, best.count > 0 else { return nil }
        return NoSpendingStreak(dayCount: best.count, start: best.start, end: best.end)
    }

    /// Averaged over the days of the period, not over the days that happen to
    /// have transactions — spending nothing on Tuesday is part of the average.
    ///
    /// Days that have not happened yet are the exception: they hold no spending
    /// because they do not exist, so counting them would report a third of the
    /// real figure on the 10th of the month. The divisor therefore stops at
    /// `now` whenever `now` falls inside the period; a period already over is
    /// divided by all of its days, exactly as before.
    private static func dailyAverage(
        summaries: [DailySummary],
        range: ClosedRange<Date>,
        now: Date,
        calendar: Calendar
    ) -> Int {
        let start = calendar.startOfDay(for: range.lowerBound)
        let end = calendar.startOfDay(for: range.upperBound)
        let elapsedEnd = min(end, max(start, calendar.startOfDay(for: now)))
        let days = (calendar.dateComponents([.day], from: start, to: elapsedEnd).day ?? 0) + 1
        guard days > 0 else { return 0 }
        let total = summaries.reduce(0) { Money.saturatedAdd($0, $1.expenseMinor) }
        return total / days
    }

    private static func largest(_ expenses: [Transaction]) -> LargestExpense? {
        guard let top = expenses.max(by: { $0.money.magnitudeMinor < $1.money.magnitudeMinor })
        else { return nil }
        return LargestExpense(
            amountMinor: top.money.magnitudeMinor,
            categoryId: top.categoryId,
            day: top.date
        )
    }

    private static func costliestDay(
        summaries: [DailySummary],
        calendar: Calendar
    ) -> CostliestDay? {
        var byDay: [Date: Int] = [:]
        for summary in summaries where summary.expenseMinor > 0 {
            let day = calendar.startOfDay(for: summary.day)
            byDay[day] = Money.saturatedAdd(byDay[day] ?? 0, summary.expenseMinor)
        }
        guard let top = byDay.max(by: { $0.value < $1.value }) else { return nil }
        return CostliestDay(day: top.key, amountMinor: top.value)
    }

    private static func weekendShare(
        summaries: [DailySummary],
        calendar: Calendar
    ) -> Double {
        let total = summaries.reduce(0) { Money.saturatedAdd($0, $1.expenseMinor) }
        guard total > 0 else { return 0 }
        let weekend = summaries
            .filter { calendar.isDateInWeekend($0.day) }
            .reduce(0) { Money.saturatedAdd($0, $1.expenseMinor) }
        return Double(weekend) / Double(total)
    }

    /// Busiest by count, not by amount: the largest expense already answers
    /// "where did the money go", this answers "what do I keep doing".
    /// Most-used expense category across the given transactions, by frequency
    /// then amount. Feeds the all-time "Most used category" insight tile.
    static func busiestCategory(in transactions: [Transaction], currency: Currency) -> BusiestCategory? {
        busiestCategory(transactions.filter { $0.kind == .expense && $0.money.currency == currency })
    }

    private static func busiestCategory(_ expenses: [Transaction]) -> BusiestCategory? {
        var counts: [UUID: (count: Int, amount: Int)] = [:]
        for expense in expenses {
            guard let id = expense.categoryId else { continue }
            let current = counts[id] ?? (0, 0)
            counts[id] = (
                current.count + 1,
                Money.saturatedAdd(current.amount, expense.money.magnitudeMinor)
            )
        }
        guard let top = counts.max(by: { ($0.value.count, $0.value.amount) < ($1.value.count, $1.value.amount) })
        else { return nil }
        return BusiestCategory(
            categoryId: top.key,
            count: top.value.count,
            amountMinor: top.value.amount
        )
    }
}

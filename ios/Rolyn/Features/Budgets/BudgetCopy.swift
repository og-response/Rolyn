import Foundation

@MainActor
enum BudgetCopy {
    static func period(
        _ range: ClosedRange<Date>, offset: Int, now: Date, settings: PeriodSettings
    ) -> String {
        settings.startDayOfMonth == 1
            ? StatsPeriod.thisMonth.title(offset: offset, now: now, settings: settings)
            : "\(Formatters.shortDate(range.lowerBound)) – \(Formatters.shortDate(range.upperBound))"
    }

    static func used(spentMinor: Int, limitMinor: Int, currency: Currency) -> String {
        let spent = Formatters.wholeMoney(minor: spentMinor, currency: currency)
        return "\(spent) of \(Formatters.wholeMoney(minor: limitMinor, currency: currency))"
    }

    static func perDay(_ minor: Int, currency: Currency) -> String {
        let amount = minor == 0
            ? Formatters.wholeMoney(minor: 0, currency: currency)
            : Formatters.wholeMoneyDown(minor: minor, currency: currency)
        return "\(amount) a day"
    }

    static func due(_ progress: BudgetEngine.Progress, currency: Currency) -> String? {
        guard progress.dueMinor > 0, let first = progress.dueDates.first else { return nil }
        let amount = Formatters.wholeMoney(minor: progress.dueMinor, currency: currency)
        return progress.dueDates.count == 1
            ? "\(amount) due \(Formatters.shortDate(first))"
            : "\(amount) in \(progress.dueDates.count) payments"
    }
}

extension BudgetsViewModel.Overview {
    @MainActor
    init(
        _ summary: BudgetEngine.Summary, count: Int, pace: Double, daysLeft: Int, isCurrentPeriod: Bool, currency: Currency
    ) {
        let remaining = summary.remainingMinor
        let expected = Int((Double(summary.limitMinor) * pace).rounded())
        let ahead = Money.saturatedSubtract(summary.spentMinor, expected)
        let isAhead = ahead > summary.limitMinor / 100
        self.init(
            leftMinor: remaining,
            leftText: Formatters.money(minor: remaining, currency: currency),
            amountText: Formatters.money(minor: Money.saturatedMagnitude(remaining), currency: currency),
            limitText: "of \(Formatters.wholeMoney(minor: summary.limitMinor, currency: currency))",
            perDayText: remaining > 0 && isCurrentPeriod
                ? BudgetCopy.perDay(max(0, summary.freeMinor) / daysLeft, currency: currency) : nil,
            daysText: daysLeft == 1 ? "last day" : "\(daysLeft) days left",
            overText: summary.overCount == 0 ? nil : "\(summary.overCount) of \(count) over",
            usedText: BudgetCopy.used(spentMinor: summary.spentMinor, limitMinor: summary.limitMinor, currency: currency),
            paceText: remaining < 0 ? nil
                : isAhead ? "\(Formatters.wholeMoney(minor: ahead, currency: currency)) over pace" : "On pace",
            dueText: summary.dueMinor > 0
                ? "\(Formatters.wholeMoney(minor: summary.dueMinor, currency: currency)) still to be paid" : nil,
            ratio: min(1, max(0, summary.ratio)),
            overshoot: summary.overshootRatio,
            dueRatio: summary.dueRatio,
            isOver: remaining < 0,
            isAheadOfPace: isAhead
        )
    }
}

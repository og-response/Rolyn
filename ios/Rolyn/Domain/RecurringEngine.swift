import Foundation

enum RecurringEngine {

    struct Generated: Hashable, Sendable {
        var transaction: Transaction
        var rule: RecurringRule
    }

    static func clampedDate(year: Int, month: Int, day: Int, calendar: Calendar) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = 1
        guard let firstOfMonth = calendar.date(from: components),
              let range = calendar.range(of: .day, in: .month, for: firstOfMonth) else {
            return calendar.date(from: components) ?? Date(timeIntervalSince1970: 0)
        }
        var targetComps = calendar.dateComponents([.year, .month], from: firstOfMonth)
        targetComps.day = min(day, range.count)
        return calendar.startOfDay(for: calendar.date(from: targetComps) ?? firstOfMonth)
    }

    static func nextMonthly(after date: Date, day: Int, calendar: Calendar) -> Date {
        let startOfCurrent = calendar.startOfDay(for: date)
        let comps = calendar.dateComponents([.year, .month], from: startOfCurrent)
        guard let year = comps.year, let month = comps.month else { return date }

        var baseComponents = DateComponents()
        baseComponents.year = year
        baseComponents.month = month
        baseComponents.day = 1
        guard let firstOfCurrentMonth = calendar.date(from: baseComponents) else {
            return date
        }

        guard let firstOfNextMonth = calendar.date(byAdding: .month, value: 1, to: firstOfCurrentMonth) else {
            return date
        }

        let nextComps = calendar.dateComponents([.year, .month], from: firstOfNextMonth)
        guard let nextYear = nextComps.year, let nextMonth = nextComps.month else { return date }

        var next = clampedDate(year: nextYear, month: nextMonth, day: day, calendar: calendar)

        if next <= startOfCurrent {
            if let firstOfSubsequentMonth = calendar.date(byAdding: .month, value: 1, to: firstOfNextMonth) {
                let subComps = calendar.dateComponents([.year, .month], from: firstOfSubsequentMonth)
                if let subYear = subComps.year, let subMonth = subComps.month {
                    next = clampedDate(year: subYear, month: subMonth, day: day, calendar: calendar)
                }
            }
        }
        return next
    }

    static func nextYearly(after date: Date, month: Int, day: Int, calendar: Calendar) -> Date {
        let start = calendar.startOfDay(for: date)
        let year = calendar.component(.year, from: start)
        let candidate = clampedDate(year: year, month: month, day: day, calendar: calendar)
        if candidate > start { return candidate }
        return clampedDate(year: year + 1, month: month, day: day, calendar: calendar)
    }

    /// The next occurrence strictly after `date`, for any schedule cadence.
    static func next(after date: Date, schedule: RecurringRule.Schedule, calendar: Calendar) -> Date {
        switch schedule {
        case .monthly(let day):
            return nextMonthly(after: date, day: day, calendar: calendar)
        case .yearly(let month, let day):
            return nextYearly(after: date, month: month, day: day, calendar: calendar)
        }
    }

    /// The earliest occurrence on or after `start` — used to seed a rule's first
    /// fire date and to fast-forward a schedule into a projection window.
    static func firstOccurrence(
        onOrAfter start: Date, schedule: RecurringRule.Schedule, calendar: Calendar
    ) -> Date {
        let day = calendar.startOfDay(for: start)
        switch schedule {
        case .monthly(let dom):
            let comps = calendar.dateComponents([.year, .month], from: day)
            guard let year = comps.year, let month = comps.month else { return day }
            let thisMonth = clampedDate(year: year, month: month, day: dom, calendar: calendar)
            return thisMonth >= day ? thisMonth : nextMonthly(after: thisMonth, day: dom, calendar: calendar)
        case .yearly(let month, let dom):
            let year = calendar.component(.year, from: day)
            let thisYear = clampedDate(year: year, month: month, day: dom, calendar: calendar)
            return thisYear >= day ? thisYear : clampedDate(year: year + 1, month: month, day: dom, calendar: calendar)
        }
    }

    static func generate(
        rule: RecurringRule,
        asOf: Date,
        calendar: Calendar = .current,
        idFactory: () -> UUID = UUID.init
    ) -> (generated: [Generated], updatedRule: RecurringRule) {
        var results: [Generated] = []
        var fireDate = calendar.startOfDay(for: rule.nextFireDate)
        var updated = rule
        let limit = calendar.startOfDay(for: asOf)
        var guardCounter = 0

        while fireDate <= limit {
            guardCounter += 1
            if guardCounter > 600 { break }

            let nextDate = next(after: fireDate, schedule: rule.schedule, calendar: calendar)
            updated.nextFireDate = nextDate

            let tx = Transaction(
                id: idFactory(),
                money: rule.money,
                kind: rule.kind,
                date: fireDate,
                accountId: rule.accountId,
                categoryId: rule.categoryId,
                comment: rule.comment.isEmpty ? rule.name : rule.comment,
                needsReview: false,
                recurringRuleId: rule.id
            )
            results.append(Generated(transaction: tx, rule: updated))
            fireDate = nextDate
        }

        return (results, updated)
    }
}

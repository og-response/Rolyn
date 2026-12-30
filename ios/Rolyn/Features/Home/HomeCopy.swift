import Foundation

@MainActor
enum HomeCopy {
    static func dayTitle(_ date: Date, now: Date, calendar: Calendar) -> String {
        switch days(from: date, to: now, calendar: calendar) {
        case 0: "Today"
        case 1: "Yesterday"
        case 2...6: Formatters.weekday(date)
        default: Formatters.dayMonthFull(date)
        }
    }

    static func dueText(_ date: Date, now: Date, calendar: Calendar) -> String {
        let daysAhead = days(from: now, to: date, calendar: calendar)
        return switch daysAhead {
        case ...0: "Today"
        case 1: "Tomorrow"
        case 2...6: "\(Formatters.weekday(date)), in \(daysAhead) days"
        default: "\(Formatters.shortDate(date)), in \(daysAhead) days"
        }
    }

    static func laterPayments(_ plan: FreeToSpendPlan) -> String {
        guard plan.laterPaymentCount > 0 else { return "" }
        let end = plan.horizon == .payday ? "by payday" : "this month"
        return "\(plan.laterPaymentCount) more \(end)"
    }

    static func operationSubtitle(title: String, category: Category?, account: Account?) -> String {
        guard let category, category.name != title else { return account?.name ?? "" }
        guard let account, !account.isMain else { return category.name }
        return "\(category.name), \(account.name)"
    }

    private static func days(from start: Date, to end: Date, calendar: Calendar) -> Int {
        calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: start),
            to: calendar.startOfDay(for: end)
        ).day ?? 0
    }
}

import Foundation

enum RecentOperationDays {
    static let fetchLimit = 10
    static let enoughOperations = 5

    static func group(
        _ recent: [Transaction],
        limit: Int = fetchLimit,
        calendar: Calendar
    ) -> [[Transaction]] {
        var days: [[Transaction]] = []
        for transaction in recent {
            if let previous = days.last?.last,
               calendar.isDate(previous.date, inSameDayAs: transaction.date) {
                days[days.count - 1].append(transaction)
            } else {
                days.append([transaction])
            }
        }
        let oldestDayMayBeCut = recent.count >= limit && days.count > 1
        if oldestDayMayBeCut { days.removeLast() }

        var shown = 0
        return Array(days.prefix { day in
            defer { shown += day.count }
            return shown < enoughOperations
        })
    }

    static func netMinor(
        on day: Date,
        summaries: [DailySummary],
        currency: Currency,
        calendar: Calendar
    ) -> Int? {
        let matching = summaries.filter {
            $0.currency == currency && calendar.isDate($0.day, inSameDayAs: day)
        }
        guard matching.contains(where: { $0.incomeMinor != 0 || $0.expenseMinor != 0 }) else { return nil }
        return matching.reduce(0) {
            Money.saturatedAdd($0, Money.saturatedSubtract($1.incomeMinor, $1.expenseMinor))
        }
    }
}

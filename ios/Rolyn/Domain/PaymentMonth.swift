import Foundation

struct ScheduledCharge: Hashable, Sendable {
    let id: UUID
    let anchor: Date
    let schedule: RecurringRule.Schedule

    init(_ rule: RecurringRule) {
        id = rule.id
        anchor = rule.nextFireDate
        schedule = rule.schedule
    }

    init(_ subscription: Subscription, calendar: Calendar) {
        let parts = calendar.dateComponents([.month, .day], from: subscription.nextChargeDate)
        let day = parts.day ?? 1
        id = subscription.id
        anchor = subscription.nextChargeDate
        schedule = subscription.cadence == .monthly ? .monthly(day: day) : .yearly(month: parts.month ?? 1, day: day)
    }

    func firstDate(from day: Date, calendar: Calendar) -> Date {
        let start = calendar.startOfDay(for: anchor)
        guard start < day else { return start }
        return RecurringEngine.firstOccurrence(onOrAfter: day, schedule: schedule, calendar: calendar)
    }

    func dates(from day: Date, until end: Date, calendar: Calendar) -> [Date] {
        var result: [Date] = []
        var date = firstDate(from: day, calendar: calendar)
        while date < end {
            result.append(date)
            let next = RecurringEngine.next(after: date, schedule: schedule, calendar: calendar)
            guard next > date else { break }
            date = next
        }
        return result
    }
}

struct PaymentMonth: Hashable, Sendable {
    struct Payment: Identifiable, Hashable, Sendable {
        struct ID: Hashable, Sendable {
            let chargeId: UUID
            let date: Date
        }

        let chargeId: UUID
        let date: Date

        var id: ID { ID(chargeId: chargeId, date: date) }
    }

    let left: [Payment]
    let passedCount: Int
    let following: [Payment]

    var count: Int { left.count + passedCount }

    init(
        charges: [ScheduledCharge],
        recordedCount: Int,
        range: ClosedRange<Date>,
        now: Date,
        calendar: Calendar
    ) {
        let start = calendar.startOfDay(for: range.lowerBound)
        let today = calendar.startOfDay(for: now)
        let lastDay = calendar.startOfDay(for: range.upperBound)
        let end = calendar.date(byAdding: .day, value: 1, to: lastDay) ?? range.upperBound

        left = charges
            .flatMap { charge in
                charge.dates(from: today, until: end, calendar: calendar)
                    .map { Payment(chargeId: charge.id, date: $0) }
            }
            .sorted(by: Self.soonestFirst)
        passedCount = charges.reduce(recordedCount) {
            $0 + $1.dates(from: start, until: today, calendar: calendar).count
        }
        following = charges
            .map { Payment(chargeId: $0.id, date: $0.firstDate(from: end, calendar: calendar)) }
            .sorted(by: Self.soonestFirst)
    }

    private static func soonestFirst(_ lhs: Payment, _ rhs: Payment) -> Bool {
        lhs.date == rhs.date ? lhs.chargeId.uuidString < rhs.chargeId.uuidString : lhs.date < rhs.date
    }
}

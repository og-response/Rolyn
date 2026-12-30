import Foundation

struct FreeToSpendPlan: Hashable, Sendable {
    enum Horizon: Hashable, Sendable {
        case payday
        case periodEnd
    }

    struct Payment: Identifiable, Hashable, Sendable {
        struct ID: Hashable, Sendable {
            let chargeId: UUID
            let date: Date
        }

        let chargeId: UUID
        let date: Date
        let amountMinor: Int

        var id: ID { ID(chargeId: chargeId, date: date) }
    }

    var balanceMinor: Int
    var end: Date
    var horizon: Horizon
    var daysLeft: Int
    var payments: [Payment]
    var nextPayment: Payment?
    var path: [BalancePoint]

    var reservedMinor: Int { payments.reduce(0) { Money.saturatedAdd($0, $1.amountMinor) } }
    var amountMinor: Int { Money.saturatedSubtract(balanceMinor, reservedMinor) }
    var perDayMinor: Int { max(0, amountMinor) / max(1, daysLeft) }

    var laterPaymentCount: Int {
        payments.filter { $0.id != nextPayment?.id }.count
    }
}

enum FreeToSpendEngine {
    static let furthestPaydayDays = 45
    static let salaryShare = 0.5

    struct Input: Sendable {
        var balanceMinor: Int
        var currency: Currency
        var accountIds: Set<UUID>
        var rules: [RecurringRule]
        var subscriptions: [Subscription]
        var summaries: [DailySummary]
        var periodEnd: Date
        var rates: ExchangeRateTable = .empty
        var now: Date
        var calendar: Calendar

        func amountMinor(_ money: Money) -> Int? {
            rates.convert(money, to: currency, on: nil, calendar: calendar)?.magnitudeMinor
        }
    }

    static func plan(_ input: Input) -> FreeToSpendPlan {
        let calendar = input.calendar
        let today = calendar.startOfDay(for: input.now)
        let payday = nextPayday(input, today: today)
        let end = max(dayAfter(today, calendar: calendar), payday ?? calendar.startOfDay(for: input.periodEnd))
        let charges = charges(input)

        let payments = charges
            .flatMap { $0.dates(from: today, until: end, calendar: calendar) }
            .sorted(by: soonestFirst)
        let nextPayment = charges
            .map { $0.payment(on: $0.firstDate(from: today, calendar: calendar)) }
            .min(by: soonestFirst)

        return FreeToSpendPlan(
            balanceMinor: input.balanceMinor,
            end: end,
            horizon: payday == nil ? .periodEnd : .payday,
            daysLeft: max(1, calendar.dateComponents([.day], from: today, to: end).day ?? 1),
            payments: payments,
            nextPayment: nextPayment,
            path: path(from: input.balanceMinor, payments: payments, today: today, end: end, calendar: calendar)
        )
    }

    private static func soonestFirst(_ lhs: FreeToSpendPlan.Payment, _ rhs: FreeToSpendPlan.Payment) -> Bool {
        if lhs.date != rhs.date { return lhs.date < rhs.date }
        if lhs.amountMinor != rhs.amountMinor { return lhs.amountMinor > rhs.amountMinor }
        return lhs.chargeId.uuidString < rhs.chargeId.uuidString
    }

    private static func path(
        from balanceMinor: Int,
        payments: [FreeToSpendPlan.Payment],
        today: Date,
        end: Date,
        calendar: Calendar
    ) -> [BalancePoint] {
        let dueByDay = Dictionary(grouping: payments) { $0.date }
        var points: [BalancePoint] = []
        var balance = balanceMinor
        var day = today
        while day <= end {
            for payment in dueByDay[day] ?? [] {
                balance = Money.saturatedSubtract(balance, payment.amountMinor)
            }
            points.append(BalancePoint(day: day, valueMinor: day == today ? balanceMinor : balance))
            guard let next = calendar.date(byAdding: .day, value: 1, to: day), next > day else { break }
            day = next
        }
        return points
    }

    // MARK: - Payday

    private static func nextPayday(_ input: Input, today: Date) -> Date? {
        let scheduled = scheduledIncomes(input, today: today)
        let candidates = scheduled.isEmpty ? observedIncomes(input, today: today) : scheduled
        guard let largest = candidates.map(\.amountMinor).max(),
              let limit = input.calendar.date(byAdding: .day, value: furthestPaydayDays, to: today)
        else { return nil }
        return candidates
            .filter { Double($0.amountMinor) >= Double(largest) * salaryShare && $0.date <= limit }
            .map(\.date)
            .min()
    }

    private static func scheduledIncomes(_ input: Input, today: Date) -> [(date: Date, amountMinor: Int)] {
        input.rules.compactMap { rule in
            guard case .income = rule.kind,
                  input.accountIds.contains(rule.accountId),
                  let amountMinor = input.amountMinor(rule.money),
                  amountMinor > 0
            else { return nil }
            let fire = input.calendar.startOfDay(for: rule.nextFireDate)
            let date = fire > today
                ? fire
                : firstDate(after: today, schedule: rule.schedule, calendar: input.calendar)
            return (date, amountMinor)
        }
    }

    private static func observedIncomes(_ input: Input, today: Date) -> [(date: Date, amountMinor: Int)] {
        let calendar = input.calendar
        let received = input.rates.converted(input.summaries, to: input.currency, calendar: calendar).filter {
            input.accountIds.contains($0.accountId) && $0.currency == input.currency && $0.incomeMinor > 0
        }
        let expectations = IncomePatternDetector.detect(
            incomeDays: received.map { ($0.day, $0.incomeMinor) },
            now: input.now,
            calendar: calendar
        )
        return expectations.map { expected in
            let isLate = isLate(expected, received: received, today: today, calendar: calendar)
            let date = isLate
                ? dayAfter(today, calendar: calendar)
                : firstDate(after: today, schedule: .monthly(day: expected.dayOfMonth), calendar: calendar)
            return (date, expected.amountMinor)
        }
    }

    private static func dayAfter(_ day: Date, calendar: Calendar) -> Date {
        calendar.date(byAdding: .day, value: 1, to: day) ?? day
    }

    private static func firstDate(
        after day: Date,
        schedule: RecurringRule.Schedule,
        calendar: Calendar
    ) -> Date {
        RecurringEngine.firstOccurrence(
            onOrAfter: dayAfter(day, calendar: calendar),
            schedule: schedule,
            calendar: calendar
        )
    }

    private static func isLate(
        _ expected: IncomeExpectation,
        received: [DailySummary],
        today: Date,
        calendar: Calendar
    ) -> Bool {
        let tolerance = IncomePatternDetector.dayTolerance
        guard let earliestDue = calendar.date(byAdding: .day, value: -tolerance, to: today) else { return false }
        let due = RecurringEngine.firstOccurrence(
            onOrAfter: earliestDue,
            schedule: .monthly(day: expected.dayOfMonth),
            calendar: calendar
        )
        guard due <= today,
              let windowStart = calendar.date(byAdding: .day, value: -tolerance, to: due)
        else { return false }
        let arrived = received.contains {
            $0.day >= windowStart && Double($0.incomeMinor) >= Double(expected.amountMinor) * salaryShare
        }
        return !arrived
    }

    // MARK: - Payments

    private struct Charge {
        let id: UUID
        let amountMinor: Int
        let anchor: Date
        let schedule: RecurringRule.Schedule

        func firstDate(from today: Date, calendar: Calendar) -> Date {
            let start = calendar.startOfDay(for: anchor)
            guard start < today else { return start }
            return RecurringEngine.firstOccurrence(onOrAfter: today, schedule: schedule, calendar: calendar)
        }

        func dates(from today: Date, until end: Date, calendar: Calendar) -> [FreeToSpendPlan.Payment] {
            var result: [FreeToSpendPlan.Payment] = []
            var date = firstDate(from: today, calendar: calendar)
            while date < end {
                result.append(payment(on: date))
                let next = RecurringEngine.next(after: date, schedule: schedule, calendar: calendar)
                guard next > date else { break }
                date = next
            }
            return result
        }

        func payment(on date: Date) -> FreeToSpendPlan.Payment {
            FreeToSpendPlan.Payment(chargeId: id, date: date, amountMinor: amountMinor)
        }
    }

    private static func charges(_ input: Input) -> [Charge] {
        let fromRules = input.rules.compactMap { rule -> Charge? in
            guard input.accountIds.contains(rule.accountId),
                  let amountMinor = input.amountMinor(rule.money),
                  leavesCountedAccounts(rule.kind, accountIds: input.accountIds)
            else { return nil }
            return Charge(
                id: rule.id,
                amountMinor: amountMinor,
                anchor: rule.nextFireDate,
                schedule: rule.schedule
            )
        }
        let fromSubscriptions = input.subscriptions.compactMap { item -> Charge? in
            guard let amountMinor = input.amountMinor(item.amount) else { return nil }
            let parts = input.calendar.dateComponents([.month, .day], from: item.nextChargeDate)
            let day = parts.day ?? 1
            return Charge(
                id: item.id,
                amountMinor: amountMinor,
                anchor: item.nextChargeDate,
                schedule: item.cadence == .monthly ? .monthly(day: day) : .yearly(month: parts.month ?? 1, day: day)
            )
        }
        return (fromRules + fromSubscriptions).filter { $0.amountMinor > 0 }
    }

    private static func leavesCountedAccounts(_ kind: TransactionKind, accountIds: Set<UUID>) -> Bool {
        switch kind {
        case .expense: true
        case .income, .adjustment: false
        case .transfer(let destination): !accountIds.contains(destination)
        }
    }
}

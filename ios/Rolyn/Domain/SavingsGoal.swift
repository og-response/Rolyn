import Foundation

struct SavingsGoal: Identifiable, Hashable, Sendable {
    enum Plan: Hashable, Sendable {
        case open
        case deadline(Date)
        case monthly(Int)
    }

    struct Entry: Identifiable, Hashable, Sendable {
        let id: UUID
        var amountMinor: Int
        var date: Date
    }

    enum Outlook: Hashable, Sendable {
        case reached
        case open
        case perMonth(minor: Int, until: Date)
        case overdue(Date)
        case ready(Date, monthlyMinor: Int)
    }

    let id: UUID
    var workspaceId: UUID
    var name: String
    var icon: String
    var colorHex: UInt32
    var target: Money
    var plan: Plan
    var reminderDay: Int?
    var createdAt: Date
    var entries: [Entry] = []

    var savedMinor: Int { entries.reduce(0) { Money.saturatedAdd($0, $1.amountMinor) } }
    var remainingMinor: Int { max(0, Money.saturatedSubtract(target.amountMinor, savedMinor)) }
    var isReached: Bool { savedMinor >= target.amountMinor }
    var ratio: Double {
        guard target.amountMinor > 0 else { return 0 }
        return min(1, max(0, Double(savedMinor) / Double(target.amountMinor)))
    }

    func outlook(now: Date, calendar: Calendar) -> Outlook {
        if isReached { return .reached }
        switch plan {
        case .open:
            return .open
        case .deadline(let day):
            let today = calendar.startOfDay(for: now), end = calendar.startOfDay(for: day)
            guard end >= today else { return .overdue(day) }
            return .perMonth(minor: Self.dividedUp(remainingMinor, by: Self.monthsStarted(from: today, to: end, calendar)), until: day)
        case .monthly(let amount):
            guard amount > 0 else { return .open }
            let months = min(Self.dividedUp(remainingMinor, by: amount), 1_200)
            return .ready(calendar.date(byAdding: .month, value: months, to: now) ?? now, monthlyMinor: amount)
        }
    }

    func monthlyMinor(now: Date, calendar: Calendar) -> Int? {
        switch outlook(now: now, calendar: calendar) {
        case .perMonth(let minor, _), .ready(_, let minor): minor
        case .reached, .open, .overdue: nil
        }
    }

    private static func monthsStarted(from start: Date, to end: Date, _ calendar: Calendar) -> Int {
        let parts = calendar.dateComponents([.month, .day], from: start, to: end)
        return max(1, (parts.month ?? 0) + ((parts.day ?? 0) > 0 ? 1 : 0))
    }

    private static func dividedUp(_ value: Int, by divisor: Int) -> Int {
        value / divisor + (value % divisor > 0 ? 1 : 0)
    }
}

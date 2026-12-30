import Foundation

struct FinancialScore: Equatable, Sendable {
    struct Factor: Identifiable, Equatable, Sendable {
        let id: String
        let title: String
        let maximum: Int
        let points: Int?
        let explanation: String
        var ratio: Double { Double(points ?? 0) / Double(maximum) }
        var status: String {
            guard points != nil else { return "Not enough data yet" }
            return ratio >= 0.85 ? "Excellent" : ratio >= 0.6 ? "Good" : "Needs attention"
        }
    }

    let factors: [Factor]
    var availableMaximum: Int { factors.filter { $0.points != nil }.reduce(0) { $0 + $1.maximum } }
    var total: Int? {
        guard availableMaximum > 0 else { return nil }
        return Int((Double(factors.compactMap(\.points).reduce(0, +)) / Double(availableMaximum) * 100).rounded())
    }
    var title: String {
        guard let total else { return "Not enough data" }
        return total >= 85 ? "Excellent" : total >= 60 ? "Good" : "Needs attention"
    }

    static func calculate(budgetPace: Double?, activeDays: Int, elapsedDays: Int,
                          incomeMinor: Int, subscriptionsMinor: Int) -> Self {
        let pacePoints = budgetPace.map { pace in
            Int((35 * max(0, min(1, 2 - pace))).rounded())
        }
        let consistency = activeDays > 0 && elapsedDays >= 7
            ? Int((20 * min(1, Double(activeDays) / Double(elapsedDays))).rounded()) : nil
        let subscriptionPoints: Int? = incomeMinor > 0
            ? Int((10 * max(0, min(1, 1 - Double(max(0, subscriptionsMinor)) / Double(incomeMinor)))).rounded()) : nil
        return Self(factors: [
            Factor(id: "bills", title: "Bills on time", maximum: 35, points: nil,
                   explanation: "Payment confirmations are not tracked yet. Scheduled entries do not prove a bill was paid on time."),
            Factor(id: "pace", title: "Spending pace", maximum: 35, points: pacePoints,
                   explanation: "How your fastest budget is spending compared with how much of the month has passed. Twice as fast scores zero. Needs a budget."),
            Factor(id: "consistency", title: "Tracking", maximum: 20, points: consistency,
                   explanation: "How many days of the month have an operation logged. Counts from the first week on."),
            Factor(id: "subscriptions", title: "Subscriptions", maximum: 10, points: subscriptionPoints,
                   explanation: "What your subscriptions cost compared with the month's income. Needs income in the month.")
        ])
    }
}

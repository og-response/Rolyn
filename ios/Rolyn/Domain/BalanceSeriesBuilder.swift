import Foundation

struct BalancePoint: Codable, Hashable, Sendable {
    var day: Date
    var valueMinor: Int
}

enum BalanceSeriesBuilder {
    static func series(
        currentBalanceMinor: Int,
        summaries: [DailySummary],
        days: Int,
        endingAt end: Date,
        calendar: Calendar = .current
    ) -> [BalancePoint] {
        guard days > 0 else { return [] }
        let endDay = calendar.startOfDay(for: end)
        var netByDay: [Date: Int] = [:]
        for s in summaries {
            let day = calendar.startOfDay(for: s.day)
            var net = Money.saturatedSubtract(s.incomeMinor, s.expenseMinor)
            net = Money.saturatedAdd(net, s.transferMinor)
            netByDay[day] = Money.saturatedAdd(netByDay[day] ?? 0, net)
        }
        // value(endDay) = currentBalance; value(d-1) = value(d) - net(d)
        var points: [BalancePoint] = []
        var running = currentBalanceMinor
        for offset in 0..<days {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: endDay) else { continue }
            points.append(BalancePoint(day: day, valueMinor: running))
            running = Money.saturatedSubtract(running, netByDay[day] ?? 0)
        }
        return points.reversed()
    }
}

import Foundation

/// How today's spend sits against the recent daily average — the number behind
/// the Today widget's one-line caption. Pure and string-free: the wording is the
/// view model's job, the classification is testable here.
struct DailyPace: Equatable, Sendable {
    /// False when nothing has been spent today.
    var hasSpend: Bool
    /// True when today is at or above the daily average.
    var overPace: Bool
    /// Distance from the average, rounded to a whole percent. `nil` when there
    /// is no baseline yet (average is zero), so the caller drops the number.
    var percent: Int?

    static let idle = DailyPace(hasSpend: false, overPace: false, percent: nil)

    static func classify(todayMinor: Int, averageMinor: Int) -> DailyPace {
        guard todayMinor > 0 else { return .idle }
        guard averageMinor > 0 else {
            return DailyPace(hasSpend: true, overPace: true, percent: nil)
        }
        let delta = Double(todayMinor - averageMinor) / Double(averageMinor)
        let percent = Money.saturatedInt((abs(delta) * 100).rounded())
        return DailyPace(hasSpend: true, overPace: delta > 0, percent: percent)
    }
}

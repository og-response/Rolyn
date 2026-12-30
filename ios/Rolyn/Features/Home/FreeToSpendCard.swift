import Foundation

struct FreeToSpendCard: Codable, Hashable, Sendable {
    var amountMinor: Int
    var amountText: String
    var perDayText: String?
    var shortfallText: String?
    var daysText: String
    var endLabel: String
    var history: [BalancePoint]
    var path: [BalancePoint]
    var spokenSummary: String
}

extension FreeToSpendCard {
    static let shortestHistoryDays = 7

    @MainActor
    init(
        plan: FreeToSpendPlan,
        balancePoints: [BalancePoint],
        periodStart: Date,
        currency: Currency,
        calendar: Calendar
    ) {
        let today = plan.path.first?.day ?? plan.end
        let weekAgo = calendar.date(byAdding: .day, value: -Self.shortestHistoryDays, to: today) ?? today
        let historyStart = min(calendar.startOfDay(for: periodStart), weekAgo)

        amountMinor = plan.amountMinor
        amountText = Formatters.money(minor: plan.amountMinor, currency: currency)
        perDayText = plan.perDayMinor > 0 ? "\(Self.wholeText(plan.perDayMinor, currency: currency)) a day" : nil
        shortfallText = plan.amountMinor < 0
            ? "\(Formatters.money(minor: Money.saturatedMagnitude(plan.amountMinor), currency: currency)) short"
            : nil
        history = balancePoints.filter { $0.day >= historyStart && $0.day <= today }

        let paymentsText = plan.payments.count == 1 ? "1 payment" : "\(plan.payments.count) payments"
        let balanceText = Formatters.money(minor: plan.balanceMinor, currency: currency)
        switch plan.horizon {
        case .payday:
            path = plan.path
            endLabel = "Payday"
            daysText = plan.daysLeft == 1 ? "Payday tomorrow" : "\(plan.daysLeft) days to payday"
            spokenSummary = "\(balanceText) today, \(amountText) after \(paymentsText) before payday"
        case .periodEnd:
            path = plan.path.count > 2 ? Array(plan.path.dropLast()) : plan.path
            endLabel = Formatters.dayMonth(path.last?.day ?? plan.end)
            daysText = plan.daysLeft == 1 ? "Last day" : "\(plan.daysLeft) days left"
            spokenSummary = "\(balanceText) today, \(amountText) after \(paymentsText) this month"
        }
    }

    @MainActor
    private static func wholeText(_ minor: Int, currency: Currency) -> String {
        let unit = (0..<max(0, currency.minorUnitExponent)).reduce(1) { value, _ in value * 10 }
        guard minor >= unit else { return Formatters.money(minor: minor, currency: currency) }
        return Formatters.wholeMoney(minor: minor - minor % unit, currency: currency)
    }
}

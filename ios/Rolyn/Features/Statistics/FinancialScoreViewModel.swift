import Foundation
import Observation

@MainActor @Observable
final class FinancialScoreViewModel {
    var score: FinancialScore?
    var error: String?
    var period = ""
    var spent = ""
    var remaining = ""
    var scopeText = ""
    var scoreText: String { score?.total.map { "\($0)/100" } ?? "—" }
    var tileCaption: String {
        if error != nil { return "Couldn't load · Tap to retry" }
        guard let score else { return "Loading score…" }
        if score.total == nil { return "Not enough data · Tap for details" }
        return period
    }
    private let deps: AppDependencies

    init(deps: AppDependencies) { self.deps = deps }

    func load() async {
        score = nil
        error = nil
        do {
            let settings = AppSettings.shared
            let scope = try await deps.activeScope(settings: settings)
            let currency = scope.accounts.first(where: \.isMain)?.currency ?? scope.accounts.first?.currency ?? .pln
            let today = deps.clock.now
            let calendar = settings.periodSettings.calendar()
            // The first week of a month is too little to score, so the month just finished stands in.
            let current = StatsPeriod.thisMonth.range(now: today, settings: settings.periodSettings)
            let daysIn = (calendar.dateComponents([.day], from: current.lowerBound, to: today).day ?? 0) + 1
            let offset = daysIn < 7 ? -1 : 0
            let range = StatsPeriod.thisMonth.range(offset: offset, now: today, settings: settings.periodSettings)
            let now = offset == 0 ? today : range.upperBound
            let rates = deps.totalRates(settings: settings)
            let recorded = try await deps.transactions.inRange(range.lowerBound...min(now, range.upperBound), accountIds: scope.accounts.map(\.id))
            let transactions = rates.converted(recorded, to: currency, calendar: calendar)
                .filter { $0.money.currency == currency }
            let budgets = try await deps.monthlyBudgets(workspaceId: scope.workspace.id, offset: offset, now: today, settings: settings).filter { $0.limit.currency == currency && $0.limit.amountMinor > 0 }
            let categories = try await deps.categories.all(workspaceId: scope.workspace.id)
            let subscriptions = try await deps.subscriptions.subscriptionItems(workspaceId: scope.workspace.id).filter { $0.currency == currency }
            let progress = BudgetEngine.progress(budgets: budgets, transactions: transactions, categories: categories, range: range, now: now, calendar: calendar)
            let activity = transactions.filter { $0.kind == .expense || $0.kind == .income }
            let activeDays = Set(activity.map { calendar.startOfDay(for: $0.date) }).count
            let elapsedDays = max(1, (calendar.dateComponents([.day], from: calendar.startOfDay(for: range.lowerBound), to: calendar.startOfDay(for: now)).day ?? 0) + 1)
            let income = activity.filter { $0.kind == .income }.reduce(0) { Money.saturatedAdd($0, $1.money.magnitudeMinor) }
            let expense = activity.filter { $0.kind == .expense }.reduce(0) { Money.saturatedAdd($0, $1.money.magnitudeMinor) }
            let monthly = subscriptions.reduce(0) { Money.saturatedAdd($0, max(0, $1.monthlyMinor)) }
            let pace = progress.map { $0.ratio / max($0.paceRatio, 0.0001) }.max()
            let result = FinancialScore.calculate(budgetPace: activity.isEmpty ? nil : pace, activeDays: activeDays, elapsedDays: elapsedDays, incomeMinor: income, subscriptionsMinor: monthly)
            guard !Task.isCancelled else { return }
            period = StatsPeriod.thisMonth.title(offset: offset, now: today, settings: settings.periodSettings)
            let isConverted = recorded.contains { $0.money.currency != currency } && transactions.count == recorded.count
            scopeText = "\(scope.workspace.name) · All accounts · \(isConverted ? "in \(currency.code)" : "\(currency.code) only")"
            spent = Formatters.money(minor: expense, currency: currency)
            remaining = progress.isEmpty ? "No budget" : Formatters.money(minor: BudgetEngine.summary(progress).remainingMinor, currency: currency)
            score = result
        } catch {
            guard !Task.isCancelled else { return }
            self.error = "Couldn't load financial score. Please try again."
        }
    }
}

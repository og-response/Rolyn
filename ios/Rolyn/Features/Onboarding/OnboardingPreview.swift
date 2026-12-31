import Foundation

@MainActor
struct OnboardingPreview {
    let card: FreeToSpendCard
    let monthEnd: Date

    static let historyDays = 30

    init?(
        draft: OnboardingDraft,
        currency: Currency,
        periodSettings: PeriodSettings,
        now: Date,
        calendar: Calendar = .current
    ) {
        let placeholder = Account(
            id: Account.defaultCashId, name: draft.wallet.title, iconAsset: draft.wallet.icon,
            currency: currency, initialBalance: .zero(currency), sortOrder: 0, isMain: true
        )
        guard let account = draft.account(replacing: placeholder, currency: currency),
              account.initialBalance.amountMinor > 0 else { return nil }
        var period = periodSettings
        if let payday = draft.paydayDay { period.startDayOfMonth = payday }
        guard let plan = HomeViewModel.freeToSpendPlan(
            accounts: [account],
            currency: currency,
            balances: [:],
            rules: [],
            subscriptions: draft.subscriptions(currency: currency, now: now, calendar: calendar),
            summaries: [],
            periodSettings: period,
            rates: .empty,
            now: now,
            calendar: calendar
        ) else { return nil }
        let today = calendar.startOfDay(for: now)
        monthEnd = plan.end
        card = FreeToSpendCard(
            plan: plan,
            balancePoints: (0..<Self.historyDays).reversed().compactMap { offset in
                calendar.date(byAdding: .day, value: -offset, to: today)
                    .map { BalancePoint(day: $0, valueMinor: account.initialBalance.amountMinor) }
            },
            periodStart: StatsPeriod.thisMonth.range(now: now, settings: period).lowerBound,
            currency: currency,
            calendar: calendar
        )
    }
}

extension OnboardingDraft {
    static func example(now: Date, calendar: Calendar = .current) -> OnboardingDraft {
        func day(_ offset: Int) -> Int {
            calendar.component(.day, from: calendar.date(byAdding: .day, value: offset, to: now) ?? now)
        }
        return OnboardingDraft(
            balance: 2_180,
            paydayDay: day(14),
            bills: [
                Bill(kind: .rent, name: BillKind.rent.title, amount: 900, day: day(3)),
                Bill(kind: .internet, name: BillKind.internet.title, amount: 40, day: day(8)),
            ]
        )
    }
}

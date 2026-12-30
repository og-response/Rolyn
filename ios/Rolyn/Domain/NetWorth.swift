import Foundation

struct NetWorth: Equatable, Sendable {
    struct Point: Equatable, Sendable {
        var date: Date
        var assetsMinor: Int
        var debtMinor: Int
        var netMinor: Int { assetsMinor - debtMinor }
    }

    struct Holding: Equatable, Sendable {
        var name: String
        var minor: Int
        var isDebt: Bool
        var original: Money?
    }

    var currency: Currency
    var holdings: [Holding]
    var history: [Point]
    var conversion: ExchangeRateTable.Conversion?

    var assetsMinor: Int { holdings.filter { !$0.isDebt }.reduce(0) { $0 + $1.minor } }
    var debtMinor: Int { holdings.filter(\.isDebt).reduce(0) { $0 + $1.minor } }
    var netMinor: Int { assetsMinor - debtMinor }

    static func make(
        accounts: [Account], balances: [UUID: Int], transactions: [Transaction], loan: Loan?,
        currency: Currency, months: Int = 12, now: Date = .now, calendar: Calendar = .current,
        rates: ExchangeRateTable = .empty
    ) -> NetWorth {
        let owned = accounts.filter { rates.rate(from: $0.currency, to: currency) != nil }
        var holdings = owned.map { account in
            let balance = Money(
                amountMinor: balances[account.id] ?? account.initialBalance.amountMinor, currency: account.currency
            )
            return Holding(
                name: account.name, minor: rates.convert(balance, to: currency)?.amountMinor ?? 0,
                isDebt: false, original: account.currency == currency ? nil : balance
            )
        }
        let owed = loan.flatMap { rates.convert($0.balance, to: currency) }
        let debt = owed?.magnitudeMinor ?? 0
        if debt > 0 {
            let original = loan.flatMap { $0.balance.currency == currency ? nil : $0.balance }
            holdings.append(Holding(name: "Loan", minor: debt, isDebt: true, original: original))
        }
        let current = holdings.filter { !$0.isDebt }.reduce(0) { $0 + $1.minor }

        let ends: [Date] = (0..<max(1, months)).reversed().compactMap { back in
            guard back > 0 else { return now }
            guard let month = calendar.date(byAdding: .month, value: -back + 1, to: now),
                  let start = calendar.dateInterval(of: .month, for: month)?.start else { return nil }
            return start.addingTimeInterval(-1)
        }
        let history = ends.map { end in
            let recent = transactions.filter { $0.date > end }
            let later = owned.reduce(0) { sum, account in
                let effect = recent.reduce(0) {
                    Money.saturatedAdd($0, SummaryAggregator.balanceEffect(of: $1, on: account.id))
                }
                let converted = rates.convert(Money(amountMinor: effect, currency: account.currency), to: currency)
                return Money.saturatedAdd(sum, converted?.amountMinor ?? 0)
            }
            return Point(date: end, assetsMinor: current - later, debtMinor: debt)
        }
        let codes = Set(accounts.map(\.currency.code)).union(loan.map { [$0.balance.currency.code] } ?? [])
        return NetWorth(
            currency: currency, holdings: holdings, history: history,
            conversion: rates.conversion(of: codes, to: currency, calendar: calendar)
        )
    }
}

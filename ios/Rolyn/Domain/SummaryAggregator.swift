import Foundation

enum SummaryAggregator {

    struct Delta: Hashable, Sendable {
        var day: Date
        var accountId: UUID
        var currency: Currency
        var incomeMinor: Int
        var expenseMinor: Int
        var transferMinor: Int
    }

    static func deltas(for tx: Transaction, sign: Int = 1, calendar: Calendar = .current) -> [Delta] {
        let day = calendar.startOfDay(for: tx.date)
        let magnitude = tx.money.magnitudeMinor
        let amount = sign >= 0 ? magnitude : -magnitude
        switch tx.kind {
        case .expense:
            return [Delta(day: day, accountId: tx.accountId, currency: tx.money.currency,
                          incomeMinor: 0, expenseMinor: amount, transferMinor: 0)]
        case .income:
            return [Delta(day: day, accountId: tx.accountId, currency: tx.money.currency,
                          incomeMinor: amount, expenseMinor: 0, transferMinor: 0)]
        case .transfer(let destinationId):
            let arriving = tx.arrivingMoney.magnitudeMinor
            return [
                Delta(day: day, accountId: tx.accountId, currency: tx.money.currency,
                      incomeMinor: 0, expenseMinor: 0, transferMinor: -amount),
                Delta(day: day, accountId: destinationId, currency: tx.arrivingMoney.currency,
                      incomeMinor: 0, expenseMinor: 0, transferMinor: sign >= 0 ? arriving : -arriving),
            ]
        case .adjustment:
            return [Delta(day: day, accountId: tx.accountId, currency: tx.money.currency,
                          incomeMinor: 0, expenseMinor: 0,
                          transferMinor: tx.money.isNegative ? -amount : amount)]
        }
    }

    static func balanceEffect(of tx: Transaction, on accountId: UUID) -> Int {
        let amount = tx.money.magnitudeMinor
        switch tx.kind {
        case .expense:
            return tx.accountId == accountId ? -amount : 0
        case .income:
            return tx.accountId == accountId ? amount : 0
        case .transfer(let to):
            if tx.accountId == accountId { return -amount }
            if to == accountId { return tx.arrivingMoney.magnitudeMinor }
            return 0
        case .adjustment:
            guard tx.accountId == accountId else { return 0 }
            return tx.money.isNegative ? -amount : amount
        }
    }
}

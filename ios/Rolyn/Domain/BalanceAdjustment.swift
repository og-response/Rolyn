import Foundation

enum BalanceAdjustment {
    static func recordedBalance(
        currentMinor: Int,
        transactions: [Transaction],
        accountId: UUID,
        through day: Date,
        excluding excludedId: UUID? = nil,
        calendar: Calendar = .current
    ) -> Int {
        let dayEnd = calendar.dateInterval(of: .day, for: day)?.end ?? day
        return transactions.reduce(currentMinor) { balance, transaction in
            guard transaction.date >= dayEnd || transaction.id == excludedId else { return balance }
            return Money.saturatedSubtract(
                balance, SummaryAggregator.balanceEffect(of: transaction, on: accountId)
            )
        }
    }

    static func entryDate(for day: Date, now: Date, original: Date? = nil, calendar: Calendar = .current) -> Date {
        if let original, calendar.isDate(original, inSameDayAs: day) { return original }
        if calendar.isDate(now, inSameDayAs: day) || day > now { return now }
        return calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day) ?? day
    }

    static func entry(
        id: UUID = UUID(), account: Account, differenceMinor: Int, date: Date, note: String
    ) -> Transaction {
        Transaction(
            id: id,
            money: Money(amountMinor: differenceMinor, currency: account.currency),
            kind: .adjustment,
            date: date,
            accountId: account.id,
            categoryId: nil,
            categorizationSource: .userTransactionOverride,
            categorizationConfidence: .high,
            comment: note.trimmingCharacters(in: .whitespacesAndNewlines),
            needsReview: false,
            recurringRuleId: nil
        )
    }
}

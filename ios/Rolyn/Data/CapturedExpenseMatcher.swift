import Foundation

enum CapturedExpenseMatcher {
    static let dayWindow = 3

    static func matches(
        rows: [ImportedRow],
        keyMatched: Set<Int>,
        records: [TransactionRecord],
        accountNames: [UUID: String],
        calendar: Calendar
    ) -> [Int: UUID] {
        struct Candidate {
            let distance: Int
            let row: Int
            let record: Int
        }

        var candidates: [Candidate] = []
        for (rowIndex, row) in rows.enumerated() where row.sourceId == nil && !keyMatched.contains(rowIndex) {
            guard case .expense = row.kind else { continue }
            let rowWords = MerchantWords.significant(in: row.merchantName ?? "")
                .union(MerchantWords.significant(in: row.comment))
            for (recordIndex, record) in records.enumerated() where isCaptured(record) {
                guard accountNames[record.accountId]?.caseInsensitiveCompare(row.walletName) == .orderedSame,
                      record.amountMinor == row.money.amountMinor,
                      record.currencyCode == row.money.currency.code,
                      let distance = dayDistance(record.date, row.date, calendar: calendar),
                      distance <= dayWindow,
                      !rowWords.isDisjoint(with: recordWords(record))
                else { continue }
                candidates.append(Candidate(distance: distance, row: rowIndex, record: recordIndex))
            }
        }

        var result: [Int: UUID] = [:]
        var usedRecords = Set<Int>()
        for candidate in candidates.sorted(by: {
            ($0.distance, $0.row, $0.record) < ($1.distance, $1.row, $1.record)
        }) where result[candidate.row] == nil && !usedRecords.contains(candidate.record) {
            result[candidate.row] = records[candidate.record].id
            usedRecords.insert(candidate.record)
        }
        return result
    }

    private static func isCaptured(_ record: TransactionRecord) -> Bool {
        record.importKey == nil
            && record.recurringRuleId == nil
            && record.kindRaw == 0
            && record.originalMerchantName != nil
    }

    private static func recordWords(_ record: TransactionRecord) -> Set<String> {
        MerchantWords.significant(in: record.originalMerchantName ?? "")
            .union(MerchantWords.significant(in: record.comment))
    }

    private static func dayDistance(_ lhs: Date, _ rhs: Date, calendar: Calendar) -> Int? {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: lhs), to: calendar.startOfDay(for: rhs))
            .day.map(abs)
    }
}

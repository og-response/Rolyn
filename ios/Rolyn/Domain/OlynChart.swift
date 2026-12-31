import Foundation

/// A chart Rolyn draws in the chat. The model only picks the kind; every value
/// comes from the ledger, so the picture can never disagree with the data.
struct OlynChart: Hashable, Sendable, Identifiable {
    enum Kind: String, CaseIterable, Sendable {
        /// Income and spending per budget cycle.
        case cycles
        /// Income and spending per calendar month.
        case months
        /// Spending by category, largest first.
        case categories
        /// Spending on operations matching a word, per month.
        case item
    }

    enum Style: Hashable, Sendable { case groupedBars, ranking, line }

    struct Point: Hashable, Sendable {
        var label: String
        var series: String
        var minor: Int
    }

    var id = UUID()
    var title: String
    var style: Style
    var currency: Currency
    var points: [Point]
}

extension AssistantContext {
    /// Builds a chart from the operations loaded for this context, in the currency
    /// used most often. Returns nil when nothing matches.
    func chart(_ kind: OlynChart.Kind, title: String, query: String = "", language: OlynLanguage) -> OlynChart? {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var source = operations
        if kind == .item {
            guard !needle.isEmpty else { return nil }
            source = source.filter { operation in
                [operation.category, operation.subcategory, operation.merchant, operation.memo]
                    .compactMap { $0 }
                    .contains { $0.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
            }
        }
        let counts = Dictionary(grouping: source, by: \.currency).mapValues(\.count)
        guard let currency = counts.max(by: { $0.value == $1.value ? $0.key.code > $1.key.code : $0.value < $1.value })?.key
        else { return nil }
        source = source.filter { $0.currency == currency }

        let spending = language.text("Spending", "Расходы", "Wydatki", "Витрати")
        let income = language.text("Income", "Доходы", "Przychody", "Доходи")
        let formatter = DateFormatter()
        formatter.locale = language.locale
        formatter.setLocalizedDateFormatFromTemplate("LLL")
        let dayFormatter = DateFormatter()
        dayFormatter.locale = language.locale
        dayFormatter.setLocalizedDateFormatFromTemplate("d MMM")

        func incomeAndSpending(buckets: [(String, (Operation) -> Bool)]) -> [OlynChart.Point] {
            buckets.flatMap { label, contains -> [OlynChart.Point] in
                let inBucket = source.filter(contains)
                return [
                    .init(label: label, series: spending, minor: inBucket.filter { !$0.isIncome }.map(\.minor).reduce(0, +)),
                    .init(label: label, series: income, minor: inBucket.filter(\.isIncome).map(\.minor).reduce(0, +)),
                ]
            }
        }

        func monthStarts() -> [Date] {
            guard let first = source.map(\.date).min() else { return [] }
            var month = calendar.dateInterval(of: .month, for: first)?.start ?? first
            var result: [Date] = []
            while month <= snapshotDate, result.count < 24 {
                result.append(month)
                month = calendar.date(byAdding: .month, value: 1, to: month) ?? snapshotDate.addingTimeInterval(1)
            }
            return result
        }

        let points: [OlynChart.Point]
        let style: OlynChart.Style
        switch kind {
        case .cycles:
            style = .groupedBars
            points = incomeAndSpending(buckets: cycles.map { range in
                (dayFormatter.string(from: range.lowerBound), { range.contains($0.date) })
            })
        case .months:
            style = .groupedBars
            points = incomeAndSpending(buckets: monthStarts().map { start in
                (formatter.string(from: start), { calendar.isDate($0.date, equalTo: start, toGranularity: .month) })
            })
        case .categories:
            style = .ranking
            let other = language.text("Other", "Другое", "Inne", "Інше")
            var totals: [String: Int] = [:]
            for operation in source where !operation.isIncome {
                totals[operation.category ?? other, default: 0] += operation.minor
            }
            let ranked = totals.sorted { (a: (key: String, value: Int), b: (key: String, value: Int)) -> Bool in
                a.value == b.value ? a.key < b.key : a.value > b.value
            }
            points = ranked.prefix(8).map { OlynChart.Point(label: $0.key, series: spending, minor: $0.value) }
        case .item:
            style = .line
            points = monthStarts().map { (start: Date) -> OlynChart.Point in
                let inMonth = source.filter { !$0.isIncome && calendar.isDate($0.date, equalTo: start, toGranularity: .month) }
                let total: Int = inMonth.map(\.minor).reduce(0, +)
                return OlynChart.Point(label: formatter.string(from: start), series: needle, minor: total)
            }
        }
        guard points.contains(where: { $0.minor > 0 }) else { return nil }
        return OlynChart(title: title, style: style, currency: currency, points: points)
    }
}

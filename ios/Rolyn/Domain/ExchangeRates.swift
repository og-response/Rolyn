import Foundation

struct ExchangeRateTable: ExchangeRateProvider, Codable, Equatable, Sendable {
    struct Quote: Codable, Equatable, Sendable {
        var day: Int
        var zloty: Decimal
    }

    static let empty = ExchangeRateTable()
    static let longestGapInDays = 14
    static let levsPerEuro = Decimal(string: "1.95583")!

    private(set) var quotes: [String: [Quote]] = [:]

    init(quotes: [String: [Quote]] = [:]) {
        merge(quotes)
    }

    mutating func merge(_ incoming: [String: [Quote]]) {
        for (code, list) in incoming {
            var byDay = Dictionary((quotes[code] ?? []).map { ($0.day, $0.zloty) }, uniquingKeysWith: { _, new in new })
            for quote in list where quote.zloty > 0 { byDay[quote.day] = quote.zloty }
            quotes[code] = byDay.map { Quote(day: $0.key, zloty: $0.value) }.sorted { $0.day < $1.day }
        }
    }

    func rate(from: Currency, to: Currency) -> Decimal? {
        rate(from: from, to: to, on: nil)
    }

    func rate(from: Currency, to: Currency, on date: Date?, calendar: Calendar = .current) -> Decimal? {
        if from.code == to.code { return 1 }
        let day = date.map { Self.dayNumber($0, calendar: calendar) }
        guard let source = zloty(from.code, on: day), let target = zloty(to.code, on: day), target > 0 else { return nil }
        return source / target
    }

    func convert(_ money: Money, to target: Currency, on date: Date?, calendar: Calendar = .current) -> Money? {
        if money.currency == target { return money }
        guard let rate = rate(from: money.currency, to: target, on: date, calendar: calendar) else { return nil }
        return Money(validating: money.decimalValue * rate, currency: target)
    }

    func converted(_ transactions: [Transaction], to target: Currency, calendar: Calendar = .current) -> [Transaction] {
        guard !quotes.isEmpty else { return transactions }
        return transactions.map { transaction in
            guard transaction.money.currency != target,
                  let money = convert(transaction.money, to: target, on: transaction.date, calendar: calendar)
            else { return transaction }
            var copy = transaction
            copy.money = money
            return copy
        }
    }

    func converted(_ summaries: [DailySummary], to target: Currency, calendar: Calendar = .current) -> [DailySummary] {
        converted(summaries, to: target, atRateOf: nil, calendar: calendar)
    }

    func converted(
        _ summaries: [DailySummary], to target: Currency, atRateOf date: Date?, calendar: Calendar = .current
    ) -> [DailySummary] {
        guard !quotes.isEmpty else { return summaries }
        return summaries.map { summary in
            guard summary.currency != target,
                  let rate = rate(from: summary.currency, to: target, on: date ?? summary.day, calendar: calendar)
            else { return summary }
            func minor(_ value: Int) -> Int {
                let source = Money(amountMinor: value, currency: summary.currency)
                return Money(validating: source.decimalValue * rate, currency: target)?.amountMinor ?? 0
            }
            return DailySummary(
                day: summary.day, accountId: summary.accountId, currency: target,
                incomeMinor: minor(summary.incomeMinor), expenseMinor: minor(summary.expenseMinor),
                transferMinor: minor(summary.transferMinor)
            )
        }
    }

    struct Conversion: Equatable, Sendable {
        var missing: [String]
        var day: Date?

        @MainActor var text: String? {
            guard missing.isEmpty else {
                let style = ListFormatStyle<StringStyle, [String]>.list(type: .and).locale(Locale(identifier: "en_US"))
                return "\(missing.formatted(style)) not included"
            }
            return day.map { "Converted at rates from \(Formatters.shortDate($0))" }
        }
    }

    func conversion(of codes: Set<String>, to target: Currency, calendar: Calendar = .current) -> Conversion? {
        let foreign = codes.subtracting([target.code]).sorted()
        guard !foreign.isEmpty else { return nil }
        let missing = foreign.filter {
            rate(from: CurrencyCatalog.currency(code: $0), to: target) == nil
        }
        return Conversion(missing: missing, day: latestDate(for: codes.union([target.code]), calendar: calendar))
    }

    func latestDate(for codes: Set<String>, calendar: Calendar = .current) -> Date? {
        codes.filter { $0 != "PLN" }.compactMap { list(for: $0)?.last?.day }.min().map { Self.date(day: $0, calendar: calendar) }
    }

    private func list(for code: String) -> [Quote]? {
        quotes[code == "BGN" ? "EUR" : code]
    }

    private func zloty(_ code: String, on day: Int?) -> Decimal? {
        if code == "PLN" { return 1 }
        guard let list = list(for: code), let last = list.last else { return nil }
        let quote: Quote
        if let day, day < last.day {
            var low = 0
            var high = list.count
            while low < high {
                let middle = (low + high) / 2
                if list[middle].day <= day { low = middle + 1 } else { high = middle }
            }
            guard low > 0, day - list[low - 1].day <= Self.longestGapInDays else { return nil }
            quote = list[low - 1]
        } else {
            quote = last
        }
        return code == "BGN" ? quote.zloty / Self.levsPerEuro : quote.zloty
    }

    static func dayNumber(_ date: Date, calendar: Calendar = .current) -> Int {
        let parts = gregorian(calendar).dateComponents([.year, .month, .day], from: date)
        return dayNumber(year: parts.year ?? 1970, month: parts.month ?? 1, day: parts.day ?? 1)
    }

    static func dayNumber(year: Int, month: Int, day: Int) -> Int {
        let shifted = month <= 2 ? year - 1 : year
        let era = (shifted >= 0 ? shifted : shifted - 399) / 400
        let yearOfEra = shifted - era * 400
        let dayOfYear = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra - 719_468
    }

    static func dayNumber(iso: String) -> Int? {
        let parts = iso.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...12).contains(parts[1]), (1...31).contains(parts[2]) else { return nil }
        return dayNumber(year: parts[0], month: parts[1], day: parts[2])
    }

    static func iso(day: Int) -> String {
        let shifted = day + 719_468
        let era = (shifted >= 0 ? shifted : shifted - 146_096) / 146_097
        let dayOfEra = shifted - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1_460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let monthIndex = (5 * dayOfYear + 2) / 153
        let dayOfMonth = dayOfYear - (153 * monthIndex + 2) / 5 + 1
        let month = monthIndex < 10 ? monthIndex + 3 : monthIndex - 9
        let year = yearOfEra + era * 400 + (month <= 2 ? 1 : 0)
        return String(format: "%04d-%02d-%02d", year, month, dayOfMonth)
    }

    static func date(day: Int, calendar: Calendar = .current) -> Date {
        let parts = iso(day: day).split(separator: "-").compactMap { Int($0) }
        return gregorian(calendar).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) ?? .distantPast
    }

    private static func gregorian(_ calendar: Calendar) -> Calendar {
        guard calendar.identifier != .gregorian else { return calendar }
        var copy = Calendar(identifier: .gregorian)
        copy.timeZone = calendar.timeZone
        return copy
    }
}

#if DEBUG
extension ExchangeRateTable {
    static func sample(now: Date, days: Int = 800, calendar: Calendar = .current) -> ExchangeRateTable {
        let today = dayNumber(now, calendar: calendar)
        let closing: [String: Decimal] = ["EUR": 4.25, "USD": 3.65, "GBP": 4.9, "UAH": 0.088]
        return ExchangeRateTable(quotes: closing.mapValues { rate in
            stride(from: today - days, through: today, by: 7).map { Quote(day: $0, zloty: rate) }
        })
    }
}
#endif

import Foundation

struct PlannedExpense: Hashable, Sendable {
    let money: Money
    let categoryId: UUID?
    let date: Date

    static func upcoming(
        _ rules: [RecurringRule], range: ClosedRange<Date>, now: Date, calendar: Calendar
    ) -> [PlannedExpense] {
        guard range.contains(now) else { return [] }
        let expenses = rules.filter { $0.kind == .expense }
        let ruleById = Dictionary(keepingFirst: expenses.map { ($0.id, $0) })
        return PaymentMonth(
            charges: expenses.map { ScheduledCharge($0) }, recordedCount: 0,
            range: range, now: now, calendar: calendar
        ).left.compactMap { payment in
            ruleById[payment.chargeId].map {
                PlannedExpense(money: $0.money, categoryId: $0.categoryId, date: payment.date)
            }
        }
    }
}

struct SpendingHistory: Hashable, Sendable {
    struct Month: Hashable, Sendable {
        let range: ClosedRange<Date>
        let spentByCategory: [UUID: Int]
        let isCurrent: Bool
    }

    static let monthCount = 3

    let months: [Month]
    let categories: [Category]

    init(months: [Month] = [], categories: [Category] = []) {
        self.months = months
        self.categories = categories
    }

    init(
        ranges: [ClosedRange<Date>], transactions: [Transaction], categories: [Category],
        currency: Currency, calendar: Calendar, rates: ExchangeRateTable
    ) {
        let filled = ranges.enumerated().map { index, range in
            var spent: [UUID: Int] = [:]
            for tx in transactions where tx.kind == .expense && range.contains(tx.date) {
                guard let money = rates.convert(tx.money, to: currency, on: tx.date, calendar: calendar) else { continue }
                let id = tx.effectiveCategoryId ?? Category.uncategorizedId
                spent[id] = Money.saturatedAdd(spent[id] ?? 0, money.magnitudeMinor)
            }
            return Month(range: range, spentByCategory: spent, isCurrent: index == ranges.count - 1)
        }
        self.init(
            months: Array(filled.drop { $0.spentByCategory.isEmpty && !$0.isCurrent }),
            categories: categories
        )
    }

    func spent(on targetId: UUID) -> [Int] {
        let covered = BudgetEngine.coveredCategoryIds(targetId, categories: categories)
        return months.map { month in
            covered.reduce(0) { Money.saturatedAdd($0, month.spentByCategory[$1] ?? 0) }
        }
    }

    func averageMinor(on targetId: UUID) -> Int? {
        let past = zip(months, spent(on: targetId)).filter { !$0.0.isCurrent }.map(\.1)
        guard !past.isEmpty else { return nil }
        return past.reduce(0, Money.saturatedAdd) / past.count
    }
}

enum LimitStep {
    private static let firstLimit = 100

    static func raised(_ minor: Int, unit: Int, averageMinor: Int?) -> Int {
        guard minor > 0 else {
            let average = averageMinor ?? 0
            guard average > 0 else { return firstLimit * unit }
            let step = size(average, unit: unit)
            return (average + step - 1) / step * step
        }
        let step = size(minor, unit: unit)
        return (minor / step + 1) * step
    }

    static func lowered(_ minor: Int, unit: Int) -> Int {
        guard minor > unit else { return minor }
        let step = size(minor - 1, unit: unit)
        return max(unit, (minor - 1) / step * step)
    }

    private static func size(_ minor: Int, unit: Int) -> Int {
        var step = 1
        while minor / unit >= step * 100 { step *= 10 }
        return step * unit
    }
}

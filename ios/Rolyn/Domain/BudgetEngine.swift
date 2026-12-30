import Foundation

enum BudgetEngine {

    static let warningRatio = 0.8
    static let paceTolerance = 0.2
    static let forecastStartDays = 3

    enum Status: Hashable, Sendable {
        case onTrack
        case warning
        case over
    }

    struct Progress: Identifiable, Hashable, Sendable {
        var id: UUID { budget.id }
        let budget: Budget
        let spentMinor: Int
        let ratio: Double
        let paceRatio: Double
        let status: Status
        let dailyAllowanceMinor: Int
        var dueMinor = 0
        var dueDates: [Date] = []
        var isNested = false

        var limitMinor: Int { budget.spendableMinor }
        var remainingMinor: Int { Money.saturatedSubtract(limitMinor, spentMinor) }
        var overshootRatio: Double { BudgetEngine.overshoot(spent: spentMinor, limit: limitMinor) }
        var dueRatio: Double { BudgetEngine.dueRatio(spent: spentMinor, due: dueMinor, limit: limitMinor) }
        var isOver: Bool { status == .over }
        var isAheadOfPace: Bool { ratio > paceRatio }
    }

    struct Summary: Hashable, Sendable {
        var limitMinor: Int
        var spentMinor: Int
        var overCount: Int
        var dueMinor = 0

        var remainingMinor: Int { Money.saturatedSubtract(limitMinor, spentMinor) }
        var freeMinor: Int { Money.saturatedSubtract(remainingMinor, dueMinor) }
        var dueRatio: Double { BudgetEngine.dueRatio(spent: spentMinor, due: dueMinor, limit: limitMinor) }
        var ratio: Double {
            limitMinor > 0 ? Double(spentMinor) / Double(limitMinor) : 0
        }
        var overshootRatio: Double { BudgetEngine.overshoot(spent: spentMinor, limit: limitMinor) }
    }

    static func progress(
        budgets: [Budget],
        transactions: [Transaction],
        categories: [Category],
        range: ClosedRange<Date>,
        now: Date,
        calendar: Calendar = .current,
        rates: ExchangeRateTable = .empty,
        planned: [PlannedExpense] = []
    ) -> [Progress] {
        guard !budgets.isEmpty else { return [] }

        let covered = Dictionary(keepingFirst: budgets.map { ($0.id, coveredCategoryIds($0, categories: categories)) })

        var spentByBudget: [UUID: Int] = [:]
        for tx in transactions {
            for budget in budgets where covers(covered[budget.id] ?? [], tx: tx) {
                guard let spent = amount(of: tx, for: budget, rates: rates, calendar: calendar) else { continue }
                spentByBudget[budget.id] = Money.saturatedAdd(spentByBudget[budget.id] ?? 0, spent)
            }
        }

        let pace = paceRatio(range: range, now: now, calendar: calendar)
        let daysLeft = allowanceDays(range: range, now: now, calendar: calendar)

        return budgets.map { budget in
            let spent = spentByBudget[budget.id] ?? 0
            let limit = budget.spendableMinor
            let ratio = ratio(spent: spent, limit: limit)
            let own = covered[budget.id] ?? []
            let due = duePayments(planned, budget: budget, covered: own, rates: rates, calendar: calendar)
            let dueMinor = due.reduce(0) { Money.saturatedAdd($0, $1.minor) }
            return Progress(
                budget: budget,
                spentMinor: spent,
                ratio: ratio,
                paceRatio: pace,
                status: status(ratio: ratio, pace: pace),
                dailyAllowanceMinor: max(0, Money.saturatedSubtract(limit - spent, dueMinor)) / daysLeft,
                dueMinor: dueMinor,
                dueDates: due.map(\.date),
                isNested: covered.values.contains { own.isStrictSubset(of: $0) }
            )
        }
        .sorted { lhs, rhs in
            lhs.ratio > rhs.ratio
        }
    }

    static func summary(_ progress: [Progress]) -> Summary {
        let outer = progress.filter { !$0.isNested }
        return Summary(
            limitMinor: outer.reduce(0) { Money.saturatedAdd($0, $1.limitMinor) },
            spentMinor: outer.reduce(0) { Money.saturatedAdd($0, $1.spentMinor) },
            overCount: progress.filter(\.isOver).count,
            dueMinor: outer.reduce(0) { Money.saturatedAdd($0, $1.dueMinor) }
        )
    }

    static func coveredCategoryIds(_ budget: Budget, categories: [Category]) -> Set<UUID> {
        coveredCategoryIds(budget.categoryId, categories: categories)
    }

    static func coveredCategoryIds(_ target: UUID, categories: [Category]) -> Set<UUID> {
        let direct = Set(categories.filter {
            $0.id == target || $0.parentId == target || ($0.parentId == nil && $0.group?.id == target)
        }.map(\.id))
        let children = categories.filter { $0.parentId.map(direct.contains) ?? false }.map(\.id)
        return direct.union(children).union([target])
    }

    static func rolloverMonths(
        since: Date, before offset: Int, now: Date, settings: PeriodSettings
    ) -> [ClosedRange<Date>] {
        var months: [ClosedRange<Date>] = []
        var step = offset - 1
        while months.count < 600 {
            let month = StatsPeriod.thisMonth.range(offset: step, now: now, settings: settings)
            guard month.upperBound >= since else { break }
            months.append(month)
            step -= 1
        }
        return months.reversed()
    }

    static func carriedMinor(
        into offset: Int, budget: Budget, transactions: [Transaction], categories: [Category],
        now: Date, settings: PeriodSettings, rates: ExchangeRateTable = .empty
    ) -> Int {
        guard let rollover = budget.rollover,
              StatsPeriod.thisMonth.range(offset: offset, now: now, settings: settings).upperBound >= rollover.since
        else { return 0 }
        let calendar = settings.calendar()
        let covered = coveredCategoryIds(budget, categories: categories)
        let relevant = transactions.filter { covers(covered, tx: $0) }
        return rolloverMonths(since: rollover.since, before: offset, now: now, settings: settings)
            .reduce(rollover.baseMinor) { carried, month in
                let spent = relevant.reduce(0) { total, tx in
                    guard month.contains(tx.date),
                          let spent = amount(of: tx, for: budget, rates: rates, calendar: calendar) else { return total }
                    return Money.saturatedAdd(total, spent)
                }
                let available = Money.saturatedAdd(budget.limit.amountMinor, carried)
                return max(0, Money.saturatedSubtract(available, spent))
            }
    }

    struct Series: Hashable, Sendable {
        var actual: [BalancePoint]
        var forecast: [BalancePoint]
        var limitMinor: Int
        var projectedMinor: Int
        var perDayMinor: Int

        var runsOutOn: Date? {
            guard projectedMinor > limitMinor, let spent = actual.last?.valueMinor, spent < limitMinor else { return nil }
            return forecast.first { $0.valueMinor >= limitMinor }?.day
        }
    }

    static func series(
        budget: Budget,
        transactions: [Transaction],
        categories: [Category],
        range: ClosedRange<Date>,
        now: Date,
        calendar: Calendar = .current,
        rates: ExchangeRateTable = .empty,
        planned: [PlannedExpense] = []
    ) -> Series {
        let covered = coveredCategoryIds(budget, categories: categories)
        var byDay: [Date: Int] = [:]
        var everyday = 0
        for tx in transactions where covers(covered, tx: tx) {
            guard let spent = amount(of: tx, for: budget, rates: rates, calendar: calendar) else { continue }
            let day = calendar.startOfDay(for: tx.date)
            byDay[day] = Money.saturatedAdd(byDay[day] ?? 0, spent)
            if tx.recurringRuleId == nil, day <= now { everyday = Money.saturatedAdd(everyday, spent) }
        }

        let start = calendar.startOfDay(for: range.lowerBound)
        let end = calendar.startOfDay(for: range.upperBound)
        let today = min(max(calendar.startOfDay(for: now), start), end)

        var actual: [BalancePoint] = []
        var running = 0
        var day = start
        while day <= today {
            running = Money.saturatedAdd(running, byDay[day] ?? 0)
            actual.append(BalancePoint(day: day, valueMinor: running))
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }

        let elapsed = max(1, actual.count)
        let perDay = everyday / elapsed
        let daysLeft = max(0, (calendar.dateComponents([.day], from: today, to: end).day ?? 0))
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today
        var dueByDay = byDay.filter { $0.key > today && $0.key <= end }
        for payment in duePayments(planned, budget: budget, covered: covered, rates: rates, calendar: calendar) {
            let day = max(tomorrow, calendar.startOfDay(for: payment.date))
            dueByDay[day] = Money.saturatedAdd(dueByDay[day] ?? 0, payment.minor)
        }

        var forecast: [BalancePoint] = []
        if daysLeft > 0, elapsed >= forecastStartDays, let last = actual.last {
            forecast.append(last)
            var projected = running
            var forecastDay = today
            for _ in 1...daysLeft {
                guard let next = calendar.date(byAdding: .day, value: 1, to: forecastDay) else { break }
                forecastDay = next
                projected = Money.saturatedAdd(projected, Money.saturatedAdd(perDay, dueByDay[next] ?? 0))
                forecast.append(BalancePoint(day: forecastDay, valueMinor: projected))
            }
        }

        return Series(
            actual: actual,
            forecast: forecast,
            limitMinor: budget.spendableMinor,
            projectedMinor: dueByDay.values.reduce(
                Money.saturatedAdd(running, Money.saturatedMultiply(perDay, daysLeft)), Money.saturatedAdd
            ),
            perDayMinor: perDay
        )
    }

    // MARK: - Private

    private static func duePayments(
        _ planned: [PlannedExpense], budget: Budget, covered: Set<UUID>, rates: ExchangeRateTable, calendar: Calendar
    ) -> [(minor: Int, date: Date)] {
        planned.compactMap { expense in
            guard covered.contains(expense.categoryId ?? Category.uncategorizedId),
                  let money = rates.convert(expense.money, to: budget.limit.currency, on: nil, calendar: calendar)
            else { return nil }
            return (money.magnitudeMinor, expense.date)
        }
    }

    private static func amount(
        of tx: Transaction, for budget: Budget, rates: ExchangeRateTable, calendar: Calendar
    ) -> Int? {
        rates.convert(tx.money, to: budget.limit.currency, on: tx.date, calendar: calendar)?.magnitudeMinor
    }

    private static func covers(_ covered: Set<UUID>, tx: Transaction) -> Bool {
        guard case .expense = tx.kind else { return false }
        return covered.contains(tx.effectiveCategoryId ?? Category.uncategorizedId)
    }

    private static func overshoot(spent: Int, limit: Int) -> Double {
        guard limit > 0 else { return spent > 0 ? 1 : 0 }
        return min(1, max(0, ratio(spent: spent, limit: limit) - 1))
    }

    private static func dueRatio(spent: Int, due: Int, limit: Int) -> Double {
        due > 0 ? min(1, max(0, ratio(spent: Money.saturatedAdd(spent, due), limit: limit))) : 0
    }

    private static func ratio(spent: Int, limit: Int) -> Double {
        guard limit > 0 else { return spent > 0 ? 1 : 0 }
        return Double(spent) / Double(limit)
    }

    private static func status(ratio: Double, pace: Double) -> Status {
        if ratio > 1 { return .over }
        if ratio >= warningRatio { return .warning }
        if pace < 1, ratio > pace + paceTolerance { return .warning }
        return .onTrack
    }

    static func paceRatio(range: ClosedRange<Date>, now: Date, calendar: Calendar) -> Double {
        let total = dayCount(range, calendar: calendar)
        guard total > 0 else { return 1 }
        if now >= range.upperBound { return 1 }
        if now < range.lowerBound { return 0 }
        return min(1, Double(elapsedDays(range: range, now: now, calendar: calendar)) / Double(total))
    }

    static func allowanceDays(range: ClosedRange<Date>, now: Date, calendar: Calendar) -> Int {
        let total = dayCount(range, calendar: calendar)
        let elapsed = min(total, max(0, elapsedDays(range: range, now: now, calendar: calendar)))
        return max(1, total - elapsed + 1)
    }

    private static func elapsedDays(range: ClosedRange<Date>, now: Date, calendar: Calendar) -> Int {
        let start = calendar.startOfDay(for: range.lowerBound)
        let today = calendar.startOfDay(for: now)
        let days = calendar.dateComponents([.day], from: start, to: today).day ?? 0
        return days + 1
    }

    private static func dayCount(_ range: ClosedRange<Date>, calendar: Calendar) -> Int {
        let start = calendar.startOfDay(for: range.lowerBound)
        let end = calendar.startOfDay(for: range.upperBound)
        return (calendar.dateComponents([.day], from: start, to: end).day ?? 0) + 1
    }
}

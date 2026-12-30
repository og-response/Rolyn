import Foundation

/// A several-cycle reading of the same money the Statistics screen folds one
/// period at a time: what came in, what went out, where it went, what repeats,
/// and what moved between the last two finished cycles.
///
/// Pure and `Sendable`, so the view model builds it off the main actor and the
/// tests pin it without a store. Transfers are neither income nor spending —
/// moving money between your own accounts earns and costs nothing.
struct FinancialReport: Hashable, Sendable {

    struct Cycle: Hashable, Sendable, Identifiable {
        var id: Date { range.lowerBound }
        var range: ClosedRange<Date>
        var incomeMinor: Int
        var expenseMinor: Int
        var operationCount: Int
        /// The cycle ended before `now`, so its totals are final.
        var isComplete: Bool
        var netMinor: Int { Money.saturatedSubtract(incomeMinor, expenseMinor) }
    }

    struct CategoryLine: Hashable, Sendable, Identifiable {
        var id: UUID
        var name: String
        var icon: String
        var colorHex: UInt32
        var imageData: Data?
        /// One amount per `cycles` entry, same order.
        var perCycleMinor: [Int]
        var totalMinor: Int
    }

    struct MerchantLine: Hashable, Sendable, Identifiable {
        var id: String { name }
        var name: String
        var count: Int
        var totalMinor: Int
        var averageMinor: Int { count > 0 ? totalMinor / count : 0 }
    }

    struct LargeExpense: Hashable, Sendable, Identifiable {
        var id: UUID
        var date: Date
        var title: String
        var categoryName: String
        var amountMinor: Int
        var cycleIndex: Int
    }

    struct RecurringLine: Hashable, Sendable, Identifiable {
        var id: UUID
        var name: String
        var perCycleMinor: [Int]
        var totalMinor: Int
    }

    struct Balance: Hashable, Sendable {
        var points: [BalancePoint]
        var start: BalancePoint
        var end: BalancePoint
        var minimum: BalancePoint

        init?(points: [BalancePoint]) {
            guard let first = points.first, let last = points.last,
                  let low = points.min(by: { $0.valueMinor < $1.valueMinor })
            else { return nil }
            self.points = points
            start = first
            end = last
            minimum = low
        }
    }

    struct ComparedPair: Hashable, Sendable {
        var previous: Int
        var latest: Int
    }

    /// One category, latest finished cycle against the one before it.
    struct Change: Hashable, Sendable, Identifiable {
        var id: UUID
        var name: String
        var previousMinor: Int
        var latestMinor: Int
        var deltaMinor: Int { Money.saturatedSubtract(latestMinor, previousMinor) }
    }

    var currency: Currency
    var cycles: [Cycle]
    /// Every category with spending, largest first.
    var categories: [CategoryLine]
    var merchants: [MerchantLine]
    var largestExpenses: [LargeExpense]
    var recurring: [RecurringLine]
    var balance: Balance?
    /// Sorted by size of the move, largest first. Empty with fewer than two
    /// finished cycles: half a month against a whole one says nothing.
    var changes: [Change]
    /// Indices into `cycles` that `changes` compares.
    var comparedCycles: ComparedPair?
    /// Rows left out for being in another currency than `currency`.
    var skippedForeignCount: Int

    var totalExpenseMinor: Int { cycles.reduce(0) { Money.saturatedAdd($0, $1.expenseMinor) } }
    var totalIncomeMinor: Int { cycles.reduce(0) { Money.saturatedAdd($0, $1.incomeMinor) } }
    var totalNetMinor: Int { Money.saturatedSubtract(totalIncomeMinor, totalExpenseMinor) }
    var operationCount: Int { cycles.reduce(0) { $0 + $1.operationCount } }
    var isEmpty: Bool { operationCount == 0 }

    func share(of minor: Int) -> Double {
        let total = totalExpenseMinor
        return total > 0 ? Double(minor) / Double(total) : 0
    }

    /// The category whose spending grew the most between the compared cycles.
    var biggestGrowth: Change? { changes.filter { $0.deltaMinor > 0 }.max { $0.deltaMinor < $1.deltaMinor } }

    /// Categories that grew, with last-but-one cycle as the suggested limit.
    /// Up to three: a plan with eight lines is a list nobody follows.
    var plan: [Change] {
        Array(changes.filter { $0.deltaMinor > 0 }.sorted { $0.deltaMinor > $1.deltaMinor }.prefix(3))
    }

    var planSavingMinor: Int { plan.reduce(0) { Money.saturatedAdd($0, $1.deltaMinor) } }
}

// MARK: - Building

extension FinancialReport {

    struct Input: Sendable {
        /// Consecutive, oldest first.
        var cycles: [ClosedRange<Date>]
        var transactions: [Transaction]
        var categories: [Category]
        var merchants: [Merchant]
        var rules: [RecurringRule]
        var balancePoints: [BalancePoint]
        var currency: Currency
        var now: Date
        var topMerchants = 6
        var topExpenses = 6
    }

    static func build(_ input: Input) -> FinancialReport {
        let cycleCount = input.cycles.count
        let categoryById = Dictionary(input.categories.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let merchantById = Dictionary(input.merchants.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let ruleById = Dictionary(input.rules.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        var cycles = input.cycles.map {
            Cycle(range: $0, incomeMinor: 0, expenseMinor: 0, operationCount: 0, isComplete: $0.upperBound < input.now)
        }
        var byCategory: [UUID: [Int]] = [:]
        var byMerchant: [String: (count: Int, total: Int)] = [:]
        var byRule: [UUID: [Int]] = [:]
        var expenses: [LargeExpense] = []
        var skipped = 0

        for tx in input.transactions {
            guard let index = input.cycles.firstIndex(where: { $0.contains(tx.date) }) else { continue }
            switch tx.kind {
            case .transfer, .adjustment: continue
            case .expense, .income: break
            }
            guard tx.money.currency == input.currency else { skipped += 1; continue }
            let amount = tx.money.magnitudeMinor
            cycles[index].operationCount += 1

            if case .income = tx.kind {
                cycles[index].incomeMinor = Money.saturatedAdd(cycles[index].incomeMinor, amount)
                continue
            }

            cycles[index].expenseMinor = Money.saturatedAdd(cycles[index].expenseMinor, amount)

            let categoryId = tx.categoryId ?? Category.uncategorizedId
            var perCycle = byCategory[categoryId] ?? Array(repeating: 0, count: cycleCount)
            perCycle[index] = Money.saturatedAdd(perCycle[index], amount)
            byCategory[categoryId] = perCycle

            let merchantName = merchantName(of: tx, merchants: merchantById)
            if let merchantName {
                let current = byMerchant[merchantName] ?? (0, 0)
                byMerchant[merchantName] = (current.count + 1, Money.saturatedAdd(current.total, amount))
            }

            if let ruleId = tx.recurringRuleId, ruleById[ruleId] != nil {
                var perRule = byRule[ruleId] ?? Array(repeating: 0, count: cycleCount)
                perRule[index] = Money.saturatedAdd(perRule[index], amount)
                byRule[ruleId] = perRule
            }

            let categoryName = categoryById[categoryId]?.name ?? "Uncategorized"
            expenses.append(LargeExpense(
                id: tx.id,
                date: tx.date,
                title: tx.displayTitle(merchantName: merchantName) ?? categoryName,
                categoryName: categoryName,
                amountMinor: amount,
                cycleIndex: index
            ))
        }

        let categories = byCategory.map { id, perCycle in
            let category = categoryById[id]
            return CategoryLine(
                id: id,
                name: category?.name ?? "Uncategorized",
                icon: category?.icon ?? "questionmark",
                colorHex: category?.colorHex ?? 0x8A93A0,
                imageData: category?.imageData,
                perCycleMinor: perCycle,
                totalMinor: perCycle.reduce(0, Money.saturatedAdd)
            )
        }
        .sorted { ($0.totalMinor, $1.name) > ($1.totalMinor, $0.name) }

        let merchants = byMerchant
            .map { MerchantLine(name: $0.key, count: $0.value.count, totalMinor: $0.value.total) }
            .sorted { ($0.totalMinor, $1.name) > ($1.totalMinor, $0.name) }

        let recurring = byRule.compactMap { id, perCycle -> RecurringLine? in
            guard let rule = ruleById[id] else { return nil }
            return RecurringLine(id: id, name: rule.name, perCycleMinor: perCycle,
                                 totalMinor: perCycle.reduce(0, Money.saturatedAdd))
        }
        .sorted { ($0.totalMinor, $1.name) > ($1.totalMinor, $0.name) }

        let largest = expenses
            .sorted { ($0.amountMinor, $1.date) > ($1.amountMinor, $0.date) }
            .prefix(input.topExpenses)

        let compared = comparedIndices(cycles)
        let changes: [Change] = compared.map { pair in
            categories.compactMap { line in
                let previous = line.perCycleMinor[pair.previous]
                let latest = line.perCycleMinor[pair.latest]
                guard previous != latest else { return nil }
                return Change(id: line.id, name: line.name, previousMinor: previous, latestMinor: latest)
            }
            .sorted { abs($0.deltaMinor) > abs($1.deltaMinor) }
        } ?? []

        return FinancialReport(
            currency: input.currency,
            cycles: cycles,
            categories: categories,
            merchants: Array(merchants.prefix(input.topMerchants)),
            largestExpenses: Array(largest),
            recurring: recurring,
            balance: Balance(points: input.balancePoints),
            changes: changes,
            comparedCycles: compared,
            skippedForeignCount: skipped
        )
    }

    /// The last two finished cycles. A running cycle is never compared: its
    /// totals are a fraction of what they will be.
    private static func comparedIndices(_ cycles: [Cycle]) -> ComparedPair? {
        let complete = cycles.indices.filter { cycles[$0].isComplete }
        guard complete.count >= 2 else { return nil }
        return ComparedPair(previous: complete[complete.count - 2], latest: complete[complete.count - 1])
    }

    private static func merchantName(of tx: Transaction, merchants: [UUID: Merchant]) -> String? {
        if let id = tx.merchantId, let merchant = merchants[id] { return merchant.canonicalName }
        let raw = tx.originalMerchantName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? nil : raw
    }
}

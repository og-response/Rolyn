#if DEBUG
import Foundation

/// Invented records for pictures and for trying the app: launch it in a simulator with
/// `--demo-data`. The store is in memory, so nothing real is read or changed.
enum DemoData {
    static let isEnabled: Bool = {
        #if targetEnvironment(simulator)
        ProcessInfo.processInfo.arguments.contains("--demo-data")
        #else
        false
        #endif
    }()

    static let currency = Currency.eur
    static let mainId = id(1), savingsId = id(2)

    static let loan = Loan(balance: euros(6_400), annualRate: 4.9, payment: euros(240))

    /// For this launch only: the argument domain is never written to disk.
    static func overrideSettings(_ defaults: UserDefaults, now: Date = Date(), calendar: Calendar = .current) {
        var values = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        values["settings.mainCurrency"] = currency.code
        values["settings.startDayOfMonth"] = calendar.component(.day, from: monthStart(now, calendar))
        values["settings.homeShowsAllAccounts"] = true
        values["settings.selectedAccountId"] = ""
        values["settings.selectedWorkspaceId"] = ""
        defaults.setVolatileDomain(values, forName: UserDefaults.argumentDomain)
    }

    /// The month starts about 16 days ago, so budgets and forecasts always look half-way.
    private static func monthStart(_ now: Date, _ calendar: Calendar) -> Date {
        let start = calendar.startOfDay(for: day(-16, from: now, calendar))
        let number = calendar.component(.day, from: start)
        return number > 28 ? day(28 - number, from: start, calendar) : start
    }

    static func fill(_ store: RolynStore, now: Date, calendar: Calendar = .current) async throws {
        try await store.save(Account(id: mainId, name: "Main card", iconAsset: "creditcard.fill", iconColorHex: 0x3A3A3C,
                                     currency: currency, initialBalance: euros(380), sortOrder: 0, isMain: true))
        try await store.save(Account(id: Account.defaultCashId, name: "Cash", iconAsset: "banknote.fill", iconColorHex: 0x2FB8B0,
                                     currency: currency, initialBalance: euros(120), sortOrder: 1))
        try await store.save(Account(id: savingsId, name: "Savings", iconAsset: "star.fill", iconColorHex: 0xF5A623,
                                     currency: currency, initialBalance: euros(7_250), sortOrder: 2, includeInBalance: false))
        try await store.setMainAccount(id: mainId)

        try await store.save(transactions(now: now, calendar: calendar))

        for (index, budget) in budgets.enumerated() {
            try await store.saveBudget(Budget(id: id(100 + index), categoryId: budget.category, limit: euros(budget.limit)))
        }
        for (index, item) in subscriptions.enumerated() {
            try await store.saveSubscription(
                Subscription(id: id(200 + index), name: item.name, amount: euros(item.amount), cadence: item.cadence,
                             nextChargeDate: day(item.inDays, from: now, calendar), colorHex: item.color),
                workspaceId: Workspace.defaultId)
        }
        for (index, goal) in goals.enumerated() {
            let entries = goal.saved.enumerated().map { step, amount in
                SavingsGoal.Entry(id: id(400 + index * 20 + step), amountMinor: euros(amount).amountMinor,
                                  date: day(-30 * (goal.saved.count - step), from: now, calendar))
            }
            try await store.saveGoal(SavingsGoal(id: id(300 + index), workspaceId: Workspace.defaultId, name: goal.name,
                                                 icon: goal.icon, colorHex: goal.color, target: euros(goal.target),
                                                 plan: .monthly(euros(goal.monthly).amountMinor), reminderDay: nil,
                                                 createdAt: day(-120, from: now, calendar)))
            for entry in entries { try await store.saveGoalEntry(entry, goalId: id(300 + index)) }
        }
    }

    private typealias Seed = CategorySeed.ID

    private static let budgets: [(category: UUID, limit: Decimal)] = [
        (Seed.food, 520), (Seed.transport, 90), (Seed.shopping, 160), (Seed.entertainment, 80), (Seed.health, 70),
    ]

    private static let subscriptions: [(name: String, amount: Decimal, cadence: Subscription.Cadence, inDays: Int, color: UInt32)] = [
        ("Internet", 34.90, .monthly, 2, 0x1D6FE8), ("Music", 10.99, .monthly, 4, 0x2FA84C),
        ("Cloud storage", 2.99, .monthly, 6, 0x2FB8B0), ("Gym", 29, .monthly, 9, 0xD9534F),
        ("Electricity", 58, .monthly, 12, 0xF5A623), ("Travel insurance", 96, .yearly, 40, 0x6B6BE0),
    ]

    private static let goals: [(name: String, icon: String, color: UInt32, target: Decimal, monthly: Decimal, saved: [Decimal])] = [
        ("Trip to Japan", "airplane", 0x1D6FE8, 3_200, 300, [450, 300, 300, 450]),
        ("Emergency fund", "heart.fill", 0x2FA84C, 4_000, 200, [900, 700, 600, 600]),
        ("New laptop", "desktopcomputer", 0xA463D8, 1_600, 150, [200, 150, 150]),
    ]

    /// Repeats every week, so each month looks lived in and today is never empty.
    private static let week: [(back: Int, title: String, amount: Decimal, category: UUID, child: UUID, cash: Bool)] = [
        (0, "Lunch", 12.40, Seed.food, Seed.restaurants, false),
        (0, "Tram ticket", 2.80, Seed.transport, Seed.publicTransport, false),
        (0, "Green Market", 23.15, Seed.food, Seed.groceries, false),
        (1, "Corner Bakery", 4.60, Seed.food, Seed.coffee, true),
        (1, "Cinema", 11.50, Seed.entertainment, Seed.movies, false),
        (2, "Green Market", 31.70, Seed.food, Seed.groceries, false),
        (3, "Bookshop", 18.90, Seed.shopping, Seed.shoppingOther, false),
        (4, "Coffee", 3.90, Seed.food, Seed.coffee, true),
        (4, "Taxi", 9.60, Seed.transport, Seed.taxi, false),
        (5, "Pharmacy", 8.25, Seed.health, Seed.pharmacy, false),
        (6, "Dinner with friends", 27.50, Seed.food, Seed.restaurants, false),
    ]

    private static func transactions(now: Date, calendar: Calendar) -> [Transaction] {
        var result: [Transaction] = []
        func add(_ title: String, _ amount: Decimal, _ kind: TransactionKind, _ date: Date,
                 _ account: UUID, _ category: UUID?, _ child: UUID?) {
            guard date <= now else { return }
            result.append(Transaction(id: id(1_000 + result.count), money: euros(amount), kind: kind, date: date, accountId: account,
                                      categoryId: category, subcategoryId: child, categorizationSource: .userTransactionOverride,
                                      categorizationConfidence: .high, comment: title, needsReview: false, recurringRuleId: nil))
        }
        for weekIndex in 0..<20 {
            for (index, item) in week.enumerated() {
                let shift = Decimal((weekIndex * 7 + index * 3) % 5) * 0.85
                add(item.title, weekIndex == 0 ? item.amount : item.amount + shift, .expense,
                    day(-(weekIndex * 7 + item.back), from: now, calendar).addingTimeInterval(Double(-index * 60)),
                    item.cash ? Account.defaultCashId : mainId, item.category, item.child)
            }
        }
        for back in 0..<5 {
            guard let start = calendar.date(byAdding: .month, value: -back, to: monthStart(now, calendar)) else { continue }
            func on(_ offset: Int) -> Date { day(offset, from: start, calendar).addingTimeInterval(10 * 3_600) }
            add("Salary", 2_350, .income, on(0), mainId, Seed.income, Seed.salary)
            add("To savings", 400, .transfer(toAccountId: savingsId), on(1), mainId, nil, nil)
            add("Rent", 890, .expense, on(2), mainId, Seed.bills, Seed.rent)
            add("Cash", 60, .transfer(toAccountId: Account.defaultCashId), on(4), mainId, nil, nil)
            add("Winter jacket", back == 0 ? 74 : 42, .expense, on(9), mainId, Seed.shopping, Seed.clothing)
            add("Electricity", 58, .expense, on(28), mainId, Seed.bills, Seed.utilities)
        }
        return result
    }

    private static func euros(_ amount: Decimal) -> Money {
        Money(amountMinor: NSDecimalNumber(decimal: amount * 100).intValue, currency: currency)
    }

    private static func day(_ offset: Int, from now: Date, _ calendar: Calendar) -> Date {
        calendar.date(byAdding: .day, value: offset, to: now) ?? now
    }

    private static func id(_ number: Int) -> UUID {
        UUID(uuidString: String(format: "DE300000-0000-0000-0000-%012d", number))!
    }
}
#endif

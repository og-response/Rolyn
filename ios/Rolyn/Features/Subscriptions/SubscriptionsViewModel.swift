import Foundation
import Observation

@MainActor
@Observable
final class SubscriptionsViewModel {
    struct Month: Hashable {
        struct Item: Identifiable, Hashable {
            let id: PaymentMonth.Payment.ID
            var name: String
            var amountText: String
            var dayText: String
            var isToday: Bool
            var icon: String
            var colorHex: UInt32
            var imageData: Data?
        }

        var title: String
        var totalMinor: Int
        var totalText: String?
        var countText: String
        var longCountText: String
        var note: String?
        var items: [Item]
    }

    var errorMessage: String?
    private var workspaceID: UUID?
    private(set) var isLoaded = false
    private var categoryByCharge: [UUID: Category] = [:]
    private var ruleCharges: [ScheduledCharge] = []
    private var recordedCount = 0
    private var budgetCurrency: Currency = .pln
    private(set) var month: Month?
    private(set) var subscriptions: [Subscription] = []
    private(set) var recurringCharges: [Subscription] = []
    private(set) var shownMonth: Date
    private var brandLogos: [String: Data] = [:]

    private let defaults: UserDefaults
    private let deps: AppDependencies?
    private static let storageKey = "subscriptions.v2"

    static let palette: [UInt32] = [
        0x1DB954, 0x2FB6A8, 0xE85D53, 0x7B7BF0, 0xE0A93C, 0x3E8BFF, 0xD9418C, 0xA97BF0,
    ]

    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 1
        return calendar
    }()

    init(deps: AppDependencies? = nil, defaults: UserDefaults = .standard) {
        self.deps = deps
        self.defaults = defaults
        self.shownMonth = Calendar(identifier: .gregorian)
            .date(from: Calendar(identifier: .gregorian).dateComponents([.year, .month], from: Date())) ?? Date()
        if deps == nil { load() }
    }

    private var allCharges: [Subscription] { subscriptions + recurringCharges }

    var isEmpty: Bool { allCharges.isEmpty }
    var upcoming: [Subscription] { allCharges.sorted { $0.nextChargeDate < $1.nextChargeDate } }
    var next: Subscription? { upcoming.first }
    var activeCount: Int { allCharges.count }

    var primaryCurrency: Currency {
        let counts = Dictionary(grouping: allCharges, by: \.currency).mapValues(\.count)
        return counts.max { $0.value < $1.value }?.key ?? AppSettings.shared.mainCurrency
    }

    var hasMixedCurrencies: Bool { Set(allCharges.map(\.currency)).count > 1 }

    private var primarySubscriptions: [Subscription] {
        allCharges.filter { $0.currency == primaryCurrency }
    }

    var monthlyCostText: String {
        Formatters.money(minor: primarySubscriptions.map(\.monthlyMinor).reduce(0, Money.saturatedAdd), currency: primaryCurrency)
    }

    var perYearText: String {
        Formatters.money(minor: primarySubscriptions.map(\.yearlyMinor).reduce(0, Money.saturatedAdd), currency: primaryCurrency)
    }

    func amountText(_ subscription: Subscription, forceSign: Bool = false) -> String {
        Formatters.money(minor: subscription.amount.amountMinor, currency: subscription.currency, forceSign: forceSign)
    }

    var draftCurrency: Currency { subscriptions.last?.currency ?? AppSettings.shared.mainCurrency }

    // MARK: - Mutations

    var canAddRecurring: Bool {
        FreeTier.isPro() || subscriptions.count + recurringCharges.count < FreeTier.recurringPayments
    }

    func add(name: String, amount: Money, cadence: Subscription.Cadence, nextChargeDate: Date, logoData: Data?) async {
        let subscription = Subscription(
            name: name,
            amount: amount,
            cadence: cadence,
            nextChargeDate: nextChargeDate,
            colorHex: Self.palette[subscriptions.count % Self.palette.count],
            logoData: logoData
        )
        if let deps {
            do {
                let scope = try await deps.activeScope()
                try await deps.subscriptions.saveSubscription(subscription, workspaceId: scope.workspace.id)
                await loadRecurringCharges()
                await PaymentReminderScheduler.refresh(deps: deps)
            } catch { errorMessage = error.localizedDescription }
        } else { subscriptions.append(subscription); save() }
    }

    func delete(_ id: UUID) async -> Bool {
        if let deps {
            do {
                try await deps.subscriptions.deleteSubscription(id: id)
                await loadRecurringCharges()
                await PaymentReminderScheduler.refresh(deps: deps)
                return true
            } catch { errorMessage = error.localizedDescription; return false }
        }
        subscriptions.removeAll { $0.id == id }
        save()
        return true
    }

    func canDelete(_ subscription: Subscription) -> Bool {
        subscriptions.contains { $0.id == subscription.id }
    }

    func loadRecurringCharges() async {
        guard let deps, deps.isStoreReady else { return }
        let rules: [RecurringRule]
        do {
            let scope = try await deps.activeScope()
            workspaceID = scope.workspace.id
            budgetCurrency = AppSettings.shared.budgetCurrency(in: scope.accounts)
            let ids = scope.accounts.map(\.id)
            async let savedRequest = deps.subscriptions.subscriptionItems(workspaceId: scope.workspace.id)
            async let rulesRequest = deps.recurringRules.all()
            async let categoriesRequest = deps.categories.all(workspaceId: scope.workspace.id)
            async let recentRequest = deps.transactions.inRange(monthRange(deps.clock.now), accountIds: ids)
            let (saved, allRules, categories, recent) = try await (
                savedRequest, rulesRequest, categoriesRequest, recentRequest
            )
            subscriptions = saved
            rules = allRules.filter { ids.contains($0.accountId) }
            let categoryById = Dictionary(keepingFirst: categories.map { ($0.id, $0) })
            categoryByCharge = Dictionary(keepingFirst: rules.compactMap { rule in
                rule.categoryId.flatMap { categoryById[$0] }.map { (rule.id, $0) }
            })
            recordedCount = recent.filter { $0.recurringRuleId != nil && $0.kind == .expense }.count
        } catch { errorMessage = error.localizedDescription; return }
        defer {
            isLoaded = true
            month = makeMonth()
        }
        ruleCharges = rules.filter { $0.kind == .expense }.map { ScheduledCharge($0) }
        recurringCharges = rules.compactMap { rule in
            guard case .expense = rule.kind else { return nil }
            let cadence: Subscription.Cadence
            switch rule.schedule {
            case .monthly: cadence = .monthly
            case .yearly: cadence = .yearly
            }
            return Subscription(
                id: rule.id,
                name: rule.name,
                amount: rule.money,
                cadence: cadence,
                nextChargeDate: rule.nextFireDate,
                colorHex: Self.palette[Int(rule.id.uuid.0) % Self.palette.count],
                logoData: nil
            )
        }
    }

    /// A charge's avatar image: its own stored logo, or a brand logo looked up by
    /// name (the same provider Home, Operations and the calendar use). Lets the
    /// "next charge" row and recurring charges show a real icon instead of just a
    /// monogram, even when nothing was saved with the subscription.
    func logoData(for subscription: Subscription) -> Data? {
        if let data = subscription.logoData { return data }
        guard let query = BrandDomainGuesser.logoQuery(for: subscription.name) else { return nil }
        return brandLogos[query]
    }

    /// Fetches and caches brand logos for every charge without a stored image.
    /// A no-op when Brand logos are disabled — the provider returns nil.
    func resolveBrandLogos() async {
        guard let deps else { return }
        let queries = Set(allCharges.compactMap { charge in
            charge.logoData == nil ? BrandDomainGuesser.logoQuery(for: charge.name) : nil
        }).filter { brandLogos[$0] == nil }
        guard !queries.isEmpty else { return }
        let logos = deps.logoProvider()
        for query in queries {
            if let data = await logos.logo(forBrand: query) { brandLogos[query] = data }
        }
        month = makeMonth()
    }

    // MARK: - This month

    static let followingCount = 5

    private func monthRange(_ now: Date) -> ClosedRange<Date> {
        StatsPeriod.thisMonth.range(now: now, settings: AppSettings.shared.periodSettings)
    }

    private func makeMonth() -> Month? {
        guard let deps, !isEmpty else { return nil }
        let now = deps.clock.now
        let range = monthRange(now)
        let plan = PaymentMonth(
            charges: subscriptions.map { ScheduledCharge($0, calendar: calendar) } + ruleCharges,
            recordedCount: recordedCount,
            range: range,
            now: now,
            calendar: calendar
        )
        let chargeById = Dictionary(keepingFirst: allCharges.map { ($0.id, $0) })
        let rates = deps.totalRates()
        let prices = plan.left.compactMap { chargeById[$0.chargeId]?.amount }
        let currency = totalCurrency(of: prices, rates: rates)
        var total = 0
        var missing: [Currency] = []
        for price in prices {
            if let converted = rates.convert(price, to: currency, on: nil, calendar: calendar) {
                total = Money.saturatedAdd(total, converted.magnitudeMinor)
            } else {
                missing.append(price.currency)
            }
        }
        let isDone = plan.left.isEmpty
        let shown = isDone ? Array(plan.following.prefix(Self.followingCount)) : plan.left
        return Month(
            title: (isDone ? "Nothing left to pay " : "Still to pay ") + monthEnd(range),
            totalMinor: total,
            totalText: isDone ? nil : Formatters.money(minor: total, currency: currency),
            countText: isDone ? "Next" : "\(plan.left.count) of \(plan.count) left",
            longCountText: "\(plan.left.count) of \(plan.count) \(plan.count == 1 ? "payment" : "payments") left",
            note: Self.missingNote(missing),
            items: shown.compactMap { payment in
                chargeById[payment.chargeId].map { item($0, on: payment, isDone: isDone, now: now) }
            }
        )
    }

    private func totalCurrency(of prices: [Money], rates: ExchangeRateTable) -> Currency {
        let candidates = [budgetCurrency] + prices.map(\.currency)
        return candidates.first { target in
            prices.contains { rates.convert($0, to: target, on: nil, calendar: calendar) != nil }
        } ?? budgetCurrency
    }

    private func item(_ charge: Subscription, on payment: PaymentMonth.Payment, isDone: Bool, now: Date) -> Month.Item {
        let category = categoryByCharge[charge.id]
        let isToday = calendar.isDate(payment.date, inSameDayAs: now)
        let day = isDone
            ? Formatters.shortDate(payment.date)
            : "\(Formatters.weekday(payment.date).prefix(3)) \(calendar.component(.day, from: payment.date))"
        return Month.Item(
            id: payment.id,
            name: charge.name,
            amountText: amountText(charge),
            dayText: isToday ? "Today" : day,
            isToday: isToday,
            icon: category?.icon ?? "arrow.2.squarepath",
            colorHex: category?.colorHex ?? charge.colorHex,
            imageData: charge.logoData ?? category?.imageData ?? logoData(for: charge)
        )
    }

    private func monthEnd(_ range: ClosedRange<Date>) -> String {
        AppSettings.shared.periodSettings.startDayOfMonth == 1
            ? "in \(Self.monthNames[calendar.component(.month, from: range.lowerBound) - 1])"
            : "by \(Formatters.shortDate(range.upperBound))"
    }

    private static func missingNote(_ currencies: [Currency]) -> String? {
        guard !currencies.isEmpty else { return nil }
        let codes = Set(currencies.map(\.code)).sorted().joined(separator: ", ")
        let noun = currencies.count == 1 ? "payment" : "payments"
        return "Without \(currencies.count) \(noun) in \(codes)"
    }

    // MARK: - Calendar (shown month, with recurrence)

    func nextMonth() { shownMonth = calendar.date(byAdding: .month, value: 1, to: shownMonth) ?? shownMonth }
    func prevMonth() { shownMonth = calendar.date(byAdding: .month, value: -1, to: shownMonth) ?? shownMonth }

    var weekdaySymbols: [String] { ["S", "M", "T", "W", "T", "F", "S"] }

    private static let monthNames = [
        "January", "February", "March", "April", "May", "June",
        "July", "August", "September", "October", "November", "December",
    ]
    private static let shortMonthNames = [
        "Jan", "Feb", "Mar", "Apr", "May", "Jun",
        "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
    ]

    var monthTitle: String {
        "\(Self.monthNames[calendar.component(.month, from: shownMonth) - 1]) \(calendar.component(.year, from: shownMonth))"
    }

    var daysInMonth: Int {
        calendar.range(of: .day, in: .month, for: shownMonth)?.count ?? 30
    }

    var leadingBlanks: Int {
        guard let first = firstOfShownMonth else { return 0 }
        return calendar.component(.weekday, from: first) - 1
    }

    var calendarCells: [Int?] {
        Array(repeating: Int?.none, count: leadingBlanks) + (1...daysInMonth).map { Int?.some($0) }
    }

    var chargeCount: Int { allCharges.filter { chargesInShownMonth($0) }.count }

    func dotColors(forDay day: Int) -> [UInt32] {
        allCharges.filter { chargesInShownMonth($0) && chargeDay($0) == day }.map(\.colorHex)
    }

    func isToday(_ day: Int) -> Bool {
        calendar.isDate(shownMonth, equalTo: Date(), toGranularity: .month)
            && day == calendar.component(.day, from: Date())
    }

    // MARK: - Row text

    func relativeLabel(_ subscription: Subscription) -> String {
        let start = calendar.startOfDay(for: Date())
        let target = calendar.startOfDay(for: subscription.nextChargeDate)
        let days = calendar.dateComponents([.day], from: start, to: target).day ?? 0
        switch days {
        case ..<0: return "\(-days) days ago"
        case 0: return "Today"
        case 1: return "Tomorrow"
        default: return "In \(days) days"
        }
    }

    func detailLine(_ subscription: Subscription) -> String {
        let month = calendar.component(.month, from: subscription.nextChargeDate)
        let day = calendar.component(.day, from: subscription.nextChargeDate)
        return "\(subscription.cadence.label) · \(Self.shortMonthNames[month - 1]) \(day)"
    }

    // MARK: - Helpers

    private var firstOfShownMonth: Date? {
        calendar.date(from: calendar.dateComponents([.year, .month], from: shownMonth))
    }

    private func chargeDay(_ subscription: Subscription) -> Int {
        min(calendar.component(.day, from: subscription.nextChargeDate), daysInMonth)
    }

    private func chargesInShownMonth(_ subscription: Subscription) -> Bool {
        switch subscription.cadence {
        case .monthly:
            return true
        case .yearly:
            return calendar.component(.month, from: shownMonth)
                == calendar.component(.month, from: subscription.nextChargeDate)
        }
    }

    static func loadPersisted(_ defaults: UserDefaults = .standard) -> [Subscription] {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([Subscription].self, from: data)
        else { return [] }
        return decoded
    }

    private func load() {
        subscriptions = Self.loadPersisted(defaults)
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(subscriptions) else { return }
        defaults.set(data, forKey: Self.storageKey)
        Task { if let deps { await PaymentReminderScheduler.refresh(deps: deps) } }
    }
}

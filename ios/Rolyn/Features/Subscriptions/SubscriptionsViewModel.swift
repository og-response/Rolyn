import Foundation
import Observation

@MainActor
@Observable
final class SubscriptionsViewModel {
    var errorMessage: String?
    private var workspaceID: UUID?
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
            subscriptions = try await deps.subscriptions.subscriptionItems(workspaceId: scope.workspace.id)
            let ids = Set(scope.accounts.map(\.id))
            rules = try await deps.recurringRules.all().filter { ids.contains($0.accountId) }
        } catch { errorMessage = error.localizedDescription; return }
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

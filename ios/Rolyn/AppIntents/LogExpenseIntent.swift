import AppIntents
import Foundation
import Observation
import UserNotifications

struct RolynAppShortcuts: AppShortcutsProvider {
    static var shortcutTileColor: ShortcutTileColor = .teal

    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: LogExpenseIntent(),
            phrases: [
                "Log an Apple Pay purchase in \(.applicationName)",
                "Add an Apple Pay purchase to \(.applicationName)"
            ],
            shortTitle: "Log Apple Pay Purchase",
            systemImageName: "creditcard"
        )
        AppShortcut(
            intent: LogWalletNotificationIntent(),
            phrases: ["Log a Wallet payment in \(.applicationName)"],
            shortTitle: "Log Wallet Payment",
            systemImageName: "bell.badge"
        )
        AppShortcut(
            intent: LogBankMessageIntent(),
            phrases: ["Log a bank message in \(.applicationName)"],
            shortTitle: "Log Bank Message",
            systemImageName: "message"
        )
    }
}

struct LogExpenseIntent: AppIntent {
    static var title: LocalizedStringResource = "Log Apple Pay Purchase"
    static var description = IntentDescription(
        "Saves the Wallet amount, merchant and card in the background and categorizes the purchase automatically."
    )
    static var openAppWhenRun = false

    @Parameter(title: "Amount", requestValueDialog: "What was the purchase amount? For automatic capture, use Shortcut Input → Amount → Currency Amount. See Wallet & Apple Pay in Rolyn's Settings.")
    var amount: Double
    @Parameter(title: "Currency", default: "") var currency: String
    @Parameter(title: "Card", default: "") var card: String
    @Parameter(title: "Merchant", default: "") var merchant: String

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$amount) \(\.$currency) from \(\.$merchant) paid with \(\.$card)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await logPurchase(using: .shared, defaults: AppGroup.defaults)
        return .result()
    }

    @MainActor
    func logPurchase(using service: ApplePayIntentService, defaults: UserDefaults) async throws {
        ApplePayAutomationStatus.record(.received, source: .transaction, defaults: defaults)
        do {
            let decimalAmount = try ApplePayIntentAmount.decimal(from: amount)
            let outcome = try await service.log(
                amount: decimalAmount, currencyCode: currency, merchant: merchant, card: card
            )
            ApplePayAutomationStatus.record(outcome, source: .transaction, defaults: defaults)
        } catch {
            ApplePayAutomationStatus.record(
                error is ApplePayIntentAmount.Error ? .invalidAmount : .failed,
                source: .transaction,
                defaults: defaults
            )
            throw error
        }
    }
}

struct ApplePayAutomationStatus: Codable, Equatable, Sendable {
    enum State: String, Codable, Sendable {
        case received, saved, queued, needsAccount, invalidAmount, failed, skipped, duplicate
        case noInput, notAPayment
    }

    let state: State
    let date: Date
    let source: ApplePayCaptureSource?
    let lastSuccessDate: Date?

    var hasSuccessfulPayment: Bool { source != nil && lastSuccessDate != nil }

    init(
        state: State,
        date: Date,
        source: ApplePayCaptureSource? = nil,
        lastSuccessDate: Date? = nil
    ) {
        self.state = state
        self.date = date
        self.source = source
        self.lastSuccessDate = lastSuccessDate
    }

    private static let key = "applepay.lastRun.v1"
    private static let sourceKeyPrefix = "applepay.lastRun.v2."

    static func load(defaults: UserDefaults = AppGroup.defaults) -> Self? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    static func load(source: ApplePayCaptureSource, defaults: UserDefaults = AppGroup.defaults) -> Self? {
        guard let data = defaults.data(forKey: sourceKeyPrefix + source.rawValue),
              let status = try? JSONDecoder().decode(Self.self, from: data),
              status.source == source else { return nil }
        return status
    }

    static func erase(defaults: UserDefaults = AppGroup.defaults) {
        defaults.removeObject(forKey: key)
        for source in ApplePayCaptureSource.allCases {
            defaults.removeObject(forKey: sourceKeyPrefix + source.rawValue)
        }
    }

    static func record(
        _ state: State,
        source: ApplePayCaptureSource? = nil,
        at date: Date = Date(),
        defaults: UserDefaults = AppGroup.defaults
    ) {
        let previousSuccess = source.flatMap { load(source: $0, defaults: defaults)?.lastSuccessDate }
        let lastSuccess: Date?
        if state == .saved, source != nil {
            lastSuccess = previousSuccess.map { max($0, date) } ?? date
        } else {
            lastSuccess = previousSuccess
        }
        let status = Self(state: state, date: date, source: source, lastSuccessDate: lastSuccess)
        guard let data = try? JSONEncoder().encode(status) else { return }
        defaults.set(data, forKey: key)
        if let source { defaults.set(data, forKey: sourceKeyPrefix + source.rawValue) }
    }
}

enum ApplePayIntentAmount {
    enum Error: Swift.Error, LocalizedError {
        case invalid

        var errorDescription: String? {
            "The purchase amount must be greater than zero. Add Log Apple Pay Purchase directly to your automation and set Amount to Shortcut Input → Amount → Currency Amount. See Wallet & Apple Pay in Rolyn's Settings."
        }
    }

    private static let posixLocale = Locale(identifier: "en_US_POSIX")

    static func decimal(from value: Double?) throws -> Decimal {
        guard let value, value.isFinite,
              value > 0,
              let decimal = Decimal(string: String(value), locale: posixLocale)
        else {
            throw Error.invalid
        }
        return decimal
    }
}

@MainActor
protocol ApplePayNotificationSending: AnyObject {
    func expenseSaved(amountText: String, detail: String, transactionId: UUID) async
    func expenseQueued(amount: Decimal, currencyCode: String, merchant: String) async
}

enum ApplePayNotificationPrivacy {
    static let protectedBody = "Open Rolyn to review this expense."
}

struct ApplePayRoutingPreferences: Codable, Sendable, Equatable {
    var workspaceId: UUID?
    var selectedAccountId: UUID?
    var walletDestination: WalletRoutingDestination? = nil
    var walletDestinationLookupPending: Bool? = nil
}

@MainActor
protocol ApplePayPendingQueueing: AnyObject {
    func enqueue(
        amount: Decimal,
        currencyCode: String,
        merchant: String,
        card: String,
        date: Date
    ) throws
    func enqueue(
        amount: Decimal, currencyCode: String, merchant: String, card: String, date: Date,
        routing: ApplePayRoutingSnapshot, source: ApplePayCaptureSource?
    ) throws
}

extension ApplePayPendingQueueing {
    func enqueue(
        amount: Decimal, currencyCode: String, merchant: String, card: String, date: Date,
        routing: ApplePayRoutingSnapshot, source: ApplePayCaptureSource?
    ) throws {
        try enqueue(amount: amount, currencyCode: currencyCode, merchant: merchant, card: card, date: date)
    }
}

@MainActor
final class AppGroupApplePayPendingQueue: ApplePayPendingQueueing {
    func enqueue(
        amount: Decimal,
        currencyCode: String,
        merchant: String,
        card: String,
        date: Date
    ) throws {
        try PendingApplePayQueue.append(
            amount: amount,
            currencyCode: currencyCode,
            merchant: merchant,
            card: card,
            date: date
        )
    }

    func enqueue(
        amount: Decimal, currencyCode: String, merchant: String, card: String, date: Date,
        routing: ApplePayRoutingSnapshot, source: ApplePayCaptureSource?
    ) throws {
        try PendingApplePayQueue.append(
            amount: amount, currencyCode: currencyCode, merchant: merchant, card: card, date: date,
            routing: routing, source: source
        )
    }
}

@MainActor
final class SystemApplePayNotifier: ApplePayNotificationSending {
    func expenseSaved(amountText: String, detail: String, transactionId: UUID) async {
        await send(
            title: "Expense logged",
            body: ApplePayNotificationPrivacy.protectedBody,
            identifier: transactionId.uuidString,
            transactionId: transactionId
        )
    }

    func expenseQueued(amount: Decimal, currencyCode: String, merchant: String) async {
        await send(
            title: "Expense waiting for review",
            body: ApplePayNotificationPrivacy.protectedBody,
            identifier: UUID().uuidString,
            transactionId: nil
        )
    }

    private func send(
        title: String,
        body: String,
        identifier: String,
        transactionId: UUID?
    ) async {
        let center = UNUserNotificationCenter.current()
        let authorization = await center.notificationSettings().authorizationStatus
        guard authorization == .authorized || authorization == .provisional else { return }

        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        if let transactionId { content.userInfo = ["txId": transactionId.uuidString] }

        try? await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
    }
}

@MainActor
final class ApplePayIntentService {
    typealias StoreFactory = @MainActor () throws -> RolynStore
    typealias PreferencesProvider = @MainActor () -> ApplePayRoutingPreferences
    typealias CardRuleProvider = @MainActor (String) throws -> CardRule?
    typealias RoutingMigration = @MainActor (ApplePayRoutingSnapshot, [Account]) -> ApplePayRoutingSnapshot

    private enum LoggingError: Swift.Error {
        case noCompatibleAccount
        case invalidDraft
        case routingUnavailable
    }

    static let shared = ApplePayIntentService()

    private let preferencesProvider: PreferencesProvider
    private let cardRuleProvider: CardRuleProvider
    private let routingMigration: RoutingMigration?
    private let notifier: any ApplePayNotificationSending
    private let pendingQueue: any ApplePayPendingQueueing
    private let requestReview: @MainActor (UUID) -> Void
    private let storeFactory: StoreFactory
    private let captures: ApplePayCaptureLedger
    private let guesser: MerchantCategoryGuesser
    private var store: RolynStore?
    private let usesInjectedStore: Bool
    private var sharedDependencies: AppDependencies?

    init(
        requestReview: (@MainActor (UUID) -> Void)? = nil,
        preferencesProvider: PreferencesProvider? = nil,
        cardRuleProvider: CardRuleProvider? = nil,
        routingMigration: RoutingMigration? = nil,
        notifier: (any ApplePayNotificationSending)? = nil,
        pendingQueue: (any ApplePayPendingQueueing)? = nil,
        captures: ApplePayCaptureLedger = ApplePayCaptureLedger(),
        guesser: MerchantCategoryGuesser = .onDevice,
        storeFactory: StoreFactory? = nil
    ) {
        self.captures = captures
        self.routingMigration = routingMigration
        self.guesser = guesser
        self.requestReview = requestReview ?? { ApplePayReviewQueue.shared.enqueue($0) }
        usesInjectedStore = storeFactory != nil
        self.preferencesProvider = preferencesProvider ?? {
            let settings = AppSettings.shared
            var preferences = ApplePayRoutingPreferences(
                workspaceId: settings.selectedWorkspaceId,
                selectedAccountId: settings.selectedAccountId
            )
            do { preferences.walletDestination = try WalletRoutingStore.loadThrowing() }
            catch { preferences.walletDestinationLookupPending = true }
            return preferences
        }
        self.cardRuleProvider = cardRuleProvider ?? { try CardRuleStore.ruleThrowing(for: $0) }
        self.notifier = notifier ?? SystemApplePayNotifier()
        self.pendingQueue = pendingQueue ?? AppGroupApplePayPendingQueue()
        self.storeFactory = storeFactory ?? {
            RolynStore(modelContainer: try DataStack.makeContainer())
        }
    }

    private func makeStore() async throws -> RolynStore {
        if let store { return store }
        let created = try storeFactory()
        try await created.seedIfNeeded()
        store = created
        return created
    }

    @discardableResult
    func log(
        amount: Decimal,
        currencyCode: String,
        merchant: String,
        card: String,
        source: ApplePayCaptureSource = .transaction
    ) async throws -> ApplePayAutomationStatus.State {
        var routing = ApplePayRoutingSnapshot(preferences: preferencesProvider(), cardRule: nil)
        do { routing.cardRule = try cardRuleProvider(card) }
        catch { routing.cardRuleLookupPending = true }
        let captureDate = Date()
        CardRuleStore.recordSeen(card)
        return try await CaptureGate.run { () async throws -> ApplePayAutomationStatus.State in
            guard let capture = captures.claim(
                amount: amount, merchant: merchant, source: source,
                currencyCode: currencyCode, card: card, at: captureDate
            ) else {
                return .duplicate
            }
            do {
                try await logToStore(
                    amount: amount,
                    currencyCode: currencyCode,
                    merchant: merchant,
                    card: card,
                    date: captureDate,
                    routing: routing
                )
                return .saved
            } catch {
                if case LoggingError.invalidDraft = error {
                    captures.release(capture)
                    throw error
                }
                do {
                    try pendingQueue.enqueue(
                        amount: amount,
                        currencyCode: currencyCode,
                        merchant: merchant,
                        card: card,
                        date: captureDate,
                        routing: routing,
                        source: source
                    )
                } catch {
                    captures.release(capture)
                    throw error
                }
                await notifier.expenseQueued(
                    amount: amount,
                    currencyCode: currencyCode,
                    merchant: merchant
                )
                if case LoggingError.noCompatibleAccount = error { return .needsAccount }
                return .queued
            }
        }
    }

    private func logToStore(
        amount: Decimal,
        currencyCode: String,
        merchant: String,
        card: String,
        date: Date,
        routing: ApplePayRoutingSnapshot
    ) async throws {
        guard routing.cardRuleLookupPending != true,
              routing.preferences.walletDestinationLookupPending != true else {
            throw LoggingError.routingUnavailable
        }
        let accountPort: any AccountStore
        let categoryPort: any CategoryStore
        let merchantPort: any MerchantStore
        let transactionPort: any TransactionStore
        if usesInjectedStore {
            let store = try await makeStore()
            accountPort = store; categoryPort = store; merchantPort = store; transactionPort = store
        } else {
            let deps = sharedDependencies ?? AppDependencies.shared
            sharedDependencies = deps
            try await deps.bootstrap()
            accountPort = deps.accounts; categoryPort = deps.categories
            merchantPort = deps.merchants; transactionPort = deps.transactions
        }
        let accounts: [Account] = try await accountPort.all(workspaceId: nil)
        let resolvedRouting = routingMigration?(routing, accounts)
            ?? sharedDependencies?.migratedApplePayRouting(routing, accounts: accounts)
            ?? routing
        guard let (account, cardRule) = ApplePayLogger.resolveAccount(
            currencyCode: currencyCode,
            accounts: accounts,
            routing: resolvedRouting
        ) else {
            throw LoggingError.noCompatibleAccount
        }

        let categories: [Category] = try await categoryPort.all(workspaceId: account.workspaceId)
        let rules = (try? await merchantPort.allMerchantCategoryRules(workspaceId: account.workspaceId)) ?? []
        let history = await ApplePayLogger.history(
            from: transactionPort, accounts: accounts, workspaceId: account.workspaceId
        )
        guard let draft = await ApplePayLogger.draft(
            amount: amount,
            merchant: merchant,
            date: date,
            account: account,
            cardRule: cardRule,
            categories: categories,
            rules: rules,
            history: history,
            guesser: guesser
        ) else {
            throw LoggingError.invalidDraft
        }

        try await transactionPort.save(draft.transaction)
        if draft.transaction.needsReview { requestReview(draft.transaction.id) }

        let amountText = Formatters.money(
            minor: draft.transaction.money.amountMinor,
            currency: account.currency
        )
        await notifier.expenseSaved(
            amountText: amountText,
            detail: draft.categoryName ?? draft.transaction.comment,
            transactionId: draft.transaction.id
        )
    }
}

@MainActor
@Observable
final class ApplePayReviewQueue {
    static let shared = ApplePayReviewQueue()
    private static let key = "applepay.categoryReview.v1"
    private let defaults: UserDefaults
    private(set) var ids: [UUID]

    init(defaults: UserDefaults = AppGroup.defaults) {
        self.defaults = defaults
        ids = (defaults.stringArray(forKey: Self.key) ?? []).compactMap(UUID.init(uuidString:))
    }

    func reload() {
        ids = (defaults.stringArray(forKey: Self.key) ?? []).compactMap(UUID.init(uuidString:))
    }

    func enqueue(_ id: UUID) {
        reload()
        guard !ids.contains(id) else { return }
        ids.append(id)
        defaults.set(ids.map(\.uuidString), forKey: Self.key)
    }

    func finish(_ id: UUID) {
        reload()
        ids.removeAll { $0 == id }
        defaults.set(ids.map(\.uuidString), forKey: Self.key)
    }
}

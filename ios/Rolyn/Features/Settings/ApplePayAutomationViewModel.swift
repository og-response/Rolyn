import Foundation
import Observation
import AppIntents
import UserNotifications

@MainActor
@Observable
final class ApplePayAutomationViewModel {
    enum Method: String, CaseIterable, Identifiable {
        case walletNotification, cardTap

        var id: String { rawValue }
        var source: ApplePayCaptureSource { self == .walletNotification ? .walletNotification : .transaction }
        var title: String { self == .walletNotification ? "Wallet notifications" : "Card tap" }
    }

    struct AccountRow: Identifiable {
        let id: UUID
        let name: String
        let detail: String
        let workspaceId: UUID
    }

    struct CardRow: Identifiable {
        let id: String
        let accountName: String
        let accountDetail: String
        let categoryName: String
        let needsAccount: Bool
    }

    private(set) var accounts: [AccountRow] = []
    private(set) var cards: [CardRow] = []
    private(set) var method: Method
    private(set) var destinationName = "Choose an account"
    private(set) var destinationDetail = "Where your payments will be saved"
    private(set) var destinationAccountId: UUID?
    private(set) var hasDestination = false
    private(set) var statusTitle = "Log payments automatically"
    private(set) var statusDetail = "Choose an account, then enable logging in Shortcuts."
    private(set) var hasSavedPayment = false
    private(set) var hasReceivedEvent = false
    private(set) var canRetryPendingPayments = false
    private(set) var issue: String?
    private(set) var lastNotification: LastWalletNotification?
    private(set) var notificationsAuthorized = true
    private(set) var notificationsDenied = false
    private(set) var isLoaded = false
    private(set) var setupStarted = false
    private(set) var hasPreparedShortcut = false
    private(set) var categoryChoices: [Category] = []
    private(set) var selectedCategoryId: UUID?
    private(set) var selectedSubcategoryId: UUID?
    var errorMessage: String?
    var showsPaywall = false
    let supportsWalletNotifications: Bool

    @ObservationIgnored private let deps: AppDependencies
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var allAccounts: [Account] = []
    @ObservationIgnored private var allCategories: [Category] = []
    @ObservationIgnored private var workspaces: [Workspace] = []
    @ObservationIgnored private var suggestedAccount: Account?
    @ObservationIgnored private var destination: WalletRoutingDestination?
    @ObservationIgnored private var rules: [String: CardRule] = [:]
    @ObservationIgnored private var conflictingCards: Set<String> = []
    @ObservationIgnored private var seenCards: [String] = []
    @ObservationIgnored private var pendingPaymentCount = 0

    private static let methodKey = "applepay.setup.method.v1"
    private static let startedKey = "applepay.setup.started.v1."
    private static let preparedKey = "applepay.setup.prepared.v1."

    init(
        deps: AppDependencies,
        settings: AppSettings? = nil,
        defaults: UserDefaults = AppGroup.defaults,
        supportsWalletNotifications: Bool? = nil
    ) {
        self.deps = deps
        self.settings = settings ?? .shared
        self.defaults = defaults
        let supported: Bool
        if let supportsWalletNotifications { supported = supportsWalletNotifications }
        else if #available(iOS 27.0, *) { supported = true }
        else { supported = false }
        self.supportsWalletNotifications = supported
        let stored = defaults.string(forKey: Self.methodKey).flatMap(Method.init(rawValue:))
        method = supported ? stored ?? .walletNotification : .cardTap
        setupStarted = defaults.bool(forKey: Self.startedKey + method.rawValue)
        hasPreparedShortcut = Self.preparedShortcutExists(for: method, defaults: defaults)
    }

    func load() async {
        isLoaded = false
        do {
            let scope = try await deps.activeScope(settings: settings)
            async let accountRequest = deps.accounts.all()
            async let categoryRequest = deps.categories.all()
            (allAccounts, allCategories) = try await (accountRequest, categoryRequest)
            workspaces = scope.allWorkspaces
            suggestedAccount = scope.anchorAccount
            accounts = allAccounts.map { account in
                AccountRow(id: account.id, name: account.name,
                           detail: accountDetail(account), workspaceId: account.workspaceId)
            }
            destination = try WalletRoutingStore.loadThrowing(defaults: defaults)
            rules = try CardRuleStore.allRulesThrowing(defaults: defaults)
            conflictingCards = try CardRuleStore.conflictingCardsThrowing(defaults: defaults)
            seenCards = CardRuleStore.seenCards(defaults: defaults)
            let seenKeys = Set(seenCards.map(CardRuleStore.normalize))
            seenCards.append(contentsOf: conflictingCards.subtracting(seenKeys).sorted())
            pendingPaymentCount = try PendingApplePayQueue.load(defaults: defaults).count
            refreshDestination()
            refreshCards()
            refreshStatus()
            lastNotification = LastWalletNotification.load(defaults: defaults)
            let authorization = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            notificationsAuthorized = authorization == .authorized || authorization == .provisional
            notificationsDenied = authorization == .denied
            isLoaded = true
        } catch {
            errorMessage = "Couldn't load payment accounts. Please try again."
        }
    }

    func selectMethod(_ method: Method) {
        guard method != .walletNotification || supportsWalletNotifications else { return }
        self.method = method
        defaults.set(method.rawValue, forKey: Self.methodKey)
        setupStarted = defaults.bool(forKey: Self.startedKey + method.rawValue)
        refreshStatus()
    }

    func selectAccount(_ id: UUID, for card: String? = nil) {
        guard let account = allAccounts.first(where: { $0.id == id }) else { return }
        if let card {
            updateRule(for: card) {
                clearInvalidCategory(&$0)
                $0.accountId = account.id
                clearCategoryOutsideWorkspace(&$0, workspaceId: account.workspaceId)
            }
        } else {
            do {
                let selected = WalletRoutingDestination(workspaceId: account.workspaceId, accountId: account.id)
                try WalletRoutingStore.save(selected, defaults: defaults)
                destination = selected
                refreshDestination()
                refreshCards()
                refreshStatus()
            } catch {
                errorMessage = "Couldn't save the payment account. Please try again."
            }
        }
    }

    func useDefaultAccount(for card: String) {
        updateRule(for: card) {
            clearInvalidCategory(&$0)
            $0.accountId = nil
            clearCategoryOutsideWorkspace(&$0, workspaceId: destination?.workspaceId ?? suggestedAccount?.workspaceId)
        }
    }

    func prepareSetup() -> Bool {
        guard isLoaded else {
            errorMessage = "Wait for payment accounts to load, then try again."
            return false
        }
        if !hasDestination {
            guard destination == nil else {
                errorMessage = "Choose a new payment account before continuing. The previous account is no longer available."
                return false
            }
            guard let suggestedAccount else {
                errorMessage = "Add a Rolyn account before setting up automatic logging."
                return false
            }
            selectAccount(suggestedAccount.id)
        }
        return hasDestination
    }

    func markSetupStarted(for method: Method? = nil) {
        let handoffMethod = method ?? self.method
        defaults.set(true, forKey: Self.startedKey + handoffMethod.rawValue)
        defaults.set(true, forKey: Self.preparedKey + handoffMethod.rawValue)
        guard handoffMethod == self.method else { return }
        setupStarted = true
        refreshStatus()
    }

    func prepareCategories(for card: String) {
        let rule = rules[CardRuleStore.normalize(card)]
        let workspaceId = effectiveWorkspace(for: rule)
        categoryChoices = allCategories.filter { $0.workspaceId == nil || $0.workspaceId == workspaceId }
        let selectedCategory = validCategory(for: rule)
        selectedCategoryId = selectedCategory?.parentId ?? selectedCategory?.id
        selectedSubcategoryId = selectedCategory?.parentId == nil ? nil : selectedCategory?.id
    }

    func setCategory(_ categoryId: UUID, subcategoryId: UUID?, for card: String) {
        guard canEditCategory(for: card) else { return }
        let proposed = CardRule(categoryId: categoryId, subcategoryId: subcategoryId,
                                accountId: rules[CardRuleStore.normalize(card)]?.accountId)
        guard validCategory(for: proposed) != nil else {
            errorMessage = "Choose a category from this card's workspace."
            return
        }
        updateRule(for: card, checksCategoryLimit: true) {
            $0.categoryId = categoryId
            $0.subcategoryId = subcategoryId
        }
    }

    func useAutomaticCategory(for card: String) {
        guard canEditCategory(for: card) else { return }
        updateRule(for: card) {
            $0.categoryId = nil
            $0.subcategoryId = nil
        }
    }

    private func canEditCategory(for card: String) -> Bool {
        guard !conflictingCards.contains(CardRuleStore.normalize(card)) else {
            errorMessage = "Choose this card's account first to resolve its previous bindings."
            return false
        }
        return true
    }

    func requestNotifications() async {
        notificationsAuthorized = (try? await UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound])) ?? false
        notificationsDenied = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }

    func retryPendingPayments() async {
        await deps.retryPendingApplePayEntries(settings: settings, queueDefaults: defaults)
        await load()
    }

    private func clearCategoryOutsideWorkspace(_ rule: inout CardRule, workspaceId: UUID?) {
        guard let categoryId = rule.categoryId,
              let category = allCategories.first(where: { $0.id == categoryId }),
              let categoryWorkspace = category.workspaceId, categoryWorkspace != workspaceId else { return }
        rule.categoryId = nil
        rule.subcategoryId = nil
    }

    private func clearInvalidCategory(_ rule: inout CardRule) {
        guard validCategory(for: rule) == nil else { return }
        rule.categoryId = nil
        rule.subcategoryId = nil
    }

    private func updateRule(for card: String, checksCategoryLimit: Bool = false, _ mutate: (inout CardRule) -> Void) {
        let existing = rules[CardRuleStore.normalize(card)]
        var rule = existing ?? CardRule()
        mutate(&rule)
        let addsCategory = validCategory(for: existing) == nil && validCategory(for: rule) != nil
        let categoryRules = rules.values.filter { validCategory(for: $0) != nil }.count
        if checksCategoryLimit, addsCategory, !FreeTier.canAddCardRule(activeRules: categoryRules) {
            showsPaywall = true
            return
        }
        do {
            try CardRuleStore.setRule(rule, for: card, defaults: defaults)
            rules = try CardRuleStore.allRulesThrowing(defaults: defaults)
            conflictingCards = try CardRuleStore.conflictingCardsThrowing(defaults: defaults)
            refreshCards()
            refreshStatus()
        } catch {
            errorMessage = "Couldn't save this card's settings. Please try again."
        }
    }

    private func accountDetail(_ account: Account) -> String {
        let workspace = workspaces.first { $0.id == account.workspaceId }?.name ?? "Workspace"
        return "\(workspace) · \(account.currency.code)"
    }

    private func effectiveWorkspace(for rule: CardRule?) -> UUID? {
        rule?.accountId.flatMap { id in allAccounts.first { $0.id == id }?.workspaceId }
            ?? destination?.workspaceId ?? suggestedAccount?.workspaceId
    }

    private func validCategory(for rule: CardRule?) -> Category? {
        guard let rootId = rule?.categoryId,
              let root = allCategories.first(where: { $0.id == rootId }), root.parentId == nil,
              root.workspaceId == nil || root.workspaceId == effectiveWorkspace(for: rule),
              root.kind == .expense || root.kind == .both || root.isSystem else { return nil }
        guard let childId = rule?.subcategoryId else { return root }
        guard let child = allCategories.first(where: { $0.id == childId }), child.parentId == rootId,
              child.workspaceId == root.workspaceId, child.kind == .expense || child.kind == .both else { return nil }
        return child
    }

    private func refreshDestination() {
        destinationAccountId = destination?.accountId
        if let destination {
            if let id = destination.accountId,
               let account = allAccounts.first(where: { $0.id == id && $0.workspaceId == destination.workspaceId }) {
                hasDestination = true
                destinationName = account.name
                destinationDetail = accountDetail(account)
            } else if destination.accountId == nil,
                      let workspace = workspaces.first(where: { $0.id == destination.workspaceId }) {
                hasDestination = allAccounts.contains { $0.workspaceId == workspace.id }
                destinationName = "Match payment currency"
                destinationDetail = workspace.name
            } else {
                hasDestination = false
                destinationName = "Choose another account"
                destinationDetail = "The previous payment account is no longer available"
            }
        } else if let suggestedAccount {
            hasDestination = false
            destinationName = suggestedAccount.name
            destinationDetail = accountDetail(suggestedAccount) + " · Suggested"
        } else {
            hasDestination = false
            destinationName = "Add an account"
            destinationDetail = "A Rolyn account is needed to save payments"
        }
    }

    private func refreshCards() {
        cards = seenCards.map { card in
            let rule = rules[CardRuleStore.normalize(card)]
            let account = rule?.accountId.flatMap { id in allAccounts.first { $0.id == id } }
            let conflict = conflictingCards.contains(CardRuleStore.normalize(card))
            let missing = rule?.accountId != nil && account == nil
            let category = validCategory(for: rule)
            return CardRow(id: card,
                           accountName: conflict ? "Choose an account" : account?.name ?? (missing ? "Choose another account" : "Default payment account"),
                           accountDetail: conflict ? "Multiple previous bindings need your choice" : account.map(accountDetail) ?? (missing ? "Previous account unavailable" : destinationName),
                           categoryName: category?.name ?? "Automatic category", needsAccount: missing || conflict)
        }
    }

    private func refreshStatus() {
        let status = ApplePayAutomationStatus.load(source: method.source, defaults: defaults)
        hasPreparedShortcut = Self.preparedShortcutExists(for: method, defaults: defaults)
        hasSavedPayment = status?.hasSuccessfulPayment == true
        hasReceivedEvent = status != nil && status?.state != .noInput
        canRetryPendingPayments = pendingPaymentCount > 0 || status?.state == .queued || status?.state == .needsAccount
        issue = nil
        switch status?.state {
        case .needsAccount:
            issue = "A payment is waiting for a matching account. Check the card's account and currency, then retry."
        case .invalidAmount:
            issue = "The payment amount couldn't be read. Check the automation's Amount and Currency fields."
        case .noInput:
            issue = "No payment details arrived. Check the automation steps below."
        case .failed, .received:
            issue = "The last payment couldn't be saved. Open Rolyn and try again."
        case .queued:
            issue = "A payment is waiting to be saved. Tap Retry pending payments."
        default: break
        }
        if pendingPaymentCount > 0, issue == nil {
            issue = "\(pendingPaymentCount) pending payment\(pendingPaymentCount == 1 ? " is" : "s are") waiting to be saved. Check the account and currency, then retry."
        }
        if destination != nil, !hasDestination {
            issue = "Your payment account is no longer available. Choose another account below."
        } else if !conflictingCards.isEmpty {
            issue = "A card has different previous bindings. Choose its account below, then retry pending payments."
        } else if cards.contains(where: \.needsAccount) {
            issue = "A card's account is no longer available. Choose another account for that card below."
        }
        if issue != nil {
            statusTitle = "Check payment setup"
        } else if hasSavedPayment {
            statusTitle = "Payments are arriving"
        } else if hasReceivedEvent {
            statusTitle = "Waiting for the first payment"
        } else if setupStarted {
            statusTitle = "Finish setup in Shortcuts"
        } else {
            statusTitle = "Log payments automatically"
        }
        if let date = status?.lastSuccessDate {
            statusDetail = "Last payment saved \(date.formatted(.relative(presentation: .named)))."
        } else if status?.state == .skipped || status?.state == .notAPayment {
            statusDetail = "The automation sent an event. Waiting for a successful purchase."
        } else if status?.state == .duplicate {
            statusDetail = "This payment reached Rolyn and was already captured by the other automation."
        } else if hasReceivedEvent {
            statusDetail = "Payment details reached Rolyn. Complete any account or saving steps shown below."
        } else if setupStarted {
            statusDetail = "Complete the one-time activation in Shortcuts. Rolyn has not received payment details from this method yet."
        } else {
            statusDetail = "Choose an account, then enable logging in Shortcuts."
        }
    }

    private static func preparedShortcutExists(for method: Method, defaults: UserDefaults) -> Bool {
        if let prepared = defaults.object(forKey: preparedKey + method.rawValue) as? Bool { return prepared }
        // Only the legacy Wallet flag represented a prepared-file handoff.
        return method == .walletNotification && defaults.bool(forKey: startedKey + method.rawValue)
    }
}

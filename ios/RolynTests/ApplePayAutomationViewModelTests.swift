import XCTest
@testable import Rolyn

@MainActor
final class ApplePayAutomationViewModelTests: XCTestCase {
    func testViewingSetupDoesNotChangeExistingPaymentRouting() async throws {
        let defaults = try isolatedDefaults()
        let model = ApplePayAutomationViewModel(deps: AppDependencies(inMemory: true), defaults: defaults)
        await model.load()
        XCTAssertTrue(model.isLoaded)
        XCTAssertFalse(model.accounts.isEmpty)
        XCTAssertNil(WalletRoutingStore.load(defaults: defaults))
        XCTAssertFalse(model.hasDestination)
        XCTAssertTrue(model.prepareSetup())
        XCTAssertNotNil(WalletRoutingStore.load(defaults: defaults)?.accountId)
        XCTAssertTrue(model.hasDestination)
    }

    func testChosenPaymentAccountSurvivesHomeWorkspaceChangeAndRelaunch() async throws {
        let defaults = try isolatedDefaults()
        let deps = AppDependencies(inMemory: true)
        let settings = AppSettings.shared
        let previous = settings.selectedWorkspaceId
        defer { settings.selectedWorkspaceId = previous }
        let model = ApplePayAutomationViewModel(deps: deps, defaults: defaults)
        await model.load()
        let personal = try XCTUnwrap(model.accounts.first)
        model.selectAccount(personal.id)
        let workspace = Workspace(id: UUID(), name: "Business")
        try await deps.workspaces.save(workspace)
        try await deps.accounts.save(account(workspace: workspace.id, name: "Business card"))
        settings.selectedWorkspaceId = workspace.id
        let relaunched = ApplePayAutomationViewModel(deps: deps, defaults: defaults)
        await relaunched.load()
        XCTAssertEqual(relaunched.destinationAccountId, personal.id)
        XCTAssertEqual(WalletRoutingStore.load(defaults: defaults)?.workspaceId, personal.workspaceId)
        XCTAssertTrue(relaunched.accounts.contains { $0.id == personal.id })
        XCTAssertTrue(relaunched.accounts.contains { $0.name == "Business card" && $0.workspaceId == workspace.id })
    }

    func testShortcutHandoffRemainsUnconfirmedAfterRelaunchWithoutACapture() async throws {
        let defaults = try isolatedDefaults()
        let deps = AppDependencies(inMemory: true)
        for method in ApplePayAutomationViewModel.Method.allCases {
            let model = ApplePayAutomationViewModel(deps: deps, defaults: defaults,
                                                   supportsWalletNotifications: true)
            await model.load()
            model.selectMethod(method)
            XCTAssertTrue(model.prepareSetup())
            model.markSetupStarted()

            let relaunched = ApplePayAutomationViewModel(deps: deps, defaults: defaults,
                                                        supportsWalletNotifications: true)
            await relaunched.load()
            XCTAssertEqual(relaunched.method, method)
            XCTAssertTrue(relaunched.setupStarted)
            XCTAssertTrue(relaunched.hasPreparedShortcut)
            XCTAssertTrue(relaunched.hasDestination)
            XCTAssertNil(ApplePayAutomationStatus.load(source: method.source, defaults: defaults))
            XCTAssertFalse(relaunched.hasSavedPayment)
            XCTAssertFalse(relaunched.hasReceivedEvent)
            XCTAssertEqual(relaunched.statusTitle, "Finish setup in Shortcuts",
                           "Sending a file or opening Shortcuts cannot confirm an enabled automation")
        }
    }

    func testLateWalletHandoffCannotMarkTheSelectedCardTapMethodAsStarted() async throws {
        let defaults = try isolatedDefaults()
        let deps = AppDependencies(inMemory: true)
        let model = ApplePayAutomationViewModel(deps: deps, defaults: defaults,
                                               supportsWalletNotifications: true)
        await model.load()
        XCTAssertTrue(model.prepareSetup())
        model.selectMethod(.cardTap)
        model.markSetupStarted(for: .walletNotification)
        XCTAssertFalse(model.setupStarted)
        XCTAssertFalse(model.hasPreparedShortcut)
        XCTAssertFalse(model.hasReceivedEvent)

        let relaunched = ApplePayAutomationViewModel(deps: deps, defaults: defaults,
                                                    supportsWalletNotifications: true)
        await relaunched.load()
        XCTAssertEqual(relaunched.method, .cardTap)
        XCTAssertFalse(relaunched.setupStarted)
        XCTAssertFalse(relaunched.hasPreparedShortcut)
        relaunched.selectMethod(.walletNotification)
        XCTAssertTrue(relaunched.setupStarted)
        XCTAssertTrue(relaunched.hasPreparedShortcut)
        XCTAssertEqual(relaunched.statusTitle, "Finish setup in Shortcuts")
        relaunched.selectMethod(.cardTap)
        XCTAssertFalse(relaunched.setupStarted)
        XCTAssertFalse(relaunched.hasPreparedShortcut)
    }

    func testLegacyCardTapStartAndSavedPaymentsDoNotImplyAPreparedShortcut() async throws {
        let defaults = try isolatedDefaults()
        defaults.set(ApplePayAutomationViewModel.Method.cardTap.rawValue, forKey: "applepay.setup.method.v1")
        defaults.set(true, forKey: "applepay.setup.started.v1.cardTap")
        let deps = AppDependencies(inMemory: true)
        let model = ApplePayAutomationViewModel(deps: deps, defaults: defaults,
                                               supportsWalletNotifications: true)
        await model.load()
        XCTAssertTrue(model.setupStarted)
        XCTAssertFalse(model.hasPreparedShortcut)
        ApplePayAutomationStatus.record(.saved, source: .transaction, defaults: defaults)
        await model.load()
        XCTAssertTrue(model.hasSavedPayment)
        XCTAssertFalse(model.hasPreparedShortcut)

        let relaunched = ApplePayAutomationViewModel(deps: deps, defaults: defaults,
                                                    supportsWalletNotifications: true)
        await relaunched.load()
        XCTAssertTrue(relaunched.hasSavedPayment)
        XCTAssertFalse(relaunched.hasPreparedShortcut,
                       "A working custom automation does not establish a shortcut with Rolyn's prepared name")
        relaunched.markSetupStarted(for: .cardTap)
        XCTAssertTrue(relaunched.hasPreparedShortcut)
        let upgraded = ApplePayAutomationViewModel(deps: deps, defaults: defaults,
                                                  supportsWalletNotifications: true)
        await upgraded.load()
        XCTAssertTrue(upgraded.hasPreparedShortcut)
    }

    func testLegacyWalletFileHandoffRemainsPreparedAfterUpgrade() async throws {
        let defaults = try isolatedDefaults()
        defaults.set(ApplePayAutomationViewModel.Method.walletNotification.rawValue, forKey: "applepay.setup.method.v1")
        defaults.set(true, forKey: "applepay.setup.started.v1.walletNotification")
        let model = ApplePayAutomationViewModel(deps: AppDependencies(inMemory: true), defaults: defaults,
                                               supportsWalletNotifications: true)
        await model.load()
        XCTAssertTrue(model.setupStarted)
        XCTAssertTrue(model.hasPreparedShortcut)
        XCTAssertFalse(model.hasReceivedEvent)
        XCTAssertEqual(model.statusTitle, "Finish setup in Shortcuts")
        model.selectMethod(.cardTap)
        XCTAssertFalse(model.hasPreparedShortcut)
        model.selectMethod(.walletNotification)
        XCTAssertTrue(model.hasPreparedShortcut)
    }

    func testSetupWaitsForAnEventFromItsOwnCaptureMethod() async throws {
        let defaults = try isolatedDefaults()
        let model = ApplePayAutomationViewModel(deps: AppDependencies(inMemory: true), defaults: defaults,
                                               supportsWalletNotifications: true)
        await model.load()
        XCTAssertTrue(model.prepareSetup())
        model.markSetupStarted()
        XCTAssertFalse(model.hasSavedPayment)
        XCTAssertEqual(model.statusTitle, "Finish setup in Shortcuts")
        ApplePayAutomationStatus.record(.saved, source: .transaction, defaults: defaults)
        await model.load()
        XCTAssertFalse(model.hasSavedPayment)
        XCTAssertFalse(model.hasReceivedEvent)
        XCTAssertEqual(model.statusTitle, "Finish setup in Shortcuts")
        model.selectMethod(.cardTap)
        XCTAssertTrue(model.hasSavedPayment)
        XCTAssertEqual(model.statusTitle, "Payments are arriving")
        model.selectMethod(.walletNotification)
        XCTAssertFalse(model.hasSavedPayment)
        ApplePayAutomationStatus.record(.notAPayment, source: .walletNotification, defaults: defaults)
        await model.load()
        XCTAssertFalse(model.hasSavedPayment)
        XCTAssertTrue(model.hasReceivedEvent)
        XCTAssertEqual(model.statusTitle, "Waiting for the first payment")
        XCTAssertTrue(model.statusDetail.contains("Waiting for a successful purchase"))
    }

    func testActualWalletIntentConfirmsSetupOnlyAfterSavingItsPayment() async throws {
        let defaults = try isolatedDefaults()
        let deps = AppDependencies(inMemory: true)
        let store = try await deps.bootstrap()
        let model = ApplePayAutomationViewModel(deps: deps, defaults: defaults,
                                               supportsWalletNotifications: true)
        await model.load()
        XCTAssertTrue(model.prepareSetup())
        model.markSetupStarted()
        let destination = try XCTUnwrap(WalletRoutingStore.load(defaults: defaults))
        let service = ApplePayIntentService(
            requestReview: { _ in },
            preferencesProvider: {
                ApplePayRoutingPreferences(workspaceId: destination.workspaceId,
                                           selectedAccountId: destination.accountId,
                                           walletDestination: destination)
            },
            cardRuleProvider: { _ in nil },
            notifier: SilentNotifier(), pendingQueue: RejectingQueue(),
            captures: ApplePayCaptureLedger(defaults: defaults), guesser: .off, storeFactory: { store }
        )
        let tap = LogExpenseIntent()
        tap.amount = 5
        tap.currency = "PLN"
        tap.merchant = "Card tap purchase"
        try await tap.logPurchase(using: service, defaults: defaults)
        await model.load()
        XCTAssertFalse(model.hasSavedPayment)
        XCTAssertFalse(model.hasReceivedEvent)
        XCTAssertEqual(model.statusTitle, "Finish setup in Shortcuts")
        model.selectMethod(.cardTap)
        XCTAssertTrue(model.hasSavedPayment)
        model.selectMethod(.walletNotification)

        let wallet = LogWalletNotificationIntent()
        do {
            try await wallet.logPayment(using: service, defaults: defaults, phrases: .english,
                                        currencies: WalletCurrencyResolver(locales: [Locale(identifier: "en_PL")]))
            XCTFail("A callback without notification fields cannot confirm payment capture")
        } catch {
            XCTAssertEqual(error as? LogWalletNotificationIntent.SetupError, .noNotification)
        }
        await model.load()
        XCTAssertFalse(model.hasReceivedEvent)
        XCTAssertFalse(model.hasSavedPayment)
        XCTAssertEqual(model.statusTitle, "Check payment setup")
        wallet.amount = "Your card is ready for Apple Pay."
        try await wallet.logPayment(using: service, defaults: defaults, phrases: .english,
                                    currencies: WalletCurrencyResolver(locales: [Locale(identifier: "en_PL")]))
        await model.load()
        XCTAssertFalse(model.hasSavedPayment)
        XCTAssertTrue(model.hasReceivedEvent)
        XCTAssertEqual(model.statusTitle, "Waiting for the first payment")
        let beforePurchase = try await store.recent(limit: 10)
        XCTAssertEqual(beforePurchase.count, 1)

        wallet.amount = "12,34 PLN Purchase"
        wallet.merchant = "Wallet purchase"
        try await wallet.logPayment(using: service, defaults: defaults, phrases: .english,
                                    currencies: WalletCurrencyResolver(locales: [Locale(identifier: "en_PL")]))
        await model.load()
        XCTAssertTrue(model.hasSavedPayment)
        XCTAssertTrue(model.hasReceivedEvent)
        XCTAssertEqual(model.statusTitle, "Payments are arriving")
        let saved = try await store.recent(limit: 10)
        XCTAssertEqual(saved.count, 2)
        let purchase = try XCTUnwrap(saved.first { $0.comment == "Wallet purchase" })
        XCTAssertEqual(purchase.money.amountMinor, 1_234)
        XCTAssertEqual(purchase.accountId, destination.accountId)
        XCTAssertEqual(model.lastNotification?.result, "Saved 12.34 PLN at Wallet purchase.")
    }

    func testLegacyOSOffersOnlyCardTapEvenIfNotificationMethodWasStored() throws {
        let defaults = try isolatedDefaults()
        let recent = ApplePayAutomationViewModel(deps: AppDependencies(inMemory: true), defaults: defaults,
                                                supportsWalletNotifications: true)
        recent.selectMethod(.walletNotification)
        let legacy = ApplePayAutomationViewModel(deps: AppDependencies(inMemory: true), defaults: defaults,
                                                supportsWalletNotifications: false)
        XCTAssertEqual(legacy.method, .cardTap)
        legacy.selectMethod(.walletNotification)
        XCTAssertEqual(legacy.method, .cardTap)
    }

    func testSeenCardsCanBeLinkedWithoutCategorySubscriptionLimit() async throws {
        let defaults = try isolatedDefaults()
        let originalPro = FreeTier.isPro
        FreeTier.isPro = { false }
        defer { FreeTier.isPro = originalPro }
        let deps = AppDependencies(inMemory: true)
        try await deps.bootstrap()
        let categories = try await deps.categories.all()
        let category = try XCTUnwrap(categories.first { $0.kind == .expense && !$0.isSystem && $0.parentId == nil })
        let model = ApplePayAutomationViewModel(deps: deps, defaults: defaults)
        for index in 0..<FreeTier.cardRules {
            try CardRuleStore.setRule(CardRule(categoryId: category.id), for: "Card \(index)", defaults: defaults)
        }
        CardRuleStore.recordSeen("New card", defaults: defaults)
        await model.load()
        let selected = try XCTUnwrap(model.accounts.first)
        model.selectAccount(selected.id, for: "New card")
        XCTAssertFalse(model.showsPaywall)
        XCTAssertEqual(CardRuleStore.rule(for: "New card", defaults: defaults)?.accountId, selected.id)
        XCTAssertEqual(model.cards.first?.accountName, selected.name)
        model.useDefaultAccount(for: "New card")
        XCTAssertNil(CardRuleStore.rule(for: "New card", defaults: defaults)?.accountId)
        XCTAssertEqual(model.cards.first?.accountName, "Default payment account")
    }

    func testCardCategoryPickerUsesTheLinkedAccountsWorkspace() async throws {
        let defaults = try isolatedDefaults()
        let deps = AppDependencies(inMemory: true)
        try await deps.bootstrap()
        let workspace = Workspace(id: UUID(), name: "Business")
        try await deps.workspaces.save(workspace)
        let business = account(workspace: workspace.id, name: "Business card")
        try await deps.accounts.save(business)
        let category = Category(id: UUID(), workspaceId: workspace.id, name: "Business meals", icon: "fork.knife",
                                colorHex: 0x2FA84C)
        try await deps.categories.save(category)
        try CardRuleStore.setRule(CardRule(accountId: business.id), for: "Visa", defaults: defaults)
        CardRuleStore.recordSeen("Visa", defaults: defaults)
        let model = ApplePayAutomationViewModel(deps: deps, defaults: defaults)
        await model.load()
        model.prepareCategories(for: "Visa")
        XCTAssertTrue(model.categoryChoices.contains { $0.id == category.id })
        XCTAssertFalse(model.categoryChoices.contains { $0.workspaceId == Workspace.defaultId })
        XCTAssertTrue(model.cards.first?.accountDetail.contains("Business") == true)
    }

    func testMissingDefaultAndCardAccountsAreVisibleRatherThanPretendingToBeReady() async throws {
        let defaults = try isolatedDefaults()
        let missing = UUID()
        try WalletRoutingStore.save(WalletRoutingDestination(workspaceId: Workspace.defaultId, accountId: missing),
                                    defaults: defaults)
        try CardRuleStore.setRule(CardRule(accountId: missing), for: "Visa", defaults: defaults)
        CardRuleStore.recordSeen("Visa", defaults: defaults)
        let model = ApplePayAutomationViewModel(deps: AppDependencies(inMemory: true), defaults: defaults)
        await model.load()
        XCTAssertFalse(model.hasDestination)
        XCTAssertEqual(model.destinationName, "Choose another account")
        XCTAssertEqual(model.cards.first?.needsAccount, true)
        XCTAssertFalse(model.prepareSetup())
        XCTAssertEqual(WalletRoutingStore.load(defaults: defaults)?.accountId, missing)
        XCTAssertEqual(model.statusTitle, "Check payment setup")
    }

    func testRepairingACardAccountClearsItsWarningImmediately() async throws {
        let defaults = try isolatedDefaults()
        try CardRuleStore.setRule(CardRule(accountId: UUID()), for: "Visa", defaults: defaults)
        CardRuleStore.recordSeen("Visa", defaults: defaults)
        let model = ApplePayAutomationViewModel(deps: AppDependencies(inMemory: true), defaults: defaults)
        await model.load()
        XCTAssertNotNil(model.issue)
        let account = try XCTUnwrap(model.accounts.first)
        model.selectAccount(account.id, for: "Visa")
        XCTAssertNil(model.issue)
        XCTAssertEqual(model.cards.first?.needsAccount, false)
    }

    func testConflictingLegacyAliasesRemainVisibleAndCanBeRepaired() async throws {
        let defaults = try isolatedDefaults()
        let first = "Visa •••• 1234"
        let second = "VISA ending in 1234"
        try SecureStorage.setEncryptedThrowing([
            first: CardRule(accountId: UUID()), second: CardRule(accountId: UUID())
        ], forKey: "applepay.cardRules.v1", defaults: defaults)
        let model = ApplePayAutomationViewModel(deps: AppDependencies(inMemory: true), defaults: defaults)
        await model.load()
        XCTAssertTrue(model.isLoaded)
        XCTAssertNil(model.errorMessage)
        let card = try XCTUnwrap(model.cards.first)
        XCTAssertTrue(card.needsAccount)
        XCTAssertNotNil(model.issue)
        model.useAutomaticCategory(for: card.id)
        XCTAssertNotNil(model.errorMessage)
        XCTAssertThrowsError(try CardRuleStore.ruleThrowing(for: first, defaults: defaults))
        model.errorMessage = nil
        let account = try XCTUnwrap(model.accounts.first)
        model.selectAccount(account.id, for: card.id)
        XCTAssertNil(model.errorMessage)
        XCTAssertNil(model.issue)
        XCTAssertFalse(try XCTUnwrap(model.cards.first).needsAccount)
        XCTAssertEqual(try CardRuleStore.ruleThrowing(for: second, defaults: defaults)?.accountId, account.id)
    }

    func testPaymentDestinationWithMismatchedWorkspaceRequiresExplicitSelection() async throws {
        let defaults = try isolatedDefaults()
        let deps = AppDependencies(inMemory: true)
        let model = ApplePayAutomationViewModel(deps: deps, defaults: defaults)
        await model.load()
        let selected = try XCTUnwrap(model.accounts.first)
        model.selectAccount(selected.id)
        let business = Workspace(id: UUID(), name: "Business")
        try await deps.workspaces.save(business)
        try WalletRoutingStore.save(WalletRoutingDestination(workspaceId: business.id, accountId: selected.id),
                                    defaults: defaults)
        await model.load()
        XCTAssertFalse(model.hasDestination)
        XCTAssertNotNil(model.issue)
        XCTAssertFalse(model.prepareSetup())
        model.selectAccount(selected.id)
        XCTAssertTrue(model.hasDestination)
        XCTAssertEqual(WalletRoutingStore.load(defaults: defaults)?.workspaceId, selected.workspaceId)
    }

    func testPartialDrainKeepsPendingPaymentsVisibleAndRetryRepairsTheirAccount() async throws {
        let defaults = try isolatedDefaults()
        let deps = AppDependencies(inMemory: true)
        try await deps.bootstrap()
        let allAccounts = try await deps.accounts.all()
        let local = try XCTUnwrap(allAccounts.first { $0.currency == .pln })
        let dollar = Account(id: UUID(), workspaceId: local.workspaceId, name: "Dollar card", iconAsset: "creditcard.fill",
                             currency: .usd, initialBalance: Money(amountMinor: 0, currency: .usd), sortOrder: 1)
        try await deps.accounts.save(dollar)
        let routing = ApplePayRoutingSnapshot(
            preferences: ApplePayRoutingPreferences(workspaceId: local.workspaceId, selectedAccountId: local.id),
            cardRule: CardRule(accountId: local.id)
        )
        try PendingApplePayQueue.append(amount: 12, currencyCode: "PLN", merchant: "Coffee", card: "Local card",
                                       date: Date(), routing: routing, source: .walletNotification, defaults: defaults)
        try PendingApplePayQueue.append(amount: 20, currencyCode: "USD", merchant: "Books", card: "Dollar card",
                                       date: Date(), routing: routing, source: .walletNotification, defaults: defaults)
        await deps.drainPendingApplePayEntries(queueDefaults: defaults)
        XCTAssertEqual(try PendingApplePayQueue.load(defaults: defaults).count, 1)
        XCTAssertEqual(ApplePayAutomationStatus.load(source: .walletNotification, defaults: defaults)?.state, .saved)
        let model = ApplePayAutomationViewModel(deps: deps, defaults: defaults, supportsWalletNotifications: true)
        await model.load()
        XCTAssertTrue(model.hasSavedPayment)
        XCTAssertTrue(model.canRetryPendingPayments)
        XCTAssertNotNil(model.issue)
        model.selectAccount(dollar.id, for: "Dollar card")
        await model.retryPendingPayments()
        XCTAssertTrue(try PendingApplePayQueue.load(defaults: defaults).isEmpty)
        XCTAssertNil(model.issue)
        XCTAssertFalse(model.canRetryPendingPayments)
        let dollarTransactions = try await deps.transactions.recent(limit: 10, accountIds: [dollar.id])
        XCTAssertEqual(dollarTransactions.count, 1)
        XCTAssertEqual(dollarTransactions.first?.money.amountMinor, 2000)
    }

    func testReplacingAStalePresetDoesNotBypassTheCategoryLimit() async throws {
        let defaults = try isolatedDefaults()
        let previousPro = FreeTier.isPro
        FreeTier.isPro = { false }
        defer { FreeTier.isPro = previousPro }
        let deps = AppDependencies(inMemory: true)
        try await deps.bootstrap()
        let categories = try await deps.categories.all()
        let category = try XCTUnwrap(categories.first { $0.kind == .expense && !$0.isSystem && $0.parentId == nil })
        for index in 0..<FreeTier.cardRules {
            try CardRuleStore.setRule(CardRule(categoryId: category.id), for: "Card \(index)", defaults: defaults)
        }
        let stale = UUID()
        try CardRuleStore.setRule(CardRule(categoryId: stale), for: "Stale card", defaults: defaults)
        let model = ApplePayAutomationViewModel(deps: deps, defaults: defaults)
        await model.load()
        model.setCategory(category.id, subcategoryId: nil, for: "Stale card")
        XCTAssertTrue(model.showsPaywall)
        XCTAssertEqual(CardRuleStore.rule(for: "Stale card", defaults: defaults)?.categoryId, stale)
    }

    private func account(workspace: UUID, name: String) -> Account {
        Account(id: UUID(), workspaceId: workspace, name: name, iconAsset: "creditcard.fill",
                currency: .pln, initialBalance: Money(amountMinor: 0, currency: .pln), sortOrder: 0)
    }

    private final class SilentNotifier: ApplePayNotificationSending {
        func expenseSaved(amountText: String, detail: String, transactionId: UUID) async {}
        func expenseQueued(amount: Decimal, currencyCode: String, merchant: String) async {}
    }

    private final class RejectingQueue: ApplePayPendingQueueing {
        func enqueue(amount: Decimal, currencyCode: String, merchant: String, card: String, date: Date) throws {
            XCTFail("The compatible in-memory account should save the captured payment")
            throw CocoaError(.fileWriteUnknown)
        }
    }

    private func isolatedDefaults() throws -> UserDefaults {
        let suite = "ApplePayAutomationViewModelTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }
}

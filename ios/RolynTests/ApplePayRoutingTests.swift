import XCTest
import SwiftData
@testable import Rolyn

@MainActor
final class ApplePayRoutingTests: XCTestCase {
    private func account(workspace: UUID = Workspace.defaultId, currency: Currency = .pln) -> Account {
        Account(id: UUID(), workspaceId: workspace, name: "Card", iconAsset: "creditcard.fill",
                currency: currency, initialBalance: .zero(currency), sortOrder: 0, isMain: true)
    }

    private func isolatedDefaults() throws -> UserDefaults {
        let suite = "ApplePayRoutingTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    func testExplicitCardBindingUsesItsAccountWorkspaceInsteadOfHomeSelection() {
        let personal = account()
        let business = account(workspace: UUID())
        let routing = ApplePayRoutingSnapshot(
            preferences: ApplePayRoutingPreferences(workspaceId: business.workspaceId, selectedAccountId: business.id),
            cardRule: CardRule(accountId: personal.id)
        )
        let selected = ApplePayLogger.resolveAccount(currencyCode: "PLN", accounts: [business, personal], routing: routing)
        XCTAssertEqual(selected?.account.id, personal.id)
        XCTAssertEqual(selected?.account.workspaceId, personal.workspaceId)
    }

    func testDeletedOrIncompatibleExplicitCardBindingDoesNotFallBackToAnotherAccount() {
        let pln = account()
        let usd = account(currency: .usd)
        for id in [UUID(), usd.id] {
            let routing = ApplePayRoutingSnapshot(
                preferences: ApplePayRoutingPreferences(workspaceId: pln.workspaceId, selectedAccountId: pln.id),
                cardRule: CardRule(accountId: id)
            )
            XCTAssertNil(ApplePayLogger.resolveAccount(currencyCode: "PLN", accounts: [pln, usd], routing: routing))
        }
    }

    func testWalletDestinationIgnoresHomeAndFindsMatchingCurrencyInItsOwnWorkspace() {
        let personal = account()
        let dollars = account(currency: .usd)
        let business = account(workspace: UUID())
        let routing = ApplePayRoutingSnapshot(
            preferences: ApplePayRoutingPreferences(
                workspaceId: business.workspaceId, selectedAccountId: business.id,
                walletDestination: WalletRoutingDestination(workspaceId: personal.workspaceId, accountId: dollars.id)
            ), cardRule: nil
        )
        let selected = ApplePayLogger.resolveAccount(currencyCode: "PLN", accounts: [business, dollars, personal], routing: routing)
        XCTAssertEqual(selected?.account.id, personal.id)
    }

    func testDeletedPreferredWalletAccountDoesNotFallBackToAnotherAccount() {
        let personal = account()
        let routing = ApplePayRoutingSnapshot(
            preferences: ApplePayRoutingPreferences(
                workspaceId: personal.workspaceId, selectedAccountId: personal.id,
                walletDestination: WalletRoutingDestination(workspaceId: personal.workspaceId, accountId: UUID())
            ), cardRule: nil
        )
        XCTAssertNil(ApplePayLogger.resolveAccount(currencyCode: "PLN", accounts: [personal], routing: routing))
    }

    func testWalletDestinationRoundTripsAndCanBeRemoved() throws {
        let defaults = try isolatedDefaults()
        let destination = WalletRoutingDestination(workspaceId: UUID(), accountId: UUID())
        try WalletRoutingStore.save(destination, defaults: defaults)
        XCTAssertEqual(WalletRoutingStore.load(defaults: defaults), destination)
        try WalletRoutingStore.save(nil, defaults: defaults)
        XCTAssertNil(WalletRoutingStore.load(defaults: defaults))
    }

    func testCriticalReadsReportUnreadableRoutingInsteadOfTreatingItAsUnset() throws {
        let defaults = try isolatedDefaults()
        defaults.set(Data([1, 2, 3]), forKey: "applepay.walletDestination.v1")
        defaults.set(Data([1, 2, 3]), forKey: "applepay.cardRules.v1")
        XCTAssertThrowsError(try WalletRoutingStore.loadThrowing(defaults: defaults))
        XCTAssertThrowsError(try CardRuleStore.allRulesThrowing(defaults: defaults))
        XCTAssertThrowsError(try CardRuleStore.conflictingCardsThrowing(defaults: defaults))
        XCTAssertThrowsError(try CardRuleStore.ruleThrowing(for: "Visa", defaults: defaults))
    }

    func testCardRuleUpdateDoesNotOverwriteUnreadableExistingRules() throws {
        let defaults = try isolatedDefaults()
        let damaged = Data([0x01, 0x02, 0x03])
        defaults.set(damaged, forKey: "applepay.cardRules.v1")
        XCTAssertThrowsError(try CardRuleStore.setRule(CardRule(accountId: UUID()), for: "Visa", defaults: defaults))
        XCTAssertEqual(defaults.data(forKey: "applepay.cardRules.v1"), damaged)
    }

    func testLegacyMaskedCardBindingMatchesWalletFormattedTitleWithoutRewritingIt() throws {
        let defaults = try isolatedDefaults()
        let rule = CardRule(accountId: UUID())
        try SecureStorage.setEncryptedThrowing(["visa••1234": rule], forKey: "applepay.cardRules.v1", defaults: defaults)
        let original = try XCTUnwrap(defaults.data(forKey: "applepay.cardRules.v1"))

        XCTAssertEqual(try CardRuleStore.ruleThrowing(for: " VISA ending in 1234 ", defaults: defaults), rule)
        XCTAssertNil(try CardRuleStore.ruleThrowing(for: "Mastercard ending in 1234", defaults: defaults))
        XCTAssertNil(try CardRuleStore.ruleThrowing(for: "Visa ending in 5678", defaults: defaults))
        XCTAssertEqual(defaults.data(forKey: "applepay.cardRules.v1"), original)
    }

    func testConflictingLegacyCardAliasesOnlyBlockThatCardAndLeaveOtherRulesReadable() throws {
        let defaults = try isolatedDefaults()
        let unrelated = CardRule(accountId: UUID())
        let aliases = [
            "visa••1234": CardRule(accountId: UUID()),
            "visa ending in 1234": CardRule(accountId: UUID()),
            "mastercard••5678": unrelated
        ]
        try SecureStorage.setEncryptedThrowing(aliases, forKey: "applepay.cardRules.v1", defaults: defaults)
        let original = try XCTUnwrap(defaults.data(forKey: "applepay.cardRules.v1"))

        XCTAssertEqual(try CardRuleStore.allRulesThrowing(defaults: defaults), ["mastercard 5678": unrelated])
        XCTAssertEqual(try CardRuleStore.conflictingCardsThrowing(defaults: defaults), ["visa 1234"])
        XCTAssertThrowsError(try CardRuleStore.ruleThrowing(for: "Visa 1234", defaults: defaults))
        XCTAssertEqual(try CardRuleStore.ruleThrowing(for: "MASTERCARD ending in 5678", defaults: defaults), unrelated)
        XCTAssertNil(try CardRuleStore.ruleThrowing(for: "Amex 9012", defaults: defaults))
        XCTAssertEqual(defaults.data(forKey: "applepay.cardRules.v1"), original)
    }

    func testChoosingAccountResolvesOnlyThatCardsAliasesAndPreservesOtherConflicts() throws {
        let defaults = try isolatedDefaults()
        let unrelated = CardRule(accountId: UUID())
        let firstAmex = CardRule(accountId: UUID())
        let secondAmex = CardRule(accountId: UUID())
        try SecureStorage.setEncryptedThrowing([
            "visa••1234": CardRule(accountId: UUID()),
            "visa ending in 1234": CardRule(accountId: UUID()),
            "amex••9012": firstAmex,
            "amex ending in 9012": secondAmex,
            "mastercard••5678": unrelated
        ], forKey: "applepay.cardRules.v1", defaults: defaults)
        let selected = CardRule(accountId: UUID())

        try CardRuleStore.setRule(selected, for: "VISA ending in 1234", defaults: defaults)

        XCTAssertEqual(try CardRuleStore.ruleThrowing(for: "Visa••1234", defaults: defaults), selected)
        XCTAssertEqual(try CardRuleStore.conflictingCardsThrowing(defaults: defaults), ["amex 9012"])
        XCTAssertEqual(try CardRuleStore.ruleThrowing(for: "Mastercard 5678", defaults: defaults), unrelated)
        let stored = try XCTUnwrap(SecureStorage.getEncryptedThrowing(
            [String: CardRule].self, forKey: "applepay.cardRules.v1", defaults: defaults
        ))
        XCTAssertEqual(stored.count, 4)
        XCTAssertEqual(stored["visa 1234"], selected)
        XCTAssertNil(stored["visa••1234"])
        XCTAssertNil(stored["visa ending in 1234"])
        XCTAssertEqual(stored["amex••9012"], firstAmex)
        XCTAssertEqual(stored["amex ending in 9012"], secondAmex)
    }

    func testChoosingDefaultAccountRemovesAllConflictingAliasesForThatCard() throws {
        let defaults = try isolatedDefaults()
        let unrelated = CardRule(accountId: UUID())
        try SecureStorage.setEncryptedThrowing([
            "visa••1234": CardRule(accountId: UUID()),
            "visa ending in 1234": CardRule(accountId: UUID()),
            "mastercard••5678": unrelated
        ], forKey: "applepay.cardRules.v1", defaults: defaults)

        try CardRuleStore.setRule(nil, for: "Visa 1234", defaults: defaults)

        XCTAssertNil(try CardRuleStore.ruleThrowing(for: "Visa••1234", defaults: defaults))
        XCTAssertTrue(try CardRuleStore.conflictingCardsThrowing(defaults: defaults).isEmpty)
        XCTAssertEqual(try CardRuleStore.allRulesThrowing(defaults: defaults), ["mastercard 5678": unrelated])
    }

    func testQueueAcknowledgementPreservesPurchasesAddedAfterDrainSnapshot() throws {
        let defaults = try isolatedDefaults()
        let routing = ApplePayRoutingSnapshot(
            preferences: ApplePayRoutingPreferences(workspaceId: Workspace.defaultId, selectedAccountId: nil), cardRule: nil
        )
        try PendingApplePayQueue.append(amount: 10, currencyCode: "PLN", merchant: "First", card: "Visa",
                                        date: .now, routing: routing, source: .transaction, defaults: defaults)
        let snapshot = try PendingApplePayQueue.load(defaults: defaults)
        try PendingApplePayQueue.append(amount: 20, currencyCode: "PLN", merchant: "Second", card: "Visa",
                                        date: .now, routing: routing, source: .transaction, defaults: defaults)
        try PendingApplePayQueue.acknowledge(ids: Set(snapshot.compactMap(\.id)), defaults: defaults)
        XCTAssertEqual(try PendingApplePayQueue.load(defaults: defaults).map(\.merchant), ["Second"])
    }

    func testServiceQueuesTheRoutingCapturedBeforeStoreWorkChangesPreferences() async throws {
        let defaults = try isolatedDefaults()
        let originalWorkspace = UUID()
        var preferences = ApplePayRoutingPreferences(workspaceId: originalWorkspace, selectedAccountId: UUID())
        let queue = RoutingQueueSpy()
        let service = ApplePayIntentService(
            requestReview: { _ in }, preferencesProvider: { preferences },
            notifier: SilentNotifier(), pendingQueue: queue,
            captures: ApplePayCaptureLedger(defaults: defaults), guesser: .off,
            storeFactory: {
                preferences = ApplePayRoutingPreferences(workspaceId: UUID(), selectedAccountId: UUID())
                throw CocoaError(.fileReadNoPermission)
            }
        )
        let outcome = try await service.log(amount: 10, currencyCode: "PLN", merchant: "Shop", card: "")
        XCTAssertEqual(outcome, .queued)
        XCTAssertEqual(queue.routing?.preferences.workspaceId, originalWorkspace)
        XCTAssertNotEqual(queue.routing?.preferences.workspaceId, preferences.workspaceId)
    }

    func testServiceQueuesUnreadableRoutingWithoutOpeningStoreOrUsingHomeFallback() async throws {
        let defaults = try isolatedDefaults()
        let queue = RoutingQueueSpy()
        let service = ApplePayIntentService(
            requestReview: { _ in },
            preferencesProvider: {
                var preferences = ApplePayRoutingPreferences(workspaceId: Workspace.defaultId, selectedAccountId: nil)
                preferences.walletDestinationLookupPending = true
                return preferences
            }, cardRuleProvider: { _ in throw CocoaError(.fileReadCorruptFile) },
            notifier: SilentNotifier(), pendingQueue: queue,
            captures: ApplePayCaptureLedger(defaults: defaults), guesser: .off,
            storeFactory: {
                XCTFail("Unavailable routing must be queued before trying a fallback account")
                throw CocoaError(.fileReadUnknown)
            }
        )

        let outcome = try await service.log(amount: 10, currencyCode: "PLN", merchant: "Shop", card: "Visa")
        XCTAssertEqual(outcome, .queued)
        XCTAssertEqual(queue.routing?.cardRuleLookupPending, true)
        XCTAssertEqual(queue.routing?.preferences.walletDestinationLookupPending, true)
    }

    func testServiceSavesUnrelatedCardButQueuesAmbiguousCardWithoutFallback() async throws {
        let defaults = try isolatedDefaults()
        let store = RolynStore(modelContainer: try DataStack.makeContainer(inMemory: true))
        try await store.seedIfNeeded()
        let accounts: [Account] = try await store.all(workspaceId: Workspace.defaultId)
        let destination = try XCTUnwrap(accounts.first)
        try SecureStorage.setEncryptedThrowing([
            "visa••1234": CardRule(accountId: destination.id),
            "visa ending in 1234": CardRule(accountId: UUID()),
            "mastercard••5678": CardRule(accountId: destination.id)
        ], forKey: "applepay.cardRules.v1", defaults: defaults)
        let queue = RoutingQueueSpy()
        let service = ApplePayIntentService(
            requestReview: { _ in },
            preferencesProvider: {
                ApplePayRoutingPreferences(workspaceId: destination.workspaceId, selectedAccountId: destination.id)
            }, cardRuleProvider: { try CardRuleStore.ruleThrowing(for: $0, defaults: defaults) },
            notifier: SilentNotifier(), pendingQueue: queue,
            captures: ApplePayCaptureLedger(defaults: defaults), guesser: .off, storeFactory: { store }
        )

        let unrelatedOutcome = try await service.log(amount: 10, currencyCode: "PLN", merchant: "Unrelated purchase",
                                                     card: "Mastercard ending in 5678")
        XCTAssertEqual(unrelatedOutcome, .saved)
        XCTAssertNil(queue.routing)
        let ambiguousOutcome = try await service.log(amount: 20, currencyCode: "PLN", merchant: "Ambiguous purchase",
                                                     card: "Visa ending in 1234")
        XCTAssertEqual(ambiguousOutcome, .queued)
        XCTAssertEqual(queue.routing?.cardRuleLookupPending, true)
        let saved = try await store.recent(limit: 10)
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved.first?.accountId, destination.id)
        XCTAssertEqual(saved.first?.comment, "Unrelated purchase")
    }

    func testDrainUsesCapturedWalletDestinationAndPreservesConcurrentCapture() async throws {
        let defaults = try isolatedDefaults()
        let deps = AppDependencies(inMemory: true)
        let store = try await deps.bootstrap()
        let personalAccounts: [Account] = try await store.all(workspaceId: Workspace.defaultId)
        let personal = try XCTUnwrap(personalAccounts.first)
        let business = account(workspace: UUID())
        try await store.save(Workspace(id: business.workspaceId, name: "Business"))
        try await store.save(business)
        let routing = ApplePayRoutingSnapshot(
            preferences: ApplePayRoutingPreferences(
                workspaceId: business.workspaceId, selectedAccountId: business.id,
                walletDestination: WalletRoutingDestination(workspaceId: personal.workspaceId, accountId: personal.id)
            ), cardRule: nil
        )
        try PendingApplePayQueue.append(
            amount: 10, currencyCode: "PLN", merchant: "Qzxv merchant without category", card: "Visa",
            date: .now, routing: routing, source: .walletNotification, defaults: defaults
        )
        let state = ConcurrentCapture(defaults: defaults, routing: routing)
        let guesser = MerchantCategoryGuesser { _, _ in
            await state.appendIfNeeded()
            return nil
        }
        let revision = deps.dataRevision

        await deps.drainPendingApplePayEntries(queueDefaults: defaults, guesser: guesser)

        XCTAssertTrue(state.didAppend)
        let saved = try await store.recent(limit: 10)
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved.first?.accountId, personal.id)
        XCTAssertEqual(saved.first?.money.amountMinor, 1_000)
        XCTAssertEqual(try PendingApplePayQueue.load(defaults: defaults).map(\.merchant), ["Concurrent purchase"])
        XCTAssertEqual(ApplePayAutomationStatus.load(source: .walletNotification, defaults: defaults)?.state, .saved)
        XCTAssertNotNil(ApplePayAutomationStatus.load(source: .walletNotification, defaults: defaults)?.lastSuccessDate)
        XCTAssertGreaterThan(deps.dataRevision, revision)
    }

    func testExplicitRetryRefreshesBrokenCardBindingWhileKeepingValidCapturedBinding() async throws {
        let defaults = try isolatedDefaults()
        let deps = AppDependencies(inMemory: true)
        let store = try await deps.bootstrap()
        let personalAccounts: [Account] = try await store.all(workspaceId: Workspace.defaultId)
        let personal = try XCTUnwrap(personalAccounts.first)
        let removed = account()
        try await store.save(removed)
        let business = account(workspace: UUID())
        try await store.save(Workspace(id: business.workspaceId, name: "Business"))
        try await store.save(business)
        for (card, target) in [("Broken Visa", removed), ("Valid Visa", personal)] {
            let routing = ApplePayRoutingSnapshot(
                preferences: ApplePayRoutingPreferences(workspaceId: personal.workspaceId, selectedAccountId: personal.id),
                cardRule: CardRule(accountId: target.id)
            )
            try PendingApplePayQueue.append(amount: 10, currencyCode: "PLN", merchant: card, card: card,
                                            date: .now, routing: routing, source: .transaction, defaults: defaults)
            try CardRuleStore.setRule(CardRule(accountId: business.id), for: card, defaults: defaults)
        }
        try await store.deleteAccount(id: removed.id)

        await deps.retryPendingApplePayEntries(queueDefaults: defaults, guesser: .off)

        let saved = try await store.recent(limit: 10)
        XCTAssertEqual(saved.count, 2)
        XCTAssertEqual(saved.first { $0.comment == "Broken Visa" }?.accountId, business.id)
        XCTAssertEqual(saved.first { $0.comment == "Valid Visa" }?.accountId, personal.id)
        XCTAssertTrue(try PendingApplePayQueue.load(defaults: defaults).isEmpty)
    }

    func testExplicitRetryAssignsLegacyIdentityAndRepairsMissingDestinationInOneAttempt() async throws {
        let defaults = try isolatedDefaults()
        let deps = AppDependencies(inMemory: true)
        let store = try await deps.bootstrap()
        let business = account(workspace: UUID())
        try await store.save(Workspace(id: business.workspaceId, name: "Business"))
        try await store.save(business)
        try PendingApplePayQueue.save([
            PendingApplePayEntry(amount: "10", currencyCode: "PLN", merchant: "Legacy purchase", card: "Legacy Visa",
                                date: .now, id: nil, workspaceId: UUID(), accountId: UUID(),
                                routing: nil, source: nil)
        ], defaults: defaults)
        try WalletRoutingStore.save(WalletRoutingDestination(workspaceId: business.workspaceId, accountId: business.id),
                                    defaults: defaults)

        await deps.retryPendingApplePayEntries(queueDefaults: defaults, guesser: .off)

        let saved = try await store.recent(limit: 10)
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved.first?.accountId, business.id)
        XCTAssertEqual(saved.first?.comment, "Legacy purchase")
        XCTAssertTrue(try PendingApplePayQueue.load(defaults: defaults).isEmpty)
    }

    func testInstantServiceMigratesExplicitNativeCardBindingBeforeSaving() async throws {
        let defaults = try isolatedDefaults()
        let descriptor = SharedWorkspaceDescriptor(
            id: UUID(), zoneName: "Fixture", ownerName: "Fixture", isOwner: true,
            timeZone: "UTC", accountName: "Fixture", ready: true, sourceID: UUID()
        )
        let oldAccountId = UUID()
        let oldCategoryId = UUID()
        let mappedAccountId = SharedIdentity.uuid("\(descriptor.id):\(oldAccountId)")
        let mappedCategoryId = SharedIdentity.uuid("\(descriptor.id):\(oldCategoryId)")
        let store = RolynStore(modelContainer: try DataStack.makeContainer(inMemory: true))
        try await store.seedIfNeeded()
        try await store.save(Workspace(id: descriptor.id, name: "Shared"))
        try await store.save(Account(
            id: mappedAccountId, workspaceId: descriptor.id, name: "Shared card", iconAsset: "creditcard.fill",
            currency: .pln, initialBalance: .zero(.pln), sortOrder: 0
        ))
        try await store.save(Category(id: mappedCategoryId, workspaceId: descriptor.id,
                                      name: "Shared food", icon: "tag.fill", colorHex: 0x123456))
        let queue = RoutingQueueSpy()
        let service = ApplePayIntentService(
            requestReview: { _ in },
            preferencesProvider: { ApplePayRoutingPreferences(workspaceId: descriptor.sourceID, selectedAccountId: oldAccountId) },
            cardRuleProvider: { _ in CardRule(categoryId: oldCategoryId, accountId: oldAccountId) },
            routingMigration: { routing, accounts in
                ApplePayLogger.migratedRouting(routing, accounts: accounts, migrations: [descriptor])
            }, notifier: SilentNotifier(), pendingQueue: queue,
            captures: ApplePayCaptureLedger(defaults: defaults), guesser: .off, storeFactory: { store }
        )

        let outcome = try await service.log(amount: 10, currencyCode: "PLN", merchant: "Fixture", card: "Visa")
        XCTAssertEqual(outcome, .saved)
        XCTAssertNil(queue.routing)
        let saved = try await store.recent(limit: 10)
        XCTAssertEqual(saved.first?.accountId, mappedAccountId)
        XCTAssertEqual(saved.first?.categoryId, mappedCategoryId)
    }

    func testRoutingMigrationDoesNotRemapAlreadySharedCardCategoriesAgain() {
        let descriptor = SharedWorkspaceDescriptor(
            id: UUID(), zoneName: "Fixture", ownerName: "Fixture", isOwner: true,
            timeZone: "UTC", accountName: "Fixture", ready: true, sourceID: UUID()
        )
        let shared = account(workspace: descriptor.id)
        let categoryId = UUID()
        let captured = ApplePayRoutingSnapshot(
            preferences: ApplePayRoutingPreferences(workspaceId: descriptor.sourceID, selectedAccountId: shared.id),
            cardRule: CardRule(categoryId: categoryId, accountId: shared.id)
        )
        let first = ApplePayLogger.migratedRouting(captured, accounts: [shared], migrations: [descriptor])
        let second = ApplePayLogger.migratedRouting(first, accounts: [shared], migrations: [descriptor])
        XCTAssertEqual(first.cardRule?.categoryId, categoryId)
        XCTAssertEqual(first, second)
    }

    @MainActor
    private final class ConcurrentCapture {
        let defaults: UserDefaults
        let routing: ApplePayRoutingSnapshot
        var didAppend = false
        init(defaults: UserDefaults, routing: ApplePayRoutingSnapshot) {
            self.defaults = defaults
            self.routing = routing
        }
        func appendIfNeeded() {
            guard !didAppend else { return }
            didAppend = true
            do {
                try PendingApplePayQueue.append(
                    amount: 20, currencyCode: "PLN", merchant: "Concurrent purchase", card: "Visa", date: .now,
                    routing: routing, source: .transaction, defaults: defaults
                )
            } catch { XCTFail("Could not append the concurrent capture: \(error)") }
        }
    }

    private final class RoutingQueueSpy: ApplePayPendingQueueing {
        var routing: ApplePayRoutingSnapshot?
        func enqueue(amount: Decimal, currencyCode: String, merchant: String, card: String, date: Date) throws {}
        func enqueue(amount: Decimal, currencyCode: String, merchant: String, card: String, date: Date,
                     routing: ApplePayRoutingSnapshot, source: ApplePayCaptureSource?) throws {
            self.routing = routing
        }
    }

    private final class SilentNotifier: ApplePayNotificationSending {
        func expenseSaved(amountText: String, detail: String, transactionId: UUID) async {}
        func expenseQueued(amount: Decimal, currencyCode: String, merchant: String) async {}
    }
}

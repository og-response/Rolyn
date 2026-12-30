import XCTest
import UIKit
import SwiftUI
import Darwin
@testable import Rolyn

final class ApplePayEntryTests: XCTestCase {
    @MainActor
    func testShortcutPurchaseActionResolvesUsingIOSSystemRegistry() async throws {
        #if targetEnvironment(simulator)
        // Test-only native parsing: these private APIs are never linked into Rolyn.
        let library = try XCTUnwrap(dlopen(
            "/System/Library/PrivateFrameworks/WorkflowKit.framework/WorkflowKit", RTLD_LAZY
        ))
        defer { dlclose(library) }
        let registryType = try XCTUnwrap(NSClassFromString("WFActionRegistry") as? NSObject.Type)
        let actionType = try XCTUnwrap(NSClassFromString("WFAction") as? NSObject.Type)
        let registry = try XCTUnwrap(registryType.perform(NSSelectorFromString("sharedRegistry"))?
            .takeUnretainedValue() as? NSObject)
        registry.perform(NSSelectorFromString("fill"))
        try await Task.sleep(for: .seconds(3))
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Tools/shortcuts/Rolyn-Apple-Pay.plist")
        let workflow = try XCTUnwrap(PropertyListSerialization.propertyList(
            from: Data(contentsOf: source), format: nil
        ) as? [String: Any])
        let actions = try XCTUnwrap(workflow["WFWorkflowActions"] as? [[String: Any]])
        let selector = NSSelectorFromString("actionFromSerializedRepresentation:actionRegistry:")
        let serialized = try XCTUnwrap(actions.first {
            $0["WFWorkflowActionIdentifier"] as? String == "com.ostinos.rolyn.app.LogExpenseIntent"
        })
        let action = try XCTUnwrap(actionType.perform(selector, with: serialized, with: registry)?
            .takeUnretainedValue() as? NSObject)
        XCTAssertEqual(NSStringFromClass(type(of: action)), "WFLinkAction",
                       "The purchase must resolve to Apple's App Intent action, not Unknown Action")
        var missing = serialized
        missing["WFWorkflowActionIdentifier"] = "com.ostinos.rolyn.app.NonexistentIntent"
        var parameters = try XCTUnwrap(missing["WFWorkflowActionParameters"] as? [String: Any])
        var descriptor = try XCTUnwrap(parameters["AppIntentDescriptor"] as? [String: Any])
        descriptor["AppIntentIdentifier"] = "NonexistentIntent"
        parameters["AppIntentDescriptor"] = descriptor
        missing["WFWorkflowActionParameters"] = parameters
        let negative = try XCTUnwrap(actionType.perform(selector, with: missing, with: registry)?
            .takeUnretainedValue() as? NSObject)
        XCTAssertNotEqual(NSStringFromClass(type(of: negative)), "WFLinkAction",
                      "The native parser must detect unknown actions in this test environment")
        #else
        throw XCTSkip("Native workflow parser diagnostic runs only in Simulator")
        #endif
    }

    func testBuiltAppAutomaticallyPublishesApplePayShortcut() throws {
        let url = try XCTUnwrap(Bundle.main.resourceURL)
            .appendingPathComponent("Metadata.appintents/extract.actionsdata")
        let metadata = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        )
        let actions = try XCTUnwrap(metadata["actions"] as? [String: [String: Any]])
        let action = try XCTUnwrap(actions["LogExpenseIntent"])
        XCTAssertEqual(action["openAppWhenRun"] as? Bool ?? false, false)
        let shortcuts = try XCTUnwrap(metadata["autoShortcuts"] as? [[String: Any]])
        let published = try XCTUnwrap(shortcuts.first {
            $0["actionIdentifier"] as? String == "LogExpenseIntent"
        })
        let title = try XCTUnwrap(published["shortTitle"] as? [String: Any])
        XCTAssertEqual(title["key"] as? String, "Log Apple Pay Purchase")
        let phrases = try XCTUnwrap(published["phraseTemplates"] as? [[String: Any]])
        XCTAssertTrue(phrases.contains {
            ($0["key"] as? String)?.contains("${applicationName}") == true
        })
    }

    func testBundledShortcutExportPreservesSignedBytes() throws {
        let resource = try XCTUnwrap(Bundle.main.url(
            forResource: ApplePayShortcutPackage.resourceName, withExtension: "shortcut"
        ), "The signed shortcut must be included in the app's Resources build phase")
        let bundledData = try Data(contentsOf: resource)
        XCTAssertTrue(bundledData.starts(with: Data("AEA1".utf8)))
        let importURL = try ApplePayShortcutPackage.exportURL()
        XCTAssertEqual(importURL.lastPathComponent, "Rolyn Apple Pay.shortcut")
        XCTAssertEqual(try Data(contentsOf: importURL), bundledData,
                       "Export must preserve the signed file without modifying its bytes")
    }

    func testPublishedShortcutRequiresAmountBeforeRunning() throws {
        let url = try XCTUnwrap(Bundle.main.resourceURL)
            .appendingPathComponent("Metadata.appintents/extract.actionsdata")
        let metadata = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let actions = try XCTUnwrap(metadata["actions"] as? [String: [String: Any]])
        let parameters = try XCTUnwrap(actions["LogExpenseIntent"]?["parameters"] as? [[String: Any]])
        let amount = try XCTUnwrap(parameters.first { $0["name"] as? String == "amount" })
        XCTAssertEqual(amount["isOptional"] as? Bool, false,
                       "Shortcuts must resolve the amount before executing a purchase")
        let typeMetadata = amount["typeSpecificMetadata"] as? [Any] ?? []
        XCTAssertFalse(typeMetadata.contains { ($0 as? String) == "LNValueTypeSpecificMetadataKeyDefaultValue" },
                       "Do not replace missing Wallet data with a default amount")
    }

    @MainActor
    func testApplePaySetupPageRendersCompactLayout() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let original = scene.windows.first(where: \.isKeyWindow)
        for width in [320, 375, 414, 768] {
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: width, height: 900)
            let host = UIHostingController(rootView: NavigationStack {
                ApplePayAutomationView(deps: AppDependencies(inMemory: true))
            })
            window.rootViewController = host
            window.overrideUserInterfaceStyle = .dark
            window.makeKeyAndVisible()
            defer { window.isHidden = true; original?.makeKey() }
            host.view.frame = window.bounds
            try await Task.sleep(for: .milliseconds(700))
            host.view.layoutIfNeeded()
            let image = UIGraphicsImageRenderer(bounds: host.view.bounds).image { _ in
                XCTAssertTrue(host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true))
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = "Apple-Pay-install-\(width)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    func testApplePayCategoryScreenRendersCapturedPayment() async throws {
        let deps = AppDependencies(inMemory: true)
        let store = try await deps.bootstrap()
        let service = ApplePayIntentService(requestReview: { _ in },
            preferencesProvider: { ApplePayRoutingPreferences(workspaceId: Workspace.defaultId, selectedAccountId: nil) },
            notifier: NotificationSpy(), pendingQueue: PendingQueueSpy(), storeFactory: { store })
        try await service.log(amount: Decimal(string: "24.90")!, currencyCode: "PLN", merchant: "Coffee shop", card: "")
        let rows = try await store.recent(limit: 10)
        let id = try XCTUnwrap(rows.first?.id)
        let view = ApplePayCategoryReviewView(deps: deps, transactionId: id, onFinish: {})
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let originalKeyWindow = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 375, height: 812)
        let host = UIHostingController(rootView: view)
        window.rootViewController = host
        window.overrideUserInterfaceStyle = .dark
        window.makeKeyAndVisible()
        defer { window.isHidden = true; originalKeyWindow?.makeKey() }
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(700))
        let image = UIGraphicsImageRenderer(bounds: host.view.bounds).image { _ in
            XCTAssertTrue(host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true))
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = "Apple-Pay-category-review"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testApplePayShortcutRunsWithoutOpeningTheApp() {
        XCTAssertFalse(LogExpenseIntent.openAppWhenRun)
    }

    @MainActor
    func testReviewQueueSurvivesRelaunchAndDeduplicatesRequests() throws {
        let suite = "ApplePayReviewTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = UUID(), second = UUID()
        let queue = ApplePayReviewQueue(defaults: defaults)
        queue.enqueue(first)
        queue.enqueue(first)
        queue.enqueue(second)
        let restored = ApplePayReviewQueue(defaults: defaults)
        XCTAssertEqual(restored.ids, [first, second])
        restored.finish(first)
        queue.reload()
        XCTAssertEqual(queue.ids, [second])
    }

    @MainActor
    func testPaymentNeedsReviewAndPickingCategoryDoesNotChargeTwice() async throws {
        let store = RolynStore(modelContainer: try DataStack.makeContainer(inMemory: true))
        var reviews: [UUID] = []
        let service = ApplePayIntentService(
            requestReview: { reviews.append($0) },
            preferencesProvider: {
                ApplePayRoutingPreferences(workspaceId: Workspace.defaultId, selectedAccountId: nil)
            },
            notifier: NotificationSpy(), pendingQueue: PendingQueueSpy(), captures: try isolatedLedger(), storeFactory: { store }
        )
        try await service.log(amount: Decimal(string: "12.34")!, currencyCode: "PLN", merchant: "Cafe", card: "")
        let rows = try await store.recent(limit: 10)
        let purchase = try XCTUnwrap(rows.first)
        XCTAssertEqual(reviews, [purchase.id])
        let categoryPort: any CategoryStore = store
        let categories = try await categoryPort.all(workspaceId: Workspace.defaultId)
        let category = try XCTUnwrap(categories.first { !$0.isSystem && $0.parentId == nil && $0.kind == .expense })
        let reviewed = try XCTUnwrap(ApplePayEntry.categorized(purchase, categoryId: category.id,
                                                            subcategoryId: nil, categories: categories))
        try await store.save(reviewed)
        let saved = try await store.recent(limit: 10)
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved.first?.id, purchase.id)
        XCTAssertEqual(saved.first?.money, purchase.money)
        XCTAssertEqual(saved.first?.date, purchase.date)
        XCTAssertEqual(saved.first?.originalMerchantName, "Cafe")
        XCTAssertEqual(saved.first?.categoryId, category.id)
        XCTAssertEqual(saved.first?.categorizationSource, .userTransactionOverride)
        XCTAssertEqual(saved.first?.needsReview, false)
        let balances = try await store.balancesByAccount()
        XCTAssertEqual(balances[purchase.accountId], -1_234)
        XCTAssertNil(ApplePayEntry.categorized(purchase, categoryId: UUID(), subcategoryId: nil, categories: categories))
        XCTAssertNil(ApplePayEntry.categorized(purchase, categoryId: category.id, subcategoryId: UUID(), categories: categories))
    }

    @MainActor
    func testReviewSavesWorkspaceChildOfGlobalCategoryWithoutChargingTwice() async throws {
        let store = RolynStore(modelContainer: try DataStack.makeContainer(inMemory: true))
        try await store.seedIfNeeded()
        let categoryPort: any CategoryStore = store
        let seeded = try await categoryPort.all(workspaceId: Workspace.defaultId)
        let root = try XCTUnwrap(seeded.first { $0.id == CategorySeed.ID.food })
        XCTAssertNil(root.workspaceId)
        let child = Category(id: UUID(), workspaceId: Workspace.defaultId, name: "Żabka",
                             icon: "cart.fill", colorHex: 0x2FA84C, parentId: root.id)
        try await categoryPort.save(child)
        let service = ApplePayIntentService(requestReview: { _ in },
            preferencesProvider: { ApplePayRoutingPreferences(workspaceId: Workspace.defaultId, selectedAccountId: nil) },
            notifier: NotificationSpy(), pendingQueue: PendingQueueSpy(), guesser: .off, storeFactory: { store })
        try await service.log(amount: 12.34, currencyCode: "PLN", merchant: "Qqq Category Repro", card: "")
        let captured = try await store.recent(limit: 10)
        let purchase = try XCTUnwrap(captured.first)
        let categories = try await categoryPort.all(workspaceId: Workspace.defaultId)
        let updated = try XCTUnwrap(ApplePayEntry.categorized(purchase, categoryId: root.id,
                                                           subcategoryId: child.id, categories: categories))
        try await store.save(updated)

        let saved = try await store.recent(limit: 10)
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved.first?.id, purchase.id)
        XCTAssertEqual(saved.first?.money, purchase.money)
        XCTAssertEqual(saved.first?.date, purchase.date)
        XCTAssertEqual(saved.first?.accountId, purchase.accountId)
        XCTAssertEqual(saved.first?.categoryId, root.id)
        XCTAssertEqual(saved.first?.subcategoryId, child.id)
        XCTAssertEqual(saved.first?.needsReview, false)
        let balances = try await store.balancesByAccount()
        XCTAssertEqual(balances[purchase.accountId], -1_234)
    }

    func testReviewRejectsChildFromDifferentExplicitWorkspace() throws {
        let root = Category(id: UUID(), workspaceId: Workspace.defaultId, name: "Food",
                            icon: "cart.fill", colorHex: 0)
        let child = Category(id: UUID(), workspaceId: UUID(), name: "Żabka", icon: "cart.fill",
                             colorHex: 0, parentId: root.id)
        let draft = try XCTUnwrap(ApplePayEntry.makeDraft(amount: 12, merchant: "Qqq Repro",
            account: account(), categories: [], rules: [], now: Date()))
        XCTAssertNil(ApplePayEntry.categorized(draft.transaction, categoryId: root.id,
                                             subcategoryId: child.id, categories: [root, child]))
    }

    @MainActor
    private final class NotificationSpy: ApplePayNotificationSending {
        private(set) var savedTransactionId: UUID?
        private(set) var queuedAmount: Decimal?

        func expenseSaved(amountText: String, detail: String, transactionId: UUID) async {
            savedTransactionId = transactionId
        }

        func expenseQueued(amount: Decimal, currencyCode: String, merchant: String) async {
            queuedAmount = amount
        }
    }

    @MainActor
    private final class PendingQueueSpy: ApplePayPendingQueueing {
        private(set) var amount: Decimal?
        private(set) var currencyCode: String?

        func enqueue(
            amount: Decimal,
            currencyCode: String,
            merchant: String,
            card: String,
            date: Date
        ) throws {
            self.amount = amount
            self.currencyCode = currencyCode
        }
    }

    private func account(
        id: UUID = UUID(),
        workspaceId: UUID = Workspace.defaultId,
        currency: Currency = .pln,
        isMain: Bool = true
    ) -> Account {
        Account(
            id: id,
            workspaceId: workspaceId,
            name: "Main",
            iconAsset: "creditcard",
            currency: currency,
            initialBalance: Money(amountMinor: 0, currency: currency),
            sortOrder: 0,
            isMain: isMain
        )
    }

    func testAmountScalesToMinorUnitsAndKeepsMerchantComment() throws {
        let acc = account()
        let draft = try XCTUnwrap(ApplePayEntry.makeDraft(
            amount: Decimal(string: "42.50")!,
            merchant: "  Some Shop  ",
            account: acc,
            categories: [],
            rules: [],
            now: Date()
        ))
        XCTAssertEqual(draft.transaction.money.amountMinor, 4250)
        XCTAssertEqual(draft.transaction.money.currency, .pln)
        XCTAssertEqual(draft.transaction.comment, "Some Shop")
        XCTAssertEqual(draft.transaction.accountId, acc.id)
        XCTAssertTrue(draft.transaction.needsReview)
        XCTAssertEqual(draft.transaction.categorizationSource, .automatic)
        if case .expense = draft.transaction.kind {} else { XCTFail("expected an expense") }
    }

    func testUnknownMerchantStaysUncategorized() throws {
        let draft = try XCTUnwrap(ApplePayEntry.makeDraft(
            amount: 10,
            merchant: "Zzz Qqq Xyzzy 999",
            account: account(),
            categories: [],
            rules: [],
            now: Date()
        ))
        XCTAssertEqual(draft.transaction.categoryId, Category.uncategorizedId)
        XCTAssertNil(draft.transaction.subcategoryId)
        XCTAssertNil(draft.categoryName)
    }

    func testMatchesUserCategoryNamedAfterTheShop() throws {
        let named = Category(id: UUID(), name: "Biedronka", icon: "cart.fill", colorHex: 0xFFC432)
        let draft = try XCTUnwrap(ApplePayEntry.makeDraft(
            amount: 25,
            merchant: "Biedronka",
            account: account(),
            categories: [named],
            rules: [],
            now: Date()
        ))
        XCTAssertEqual(draft.transaction.categoryId, named.id)
        XCTAssertNil(draft.transaction.subcategoryId)
        XCTAssertEqual(draft.categoryName, "Biedronka")
        XCTAssertFalse(draft.transaction.needsReview)
        XCTAssertEqual(draft.transaction.categorizationConfidence, .high)
    }

    func testPresetCategoryWinsOverMerchantGuessing() throws {
        // "Biedronka" would normally guess groceries; the card rule's preset must win.
        let groceries = Category(id: UUID(), name: "Groceries", icon: "cart.fill", colorHex: 0xFFC432)
        let fun = Category(id: UUID(), name: "Fun", icon: "star.fill", colorHex: 0x00FF00)
        let draft = try XCTUnwrap(ApplePayEntry.makeDraft(
            amount: 30,
            merchant: "Biedronka",
            account: account(),
            categories: [groceries, fun],
            rules: [],
            now: Date(),
            presetCategory: (categoryId: fun.id, subcategoryId: nil)
        ))
        XCTAssertEqual(draft.transaction.categoryId, fun.id)
        XCTAssertNil(draft.transaction.subcategoryId)
        XCTAssertEqual(draft.categoryName, "Fun")
        XCTAssertFalse(draft.transaction.needsReview)
        XCTAssertEqual(draft.transaction.categorizationConfidence, .high)
    }

    func testIgnoresInvalidMerchantNamedCategories() throws {
        let name = "Qqq Named Merchant"
        let root = Category(id: UUID(), workspaceId: Workspace.defaultId, name: "Food",
                            icon: "cart.fill", colorHex: 0)
        let invalid: [Rolyn.Category] = [
            Category(id: UUID(), name: name, icon: "cart.fill", colorHex: 0, kind: .income),
            Category(id: UUID(), name: name, icon: "cart.fill", colorHex: 0, parentId: root.id, kind: .income),
            Category(id: UUID(), name: name, icon: "cart.fill", colorHex: 0, parentId: UUID()),
            Category(id: UUID(), workspaceId: UUID(), name: name, icon: "cart.fill", colorHex: 0),
            Category(id: UUID(), workspaceId: UUID(), name: name, icon: "cart.fill", colorHex: 0, parentId: root.id),
        ]
        for category in invalid {
            let draft = try XCTUnwrap(ApplePayEntry.makeDraft(amount: 12, merchant: name,
                account: account(), categories: [root, category], rules: [], now: Date()))
            XCTAssertEqual(draft.transaction.categoryId, Category.uncategorizedId)
            XCTAssertNil(draft.transaction.subcategoryId)
            XCTAssertTrue(draft.transaction.needsReview)
        }
    }

    func testIgnoresInvalidPresetCategories() throws {
        let root = Category(id: UUID(), workspaceId: Workspace.defaultId, name: "Food",
                            icon: "cart.fill", colorHex: 0)
        let income = Category(id: UUID(), name: "Salary", icon: "banknote.fill", colorHex: 0, kind: .income)
        let foreign = Category(id: UUID(), workspaceId: UUID(), name: "Foreign", icon: "cart.fill", colorHex: 0)
        let child = Category(id: UUID(), workspaceId: UUID(), name: "Foreign child", icon: "cart.fill",
                             colorHex: 0, parentId: root.id)
        let categories = [root, income, foreign, child]
        let invalid: [(categoryId: UUID, subcategoryId: UUID?)] = [
            (UUID(), nil), (income.id, nil), (foreign.id, nil), (root.id, UUID()),
            (root.id, income.id), (root.id, child.id), (child.id, nil),
        ]
        for preset in invalid {
            let draft = try XCTUnwrap(ApplePayEntry.makeDraft(amount: 12, merchant: "Qqq Preset Merchant",
                account: account(), categories: categories, rules: [], now: Date(), presetCategory: preset))
            XCTAssertEqual(draft.transaction.categoryId, Category.uncategorizedId)
            XCTAssertNil(draft.transaction.subcategoryId)
            XCTAssertTrue(draft.transaction.needsReview)
        }
    }

    func testRejectsZeroAndNegativeAmounts() {
        let acc = account()
        XCTAssertNil(ApplePayEntry.makeDraft(
            amount: 0, merchant: "X", account: acc, categories: [], rules: [], now: Date()
        ))
        XCTAssertNil(ApplePayEntry.makeDraft(
            amount: -5, merchant: "X", account: acc, categories: [], rules: [], now: Date()
        ))
    }

    func testApplePayNotificationBodyIsAlwaysProtected() {
        XCTAssertEqual(
            ApplePayNotificationPrivacy.protectedBody,
            "Open Rolyn to review this expense."
        )
    }

    func testAccountSelectorPrefersSelectedAccountWithMatchingCurrency() throws {
        let usdMain = account(currency: .usd)
        let plnMain = account(currency: .pln)
        let selectedId = UUID()
        let plnSelected = account(id: selectedId, currency: .pln, isMain: false)

        let selected = ApplePayAccountSelector.select(
            from: [usdMain, plnMain, plnSelected],
            workspaceId: Workspace.defaultId,
            preferredAccountId: selectedId,
            currencyCode: "pln"
        )

        XCTAssertEqual(selected?.id, selectedId)
    }

    func testAccountSelectorUsesMatchingCurrencyBeforeMainAccount() throws {
        let usdMain = account(currency: .usd)
        let pln = account(currency: .pln, isMain: false)

        let selected = ApplePayAccountSelector.select(
            from: [usdMain, pln],
            workspaceId: Workspace.defaultId,
            preferredAccountId: usdMain.id,
            currencyCode: "PLN"
        )

        XCTAssertEqual(selected?.id, pln.id)
    }

    func testAccountSelectorKeepsLegacyQueuePreferenceWithoutCurrency() throws {
        let main = account()
        let selectedId = UUID()
        let preferred = account(id: selectedId, isMain: false)

        let selected = ApplePayAccountSelector.select(
            from: [main, preferred],
            workspaceId: Workspace.defaultId,
            preferredAccountId: selectedId,
            currencyCode: nil
        )

        XCTAssertEqual(selected?.id, selectedId)
    }

    func testAccountSelectorRejectsWalletCurrencyWithoutCompatibleAccount() {
        let pln = account(currency: .pln)

        let selected = ApplePayAccountSelector.select(
            from: [pln],
            workspaceId: Workspace.defaultId,
            preferredAccountId: pln.id,
            currencyCode: "USD"
        )

        XCTAssertNil(selected, "A Wallet amount must never be reinterpreted in another currency")
    }

    func testAccountSelectorNeverFallsBackOutsideExplicitWorkspace() {
        let selectedWorkspaceId = UUID()
        let otherWorkspaceAccount = account(workspaceId: UUID(), currency: .usd)

        let selected = ApplePayAccountSelector.select(
            from: [otherWorkspaceAccount],
            workspaceId: selectedWorkspaceId,
            preferredAccountId: otherWorkspaceAccount.id,
            currencyCode: "USD"
        )

        XCTAssertNil(selected, "A payment must not leak into another workspace")
    }

    func testPendingEntryStillDecodesQueueWrittenBeforeCurrencyWasAdded() throws {
        struct LegacyEntry: Encodable {
            let amount: String
            let merchant: String
            let card: String
            let date: Date
        }

        let date = Date(timeIntervalSince1970: 123)
        let data = try JSONEncoder().encode(LegacyEntry(
            amount: "12.34",
            merchant: "Cafe",
            card: "Visa",
            date: date
        ))
        let decoded = try JSONDecoder().decode(PendingApplePayEntry.self, from: data)

        XCTAssertEqual(decoded.amount, "12.34")
        XCTAssertNil(decoded.currencyCode)
        XCTAssertEqual(decoded.merchant, "Cafe")
        XCTAssertEqual(decoded.card, "Visa")
        XCTAssertEqual(decoded.date, date)
    }

    func testIntentAmountBridgesToDecimalAtTheSystemBoundary() throws {
        let amount = try ApplePayIntentAmount.decimal(from: 10.99)

        XCTAssertEqual(amount, Decimal(string: "10.99"))
    }

    func testIntentAmountRejectsValuesThatCannotRepresentAPurchase() {
        XCTAssertThrowsError(try ApplePayIntentAmount.decimal(from: nil))
        XCTAssertThrowsError(try ApplePayIntentAmount.decimal(from: 0))
        XCTAssertThrowsError(try ApplePayIntentAmount.decimal(from: -1))
        XCTAssertThrowsError(try ApplePayIntentAmount.decimal(from: .infinity))
        XCTAssertThrowsError(try ApplePayIntentAmount.decimal(from: .nan))
    }

    @MainActor
    func testInvalidShortcutAmountDoesNotWriteAnExpense() async throws {
        let suite = "ApplePayEntryTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let queue = PendingQueueSpy()
        let service = ApplePayIntentService(
            requestReview: { _ in },
            notifier: NotificationSpy(),
            pendingQueue: queue,
            storeFactory: {
                XCTFail("Invalid amounts must not reach storage")
                throw CocoaError(.fileReadUnknown)
            }
        )
        var intent = LogExpenseIntent()
        intent.amount = 0
        do {
            try await intent.logPurchase(using: service, defaults: defaults)
            XCTFail("An invalid amount must be rejected")
        } catch {
            XCTAssertTrue(error is ApplePayIntentAmount.Error)
        }
        XCTAssertEqual(ApplePayAutomationStatus.load(defaults: defaults)?.state, .invalidAmount)
        XCTAssertNil(queue.amount)
    }

    @MainActor
    func testShortcutInputSavesExpenseDeductsBalanceAndRecordsSuccess() async throws {
        let suite = "ApplePayEntryTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = RolynStore(modelContainer: try DataStack.makeContainer(inMemory: true))
        let service = ApplePayIntentService(
            requestReview: { _ in },
            preferencesProvider: {
                ApplePayRoutingPreferences(workspaceId: Workspace.defaultId, selectedAccountId: nil)
            },
            notifier: NotificationSpy(),
            pendingQueue: PendingQueueSpy(),
            captures: try isolatedLedger(),
            storeFactory: { store }
        )
        let intent = LogExpenseIntent()
        intent.amount = 12.34
        intent.currency = "PLN"
        intent.merchant = "Cafe"
        intent.card = ""

        try await intent.logPurchase(using: service, defaults: defaults)

        let saved = try await store.recent(limit: 10)
        let transaction = try XCTUnwrap(saved.first)
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(transaction.money.amountMinor, 1_234)
        let balances = try await store.balancesByAccount()
        XCTAssertEqual(balances[transaction.accountId], -1_234)
        XCTAssertEqual(ApplePayAutomationStatus.load(defaults: defaults)?.state, .saved)
    }

    @MainActor
    func testIntentServicePersistsThroughInjectedBoundaries() async throws {
        let store = RolynStore(modelContainer: try DataStack.makeContainer(inMemory: true))
        let notifier = NotificationSpy()
        let queue = PendingQueueSpy()
        let service = ApplePayIntentService(
            requestReview: { _ in },
            preferencesProvider: {
                ApplePayRoutingPreferences(
                    workspaceId: Workspace.defaultId,
                    selectedAccountId: nil
                )
            },
            notifier: notifier,
            pendingQueue: queue,
            storeFactory: { store }
        )

        try await service.log(
            amount: Decimal(string: "12.34")!,
            currencyCode: "PLN",
            merchant: "Cafe",
            card: ""
        )

        let saved = try await store.recent(limit: 10)
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved.first?.money.amountMinor, 1_234)
        XCTAssertEqual(saved.first?.originalMerchantName, "Cafe")
        XCTAssertEqual(notifier.savedTransactionId, saved.first?.id)
        XCTAssertNil(queue.amount)
    }

    @MainActor
    func testIntentServiceQueuesInsteadOfChangingWalletCurrency() async throws {
        let store = RolynStore(modelContainer: try DataStack.makeContainer(inMemory: true))
        let notifier = NotificationSpy()
        let queue = PendingQueueSpy()
        let service = ApplePayIntentService(
            requestReview: { _ in },
            preferencesProvider: {
                ApplePayRoutingPreferences(
                    workspaceId: Workspace.defaultId,
                    selectedAccountId: nil
                )
            },
            notifier: notifier,
            pendingQueue: queue,
            storeFactory: { store }
        )

        let outcome = try await service.log(
            amount: 25,
            currencyCode: "USD",
            merchant: "Store",
            card: ""
        )

        let saved = try await store.recent(limit: 10)
        XCTAssertTrue(saved.isEmpty)
        XCTAssertEqual(queue.amount, 25)
        XCTAssertEqual(queue.currencyCode, "USD")
        XCTAssertEqual(notifier.queuedAmount, 25)
        XCTAssertNil(notifier.savedTransactionId)
        XCTAssertEqual(outcome, .needsAccount)
    }

    @MainActor
    func testUnavailableStoreQueuesPurchaseAndReportsDeferredResult() async throws {
        let queue = PendingQueueSpy()
        let service = ApplePayIntentService(
            requestReview: { _ in },
            notifier: NotificationSpy(), pendingQueue: queue, captures: try isolatedLedger(),
            storeFactory: { throw CocoaError(.fileReadNoPermission) }
        )
        let outcome = try await service.log(amount: 12.34, currencyCode: "PLN", merchant: "Cafe", card: "")
        XCTAssertEqual(outcome, .queued)
        XCTAssertEqual(queue.amount, Decimal(string: "12.34"))
    }

    @MainActor
    func testFailedQueueDoesNotReportPurchaseAsSavedOrQueued() async throws {
        final class FailingQueue: ApplePayPendingQueueing {
            func enqueue(amount: Decimal, currencyCode: String, merchant: String, card: String, date: Date) throws {
                throw CocoaError(.fileWriteNoPermission)
            }
        }
        let suite = "ApplePayEntryTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let notifier = NotificationSpy()
        let service = ApplePayIntentService(
            requestReview: { _ in },
            notifier: notifier, pendingQueue: FailingQueue(),
            storeFactory: { throw CocoaError(.fileReadNoPermission) }
        )
        let intent = LogExpenseIntent()
        intent.amount = 12.34
        intent.currency = "PLN"
        intent.merchant = "Cafe"
        intent.card = ""
        do {
            try await intent.logPurchase(using: service, defaults: defaults)
            XCTFail("An unsaved purchase must fail")
        } catch {
            XCTAssertEqual(ApplePayAutomationStatus.load(defaults: defaults)?.state, .failed)
        }
        XCTAssertNil(notifier.savedTransactionId)
        XCTAssertNil(notifier.queuedAmount)
    }

    private func isolatedLedger() throws -> ApplePayCaptureLedger {
        let suite = "ApplePayEntryTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return ApplePayCaptureLedger(defaults: defaults)
    }
}

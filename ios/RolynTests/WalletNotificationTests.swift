import XCTest
@testable import Rolyn

final class WalletNotificationTests: XCTestCase {
    private let enUS = WalletCurrencyResolver(locales: [Locale(identifier: "en_US")])

    private func parse(
        _ body: String,
        merchant: String = "SILPO",
        card: String = "Monobank Black",
        phrases: WalletNotificationPhrases = .english,
        locales: [String] = ["en_US"]
    ) -> WalletNotificationParser.Outcome {
        WalletNotificationParser.parse(
            amount: body,
            merchant: merchant,
            card: card,
            phrases: phrases,
            currencies: WalletCurrencyResolver(locales: locales.map(Locale.init(identifier:)))
        )
    }

    private func purchase(_ amount: String, _ code: String, merchant: String = "SILPO", card: String = "Monobank Black")
        -> WalletNotificationParser.Outcome {
        .purchase(amount: Decimal(string: amount)!, currencyCode: code, merchant: merchant, card: card)
    }

    private let ukrainian = WalletNotificationPhrases(
        purchase: ["Покупка %@"], refund: ["Відшкодування %@"], credit: ["Баланс: %@"],
        withdrawal: ["Зняття %@"], declined: ["Відхилено"]
    )
    private let russian = WalletNotificationPhrases(
        purchase: ["Покупка: %@"], refund: ["Возврат: %@"], credit: ["Баланс: %@"],
        withdrawal: ["Снятие %@"], declined: ["Отклонено банком"]
    )

    // MARK: - Purchases in the formats Wallet writes

    func testEnglishPurchaseReadsAmountMerchantAndCard() {
        XCTAssertEqual(parse("UAH 1,250.50 Purchase"), purchase("1250.50", "UAH"))
        XCTAssertEqual(parse("$12.34 Purchase", merchant: " Blue Bottle ", card: "Apple Card "),
                       purchase("12.34", "USD", merchant: "Blue Bottle", card: "Apple Card"))
    }

    func testUkrainianPurchaseWithNoBreakSpaces() {
        XCTAssertEqual(parse("Покупка 1\u{00A0}250,50\u{00A0}₴", phrases: ukrainian.merging(.english), locales: ["uk_UA"]),
                       purchase("1250.50", "UAH"))
    }

    func testRussianPurchaseInZloty() {
        XCTAssertEqual(parse("Покупка: 12,34\u{00A0}zł", phrases: russian.merging(.english), locales: ["ru_PL"]),
                       purchase("12.34", "PLN"))
    }

    func testPolishAndGermanTemplatesWrapTheAmount() {
        let polish = WalletNotificationPhrases(purchase: ["Zakup (%@)"])
        XCTAssertEqual(parse("Zakup (1250,50\u{00A0}zł)", phrases: polish, locales: ["pl_PL"]), purchase("1250.50", "PLN"))
        let german = WalletNotificationPhrases(purchase: ["%@ Kauf"])
        XCTAssertEqual(parse("1.250,50\u{00A0}€ Kauf", phrases: german, locales: ["de_DE"]), purchase("1250.50", "EUR"))
    }

    func testEnglishWithPolishRegionUsesCommaDecimalsAndLocalDollarSign() {
        XCTAssertEqual(parse("1.250,50\u{00A0}PLN Purchase", locales: ["en_PL"]), purchase("1250.50", "PLN"))
        XCTAssertEqual(parse("12,34\u{00A0}US$ Purchase", locales: ["en_PL"]), purchase("12.34", "USD"))
    }

    func testDollarSignFollowsTheRegion() {
        XCTAssertEqual(parse("$12.34 Purchase", locales: ["en_CA"]), purchase("12.34", "CAD"))
        XCTAssertEqual(parse("$12.34 Purchase", locales: ["en_US"]), purchase("12.34", "USD"))
        XCTAssertEqual(parse("US$12.34 Purchase", locales: ["en_CA"]), purchase("12.34", "USD"))
    }

    func testZeroDecimalCurrencyTreatsSeparatorAsGrouping() {
        XCTAssertEqual(parse("HUF 1,250 Purchase"), purchase("1250", "HUF"))
        XCTAssertEqual(parse("¥1,250 Purchase", locales: ["ja_JP"]), purchase("1250", "JPY"))
    }

    func testNormalizesRightToLeftMarksAndArabicDigits() {
        XCTAssertEqual(parse("\u{200F}١٬٢٥٠٫٥٠\u{00A0}AZN Purchase"), purchase("1250.50", "AZN"))
        XCTAssertEqual(parse("1\u{202F}250,50\u{00A0}€ Purchase", locales: ["fr_FR"]), purchase("1250.50", "EUR"))
    }

    func testForeignCurrencyWithoutCatalogEntryKeepsItsIsoCode() {
        XCTAssertEqual(parse("THB 350.00 Purchase"), purchase("350", "THB"))
    }

    // MARK: - Notifications that must not become expenses

    func testRefundsCreditsAndWithdrawalsAreSkipped() {
        XCTAssertEqual(parse("UAH 12.34 Refund"), .skipped(.refund))
        XCTAssertEqual(parse("$500.00 Credit"), .skipped(.credit))
        XCTAssertEqual(parse("$100.00 Withdrawal"), .skipped(.withdrawal))
        XCTAssertEqual(parse("Відшкодування 12,34\u{00A0}₴", phrases: ukrainian, locales: ["uk_UA"]), .skipped(.refund))
        XCTAssertEqual(parse("Баланс: 500,00\u{00A0}₴", phrases: ukrainian, locales: ["uk_UA"]), .skipped(.credit))
        XCTAssertEqual(parse("Возврат: 12,34\u{00A0}zł", phrases: russian, locales: ["ru_PL"]), .skipped(.refund))
    }

    func testReimbursementSignIsACredit() {
        XCTAssertEqual(parse("+$5.00 Purchase"), .skipped(.credit))
        XCTAssertEqual(parse("+5,00\u{00A0}€", phrases: WalletNotificationPhrases(acceptsBareAmounts: true), locales: ["de_DE"]),
                       .skipped(.credit))
    }

    func testDeclinedPaymentsAreSkipped() {
        XCTAssertEqual(parse("$12.34 Purchase\nDeclined"), .skipped(.declined))
        XCTAssertEqual(parse("Покупка 12,34\u{00A0}₴\nВідхилено", phrases: ukrainian, locales: ["uk_UA"]), .skipped(.declined))
    }

    func testOtherWalletNotificationsAreNotPayments() {
        XCTAssertEqual(parse("There was no charge for this transaction."), .notAPayment)
        XCTAssertEqual(parse("Your new Apple Cash balance is $25.00."), .notAPayment)
        XCTAssertEqual(parse("Netflix will charge $15.49 tomorrow, Sep 30 for Premium."), .notAPayment)
        XCTAssertEqual(parse("Your boarding pass was updated."), .notAPayment)
        XCTAssertEqual(parse(""), .notAPayment)
    }

    func testUnknownCurrencySymbolInAPurchaseIsSkippedNotGuessed() {
        XCTAssertEqual(parse("₹1,250.50 Purchase"), .skipped(.unsupportedCurrency))
    }

    func testBareAmountFallbackOnlyWithoutSystemPhrases() {
        let bare = WalletNotificationPhrases.english.merging(WalletNotificationPhrases(acceptsBareAmounts: true))
        XCTAssertEqual(parse("Nákup 12,34\u{00A0}Kč", phrases: bare, locales: ["cs_CZ"]), purchase("12.34", "CZK"))
        XCTAssertEqual(parse("Nákup 12,34\u{00A0}Kč", locales: ["cs_CZ"]), .notAPayment)
        XCTAssertEqual(parse("Netflix will charge $15.49 tomorrow, Sep 30 for Premium.", phrases: bare), .notAPayment)
    }

    // MARK: - System phrases

    func testReadsWalletPhrasesFromThePassKitBundle() {
        let ukrainianSystem = WalletNotificationPhrases.system(languages: ["uk-UA"])
        XCTAssertTrue(ukrainianSystem.purchase.contains("Покупка %@"), "\(ukrainianSystem.purchase)")
        XCTAssertTrue(ukrainianSystem.purchase.contains("%@ Purchase"))
        XCTAssertTrue(ukrainianSystem.refund.contains("Відшкодування %@"))
        XCTAssertFalse(ukrainianSystem.acceptsBareAmounts)

        let english = WalletNotificationPhrases.system(languages: ["en-PL"])
        XCTAssertEqual(english.purchase, ["%@ Purchase"])
        XCTAssertEqual(english.declined, ["Declined"])
        XCTAssertFalse(english.acceptsBareAmounts)
    }

    // MARK: - Intent

    @MainActor
    func testWalletNotificationSavesExpenseAndRecordsSuccess() async throws {
        let (defaults, ledger, cleanup) = try isolatedState()
        defer { cleanup() }
        let store = RolynStore(modelContainer: try DataStack.makeContainer(inMemory: true))
        let intent = LogWalletNotificationIntent()
        intent.amount = "12,34\u{00A0}PLN Purchase"
        intent.merchant = "Żabka"
        intent.card = ""

        try await intent.logPayment(
            using: service(store: store, captures: ledger), defaults: defaults,
            phrases: .english, currencies: WalletCurrencyResolver(locales: [Locale(identifier: "en_PL")])
        )

        let saved = try await store.recent(limit: 10)
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved.first?.money.amountMinor, 1_234)
        XCTAssertEqual(saved.first?.money.currency.code, "PLN")
        XCTAssertEqual(saved.first?.originalMerchantName, "Żabka")
        XCTAssertEqual(ApplePayAutomationStatus.load(defaults: defaults)?.state, .saved)
        let status = try XCTUnwrap(ApplePayAutomationStatus.load(source: .walletNotification, defaults: defaults))
        XCTAssertTrue(status.hasSuccessfulPayment)
        XCTAssertEqual(status.lastSuccessDate, status.date)
        XCTAssertNil(ApplePayAutomationStatus.load(source: .transaction, defaults: defaults))
        let received = try XCTUnwrap(LastWalletNotification.load(defaults: defaults))
        XCTAssertEqual(received.amount, "12,34\u{00A0}PLN Purchase")
        XCTAssertEqual(received.merchant, "Żabka")
        XCTAssertEqual(received.result, "Saved 12.34 PLN at Żabka.")
    }

    @MainActor
    func testSkippedNotificationSavesNoExpenseButShowsWhatArrived() async throws {
        let (defaults, ledger, cleanup) = try isolatedState()
        defer { cleanup() }
        let store = RolynStore(modelContainer: try DataStack.makeContainer(inMemory: true))
        let intent = LogWalletNotificationIntent()
        intent.amount = "PLN 12.34 Refund"

        try await intent.logPayment(using: service(store: store, captures: ledger), defaults: defaults,
                                    phrases: .english, currencies: enUS)
        XCTAssertEqual(ApplePayAutomationStatus.load(defaults: defaults)?.state, .skipped)
        XCTAssertEqual(ApplePayAutomationStatus.load(source: .walletNotification, defaults: defaults)?.hasSuccessfulPayment, false)
        XCTAssertEqual(LastWalletNotification.load(defaults: defaults)?.result, "Skipped: refund.")

        intent.amount = "Your card is ready for Apple Pay."
        ApplePayAutomationStatus.record(.saved, source: .transaction, defaults: defaults)
        try await intent.logPayment(using: service(store: store, captures: ledger), defaults: defaults,
                                    phrases: .english, currencies: enUS)
        XCTAssertEqual(ApplePayAutomationStatus.load(defaults: defaults)?.state, .notAPayment)
        XCTAssertEqual(ApplePayAutomationStatus.load(source: .walletNotification, defaults: defaults)?.hasSuccessfulPayment, false)
        XCTAssertEqual(ApplePayAutomationStatus.load(source: .transaction, defaults: defaults)?.hasSuccessfulPayment, true)
        XCTAssertEqual(LastWalletNotification.load(defaults: defaults)?.amount, "Your card is ready for Apple Pay.")
        XCTAssertEqual(LastWalletNotification.load(defaults: defaults)?.result,
                       "Not a payment: no amount in a Wallet payment format.")
        let saved = try await store.recent(limit: 10)
        XCTAssertTrue(saved.isEmpty)
    }

    @MainActor
    func testAutomationThatPassesNothingExplainsTheSetup() async throws {
        let (defaults, ledger, cleanup) = try isolatedState()
        defer { cleanup() }
        let store = RolynStore(modelContainer: try DataStack.makeContainer(inMemory: true))
        let intent = LogWalletNotificationIntent()
        intent.amount = " "

        do {
            try await intent.logPayment(using: service(store: store, captures: ledger), defaults: defaults,
                                        phrases: .english, currencies: enUS)
            XCTFail("An automation without notification fields must say how to connect them")
        } catch {
            XCTAssertEqual(error as? LogWalletNotificationIntent.SetupError, .noNotification)
        }
        XCTAssertEqual(ApplePayAutomationStatus.load(defaults: defaults)?.state, .noInput)
        XCTAssertEqual(ApplePayAutomationStatus.load(source: .walletNotification, defaults: defaults)?.hasSuccessfulPayment, false)
        XCTAssertEqual(LastWalletNotification.load(defaults: defaults)?.result.hasPrefix("Nothing received"), true)
        XCTAssertEqual(LastWalletNotification.load(defaults: defaults)?.receivedNothing, true)
    }

    @MainActor
    func testContactlessPaymentIsNotLoggedTwice() async throws {
        let (defaults, ledger, cleanup) = try isolatedState()
        defer { cleanup() }
        let store = RolynStore(modelContainer: try DataStack.makeContainer(inMemory: true))
        let service = service(store: store, captures: ledger)

        let tap = LogExpenseIntent()
        tap.amount = 12.34
        tap.currency = "PLN"
        tap.merchant = "Cafe Nero"
        tap.card = ""
        try await tap.logPurchase(using: service, defaults: defaults)

        let notification = LogWalletNotificationIntent()
        notification.amount = "PLN 12.34 Purchase"
        notification.merchant = "CAFE NERO"
        notification.card = ""
        try await notification.logPayment(using: service, defaults: defaults, phrases: .english, currencies: enUS)

        var saved = try await store.recent(limit: 10)
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(ApplePayAutomationStatus.load(defaults: defaults)?.state, .duplicate)
        XCTAssertEqual(ApplePayAutomationStatus.load(source: .walletNotification, defaults: defaults)?.hasSuccessfulPayment, false)
        XCTAssertEqual(ApplePayAutomationStatus.load(source: .transaction, defaults: defaults)?.hasSuccessfulPayment, true)
        XCTAssertEqual(LastWalletNotification.load(defaults: defaults)?.result,
                       "Already captured by the card tap automation: 12.34 PLN at CAFE NERO.")

        try await tap.logPurchase(using: service, defaults: defaults)
        try await notification.logPayment(using: service, defaults: defaults, phrases: .english, currencies: enUS)
        saved = try await store.recent(limit: 10)
        XCTAssertEqual(saved.count, 1, "The same reports again within a minute are repeats")
    }

    @MainActor
    func testLedgerPairsOnlyAcrossSourcesAndWithinTheWindow() throws {
        let (_, ledger, cleanup) = try isolatedState()
        defer { cleanup() }
        let now = Date()
        let later = now.addingTimeInterval(61)
        XCTAssertNotNil(ledger.claim(amount: 5, merchant: "Shop", source: .walletNotification, at: now))
        XCTAssertNotNil(ledger.claim(amount: 5, merchant: "Shop", source: .walletNotification, at: later))
        XCTAssertNil(ledger.claim(amount: 5, merchant: "Shop", source: .transaction, at: now))
        XCTAssertNil(ledger.claim(amount: 5, merchant: "shop", source: .transaction, at: later))
        XCTAssertNotNil(ledger.claim(amount: 5, merchant: "Shop", source: .transaction, at: now.addingTimeInterval(-61)))

        let late = now.addingTimeInterval(ApplePayCaptureLedger.pairingWindow + 1)
        XCTAssertNotNil(ledger.claim(amount: 5, merchant: "Shop", source: .walletNotification, at: late))

        let released = try XCTUnwrap(ledger.claim(amount: 7, merchant: "Kiosk", source: .transaction, at: now))
        ledger.release(released)
        XCTAssertNotNil(ledger.claim(amount: 7, merchant: "Kiosk", source: .walletNotification, at: now))
    }

    @MainActor
    func testWalletPaymentIntentIsPublishedWithItsThreeFields() throws {
        let url = try XCTUnwrap(Bundle.main.resourceURL)
            .appendingPathComponent("Metadata.appintents/extract.actionsdata")
        let metadata = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let actions = try XCTUnwrap(metadata["actions"] as? [String: [String: Any]])
        let action = try XCTUnwrap(actions["LogWalletNotificationIntent"])
        let names = (action["parameters"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        XCTAssertEqual(Set(names), ["amount", "merchant", "card"])
        XCTAssertEqual(action["openAppWhenRun"] as? Bool ?? false, false,
                       "The Wallet automation must run in the background, including on a locked iPhone")
    }

    func testBundledWalletAutomationIsSignedAndMatchesTheIntent() throws {
        let bundled = try XCTUnwrap(Bundle.main.url(forResource: "Rolyn Wallet", withExtension: "shortcut"),
                                    "Connect Wallet shares this file")
        XCTAssertTrue(try Data(contentsOf: bundled).starts(with: Data("AEA1".utf8)), "Shortcuts imports signed files only")

        let template = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Tools/shortcuts/Rolyn-Wallet.plist")
        let workflow = try XCTUnwrap(PropertyListSerialization.propertyList(
            from: Data(contentsOf: template), format: nil
        ) as? [String: Any])
        let trigger = try XCTUnwrap((workflow["WFWorkflowTriggers"] as? [[String: Any]])?.first)
        let apps = (trigger["WFTriggerSerializedParameters"] as? [String: Any])?["SelectedApps"] as? [String: String]
        XCTAssertEqual(apps?["BundleIdentifier"], "com.apple.Passbook")
        let action = try XCTUnwrap((workflow["WFWorkflowActions"] as? [[String: Any]])?.first)
        let parameters = try XCTUnwrap(action["WFWorkflowActionParameters"] as? [String: Any])

        let metadataURL = try XCTUnwrap(Bundle.main.resourceURL)
            .appendingPathComponent("Metadata.appintents/extract.actionsdata")
        let metadata = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: metadataURL)) as? [String: Any])
        let intent = try XCTUnwrap((metadata["actions"] as? [String: [String: Any]])?["LogWalletNotificationIntent"])
        let names = (intent["parameters"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        XCTAssertEqual(Set(parameters.keys).subtracting(["AppIntentDescriptor"]), Set(names),
                       "Rebuild the shortcut with Tools/shortcuts/build-wallet-shortcut.py after changing parameters")
    }

    // MARK: - Helpers

    @MainActor
    private func service(store: RolynStore, captures: ApplePayCaptureLedger) -> ApplePayIntentService {
        ApplePayIntentService(
            requestReview: { _ in },
            preferencesProvider: { ApplePayRoutingPreferences(workspaceId: Workspace.defaultId, selectedAccountId: nil) },
            notifier: SilentNotifier(),
            pendingQueue: FailingQueue(),
            captures: captures,
            storeFactory: { store }
        )
    }

    private func isolatedState() throws -> (UserDefaults, ApplePayCaptureLedger, () -> Void) {
        let suite = "WalletNotificationTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        return (defaults, ApplePayCaptureLedger(defaults: defaults), { defaults.removePersistentDomain(forName: suite) })
    }

    @MainActor
    private final class SilentNotifier: ApplePayNotificationSending {
        func expenseSaved(amountText: String, detail: String, transactionId: UUID) async {}
        func expenseQueued(amount: Decimal, currencyCode: String, merchant: String) async {}
    }

    @MainActor
    private final class FailingQueue: ApplePayPendingQueueing {
        func enqueue(amount: Decimal, currencyCode: String, merchant: String, card: String, date: Date) throws {
            XCTFail("The in-memory store should have saved the payment")
        }
    }
}

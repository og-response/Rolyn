import AppIntents
import Foundation

struct LogWalletNotificationIntent: AppIntent {
    static var title: LocalizedStringResource = "Log Wallet Payment"
    static var description = IntentDescription(
        "Saves the purchase from a Wallet notification, including online payments and payments made while the phone is locked. In a Wallet notification automation, set Amount to the notification's Body, Merchant to its Subtitle and Card to its Title."
    )

    enum SetupError: Error, LocalizedError {
        case noNotification

        var errorDescription: String? {
            "Rolyn received no notification. Run Log Wallet Payment from a Wallet notification automation and set Amount to Body, Merchant to Subtitle and Card to Title."
        }
    }

    @Parameter(title: "Amount", description: "The notification body, such as “€12.50 Purchase”.", default: "")
    var amount: String
    @Parameter(title: "Merchant", default: "") var merchant: String
    @Parameter(title: "Card", default: "") var card: String

    static var parameterSummary: some ParameterSummary {
        Summary("Log Wallet payment \(\.$amount) at \(\.$merchant) with \(\.$card)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await logPayment(
            using: .shared,
            defaults: AppGroup.defaults,
            phrases: .system(),
            currencies: .forCurrentUser()
        )
        return .result()
    }

    @MainActor
    func logPayment(
        using service: ApplePayIntentService,
        defaults: UserDefaults,
        phrases: WalletNotificationPhrases,
        currencies: WalletCurrencyResolver
    ) async throws {
        guard !LastWalletNotification.isBlank(amount, merchant, card) else {
            ApplePayAutomationStatus.record(.noInput, source: .walletNotification, defaults: defaults)
            remember("Nothing received. Set Amount to Body, Merchant to Subtitle and Card to Title.", defaults: defaults)
            throw SetupError.noNotification
        }
        let outcome = WalletNotificationParser.parse(
            amount: amount, merchant: merchant, card: card, phrases: phrases, currencies: currencies
        )
        switch outcome {
        case .notAPayment:
            ApplePayAutomationStatus.record(.notAPayment, source: .walletNotification, defaults: defaults)
            remember("Not a payment: no amount in a Wallet payment format.", defaults: defaults)
        case let .skipped(reason):
            ApplePayAutomationStatus.record(.skipped, source: .walletNotification, defaults: defaults)
            remember("Skipped: \(Self.summary(of: reason)).", defaults: defaults)
        case let .purchase(value, currencyCode, payee, pass):
            ApplePayAutomationStatus.record(.received, source: .walletNotification, defaults: defaults)
            let payment = "\(value) \(currencyCode)" + (payee.isEmpty ? "" : " at \(payee)")
            do {
                let state = try await service.log(
                    amount: value, currencyCode: currencyCode, merchant: payee, card: pass, source: .walletNotification
                )
                ApplePayAutomationStatus.record(state, source: .walletNotification, defaults: defaults)
                remember(Self.summary(of: state, payment: payment, currencyCode: currencyCode), defaults: defaults)
            } catch {
                ApplePayAutomationStatus.record(.failed, source: .walletNotification, defaults: defaults)
                remember("Failed to save \(payment): \(error.localizedDescription)", defaults: defaults)
                throw error
            }
        }
    }

    private func remember(_ result: String, defaults: UserDefaults) {
        LastWalletNotification(date: Date(), amount: amount, merchant: merchant, card: card, result: result)
            .save(defaults: defaults)
    }

    private static func summary(of reason: WalletNotificationParser.SkipReason) -> String {
        switch reason {
        case .declined: "declined payment"
        case .refund: "refund"
        case .credit: "credit or top-up"
        case .withdrawal: "cash withdrawal"
        case .unsupportedCurrency: "a currency Rolyn does not support"
        }
    }

    private static func summary(
        of state: ApplePayAutomationStatus.State, payment: String, currencyCode: String
    ) -> String {
        switch state {
        case .saved: "Saved \(payment)."
        case .queued: "Received \(payment). It is saved when Rolyn opens."
        case .needsAccount: "Received \(payment). Add an account in \(currencyCode) to save it."
        case .duplicate: "Already captured by the card tap automation: \(payment)."
        default: "\(state.rawValue): \(payment)"
        }
    }
}

struct LastWalletNotification: Codable, Equatable {
    let date: Date
    let amount: String
    let merchant: String
    let card: String
    let result: String

    var receivedNothing: Bool { Self.isBlank(amount, merchant, card) }

    static func isBlank(_ fields: String...) -> Bool {
        fields.allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private static let key = "applepay.lastWalletNotification.v1"

    static func load(defaults: UserDefaults = AppGroup.defaults) -> Self? {
        try? SecureStorage.getEncryptedThrowing(Self.self, forKey: key, defaults: defaults)
    }

    static func erase(defaults: UserDefaults = AppGroup.defaults) {
        defaults.removeObject(forKey: key)
    }

    func save(defaults: UserDefaults = AppGroup.defaults) {
        try? SecureStorage.setEncryptedThrowing(self, forKey: Self.key, defaults: defaults)
    }
}

extension WalletNotificationPhrases {
    private static let passKitKeys: [(WritableKeyPath<WalletNotificationPhrases, [String]>, String)] = [
        (\.purchase, "PURCHASE_TRANSACTION_NOTIFICATION_TITLE_FORMAT"),
        (\.refund, "REFUND_TRANSACTION_NOTIFICATION_TITLE_FORMAT"),
        (\.credit, "DEPOSIT_TRANSACTION_NOTIFICATION_TITLE_FORMAT"),
        (\.withdrawal, "WITHDRAWAL_TRANSACTION_NOTIFICATION_TITLE_FORMAT"),
        (\.declined, "PAYMENT_TRANSACTION_DECLINED"),
    ]

    // Wallet writes payment notifications with PassKit's strings in the system language;
    // the bundle sits next to Foundation, so it is read without linking PassKit.
    static func system(languages: [String] = Locale.preferredLanguages) -> WalletNotificationPhrases {
        let frameworks = Bundle(for: NSString.self).bundleURL.deletingLastPathComponent()
        var phrases = WalletNotificationPhrases()
        var readsSystemLanguage = false
        if let passKit = Bundle(url: frameworks.appendingPathComponent("PassKit.framework")) {
            for (index, language) in languages.prefix(3).enumerated() {
                guard let localization = Bundle.preferredLocalizations(
                        from: passKit.localizations, forPreferences: [language]
                      ).first,
                      let url = passKit.url(
                        forResource: "Payment_Localizable", withExtension: "strings",
                        subdirectory: nil, localization: localization
                      ),
                      let table = NSDictionary(contentsOf: url) as? [String: Any] else { continue }
                var loaded = WalletNotificationPhrases()
                for (path, key) in passKitKeys {
                    if let value = table[key] as? String { loaded[keyPath: path] = [value] }
                }
                if index == 0 { readsSystemLanguage = !loaded.purchase.isEmpty }
                phrases = phrases.merging(loaded)
            }
        }
        phrases = phrases.merging(.english)
        phrases.acceptsBareAmounts = !readsSystemLanguage
        return phrases
    }
}

extension WalletCurrencyResolver {
    static func forCurrentUser() -> WalletCurrencyResolver {
        var locales: [Locale] = []
        if let language = Locale.preferredLanguages.first {
            var components = Locale.Components(identifier: language)
            components.region = Locale.current.region ?? components.region
            locales.append(Locale(components: components))
        }
        locales.append(.current)
        return WalletCurrencyResolver(locales: locales)
    }
}

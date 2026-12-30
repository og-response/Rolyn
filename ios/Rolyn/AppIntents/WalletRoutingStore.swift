import Foundation

/// Match formatting shared by Wallet pass titles and Transaction card labels.
/// The card name and every digit remain part of its identity.
enum ApplePayCardIdentity {
    static func normalized(_ rawValue: String?) -> String? {
        guard let rawValue else { return nil }
        var value = rawValue.folding(options: [.caseInsensitive, .widthInsensitive],
                                     locale: Locale(identifier: "en_US_POSIX")).lowercased()
        value = value.replacingOccurrences(
            of: #"\bending\s+(?:in|with)\s+(?=[0-9]{4}\b)"#,
            with: "", options: .regularExpression
        )
        value = value.replacingOccurrences(of: #"[^\p{L}\p{N}]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}

/// The automation's destination is separate from the account currently shown
/// on Home. Its preferred account may fall back within this workspace when a
/// payment reports another currency.
struct WalletRoutingDestination: Codable, Sendable, Equatable {
    var workspaceId: UUID
    var accountId: UUID?
}

enum WalletRoutingStore {
    private static let key = "applepay.walletDestination.v1"

    static func load(defaults: UserDefaults = AppGroup.defaults) -> WalletRoutingDestination? {
        try? loadThrowing(defaults: defaults)
    }

    static func loadThrowing(defaults: UserDefaults = AppGroup.defaults) throws -> WalletRoutingDestination? {
        try SecureStorage.getEncryptedThrowing(WalletRoutingDestination.self, forKey: key, defaults: defaults)
    }

    static func save(_ destination: WalletRoutingDestination?, defaults: UserDefaults = AppGroup.defaults) throws {
        guard let destination else { erase(defaults: defaults); return }
        try SecureStorage.setEncryptedThrowing(destination, forKey: key, defaults: defaults)
    }

    static func erase(defaults: UserDefaults = AppGroup.defaults) {
        defaults.removeObject(forKey: key)
    }
}

/// Capture routing before any store/AI work suspends. Delayed entries use this
/// snapshot even if Home selection or a card rule changes before the retry.
struct ApplePayRoutingSnapshot: Codable, Sendable, Equatable {
    var preferences: ApplePayRoutingPreferences
    var cardRule: CardRule?
    var cardRuleLookupPending: Bool? = nil
    var categoryNamespace: UUID? = nil
}

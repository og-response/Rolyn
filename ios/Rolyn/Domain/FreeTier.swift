import Foundation
import Security

enum FreeTier {
    enum Feature: String {
        case scan, voice
    }

    static let uses = 5
    static let workspaces = 2
    static let accounts = 5
    static let recurringPayments = 2
    static let cardRules = 3

    @MainActor static var isPro: () -> Bool = { RevenueCatManager.shared.hasPro }
    @MainActor static var hasSubscription: () -> Bool = { RevenueCatManager.shared.hasSubscription }

    @MainActor static func isUnlimited(_ feature: Feature) -> Bool {
        feature == .voice ? hasSubscription() : isPro()
    }

    static func canUse(_ feature: Feature, defaults: UserDefaults = .standard) -> Bool {
        used(feature, defaults: defaults) < uses
    }

    static func consume(_ feature: Feature, defaults: UserDefaults = .standard) {
        let count = used(feature, defaults: defaults) + 1
        defaults.set(count, forKey: key(feature))
        if defaults == .standard { Keychain.set(count, for: key(feature)) }
    }

    static func used(_ feature: Feature, defaults: UserDefaults = .standard) -> Int {
        let local = defaults.integer(forKey: key(feature))
        guard defaults == .standard else { return local }
        return max(local, Keychain.get(key(feature)))
    }

    @MainActor static func canAddCardRule(activeRules: Int) -> Bool {
        isPro() || activeRules < cardRules
    }

    private static func key(_ feature: Feature) -> String { "freeTier.\(feature.rawValue)" }

    private enum Keychain {
        static func get(_ account: String) -> Int {
            var result: AnyObject?
            let status = SecItemCopyMatching(query(account).merging([
                kSecReturnData as String: true,
                kSecMatchLimit as String: kSecMatchLimitOne,
            ]) { $1 } as CFDictionary, &result)
            guard status == errSecSuccess, let data = result as? Data else { return 0 }
            return Int(String(decoding: data, as: UTF8.self)) ?? 0
        }

        static func set(_ value: Int, for account: String) {
            let data = Data(String(value).utf8)
            let status = SecItemUpdate(query(account) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
            guard status == errSecItemNotFound else { return }
            SecItemAdd(query(account).merging([
                kSecValueData as String: data,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            ]) { $1 } as CFDictionary, nil)
        }

        private static func query(_ account: String) -> [String: Any] {
            [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: "com.ostinos.rolyn.freeTier",
                kSecAttrAccount as String: account,
            ]
        }
    }
}

extension StatsPeriod {
    var isFree: Bool {
        switch self {
        case .today, .yesterday, .thisWeek, .last7Days, .last30Days, .thisMonth: true
        default: false
        }
    }
}

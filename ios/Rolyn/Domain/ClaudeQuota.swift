import Foundation
import Security

/// Claude answers per calendar day. The count lives in the Keychain, which
/// survives deleting the app, and the clock can only move forward, so setting
/// the date back does not refill the day.
struct ClaudeQuota: Sendable {
    static let dailyLimit = 20

    struct State: Codable, Equatable {
        var day: Date
        var used: Int
        var lastSeen: Date
    }

    var limit = Self.dailyLimit
    var calendar = Calendar.current
    var load: @Sendable () -> State? = { Keychain.load() }
    var save: @Sendable (State) -> Void = { Keychain.save($0) }

    func remaining(now: Date = .now) -> Int {
        max(0, limit - current(now).used)
    }

    /// Records one answered message. Call it only after Claude has answered,
    /// so a failed request does not cost the user a message.
    func consume(now: Date = .now) {
        var state = current(now)
        state.used += 1
        save(state)
    }

    private func current(_ now: Date) -> State {
        let stored = load()
        // A clock set back is treated as the latest time seen.
        let now = max(now, stored?.lastSeen ?? now)
        let today = calendar.startOfDay(for: now)
        guard let stored, stored.day == today else { return State(day: today, used: 0, lastSeen: now) }
        return State(day: stored.day, used: stored.used, lastSeen: now)
    }

    private enum Keychain {
        static func load() -> State? {
            var result: AnyObject?
            let status = SecItemCopyMatching(query.merging([
                kSecReturnData as String: true,
                kSecMatchLimit as String: kSecMatchLimitOne,
            ]) { $1 } as CFDictionary, &result)
            guard status == errSecSuccess, let data = result as? Data else { return nil }
            return try? JSONDecoder().decode(State.self, from: data)
        }

        static func save(_ state: State) {
            guard let data = try? JSONEncoder().encode(state) else { return }
            let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
            guard status == errSecItemNotFound else { return }
            SecItemAdd(query.merging([
                kSecValueData as String: data,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            ]) { $1 } as CFDictionary, nil)
        }

        private static let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.ostinos.rolyn.claudeQuota",
            kSecAttrAccount as String: "daily",
        ]
    }
}

import Foundation
import Security

struct OlynConnectionStore: Sendable {
    static let usesOwnKey = "olynUsesOwnKey"
    static var isSupported: Bool {
        guard #available(iOS 27.0, *) else { return false }
        return true
    }

    var load: @Sendable () -> OlynConnection?
    var save: @Sendable (OlynConnection) throws -> Void
    var erase: @Sendable () -> Void

    @MainActor static let current = ProcessInfo.processInfo.arguments.contains("--ui-testing") ? memory() : keychain()

    func connection(_ defaults: UserDefaults = .standard) -> OlynConnection? {
        guard defaults.object(forKey: Self.usesOwnKey) != nil else {
            erase()
            return nil
        }
        return load()
    }

    func active(_ defaults: UserDefaults = .standard) -> OlynConnection? {
        guard let connection = connection(defaults), defaults.bool(forKey: Self.usesOwnKey) else { return nil }
        return connection
    }

    func connect(_ connection: OlynConnection, _ defaults: UserDefaults = .standard) throws {
        try save(connection)
        defaults.set(true, forKey: Self.usesOwnKey)
    }

    func remove(_ defaults: UserDefaults = .standard) {
        erase()
        defaults.removeObject(forKey: Self.usesOwnKey)
    }

    static func memory() -> Self {
        let box = Box()
        return Self(load: { box.value }, save: { box.value = $0 }, erase: { box.value = nil })
    }

    static func keychain(service: String = "com.ostinos.rolyn.olynConnection") -> Self {
        let item = KeychainItem(service: service)
        return Self(
            load: { item.read().flatMap { try? JSONDecoder().decode(OlynConnection.self, from: $0) } },
            save: { try item.write(JSONEncoder().encode($0)) },
            erase: { item.delete() }
        )
    }

    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: OlynConnection?
        var value: OlynConnection? {
            get { lock.withLock { stored } }
            set { lock.withLock { stored = newValue } }
        }
    }

    private struct KeychainItem: Sendable {
        let service: String

        private var query: [String: Any] {
            [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: "connection",
                kSecUseDataProtectionKeychain as String: true,
            ]
        }

        func read() -> Data? {
            var result: AnyObject?
            let status = SecItemCopyMatching(query.merging([
                kSecReturnData as String: true,
                kSecMatchLimit as String: kSecMatchLimitOne,
            ]) { $1 } as CFDictionary, &result)
            return status == errSecSuccess ? result as? Data : nil
        }

        func write(_ data: Data) throws {
            let values: [String: Any] = [
                kSecValueData as String: data,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            ]
            var status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
            if status == errSecItemNotFound {
                status = SecItemAdd(query.merging(values) { $1 } as CFDictionary, nil)
            }
            guard status == errSecSuccess else { throw SecureStorageError.keychainWriteFailed(status) }
        }

        func delete() { SecItemDelete(query as CFDictionary) }
    }
}

import Foundation
import CryptoKit
import Security

enum SecureStorageError: Error, Equatable {
    case keychainReadFailed(OSStatus)
    case keychainWriteFailed(OSStatus)
    case invalidMasterKey
    case missingMasterKey
    case encodingFailed
}

/// A narrow seam keeps the Keychain lifecycle testable without weakening the
/// public compatibility wrappers below.
protocol SecureStorageKeyStore {
    func load() throws -> Data?
    func add(_ data: Data) throws
}

private struct KeychainMasterKeyStore: SecureStorageKeyStore {
    private let account = "com.rolyn.app.encryptionKey.v1"
    private let service = "com.rolyn.app.keystore"

    func load() throws -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: account,
            kSecAttrService as String: service,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseDataProtectionKeychain as String: true,
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data else {
                throw SecureStorageError.invalidMasterKey
            }
            return data
        case errSecItemNotFound:
            return nil
        default:
            throw SecureStorageError.keychainReadFailed(status)
        }
    }

    func add(_ data: Data) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: account,
            kSecAttrService as String: service,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecUseDataProtectionKeychain as String: true,
        ]

        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw SecureStorageError.keychainWriteFailed(status)
        }
    }
}

enum SecureStorage {
    private static let masterKeyByteCount = 32
    /// The production adapter is stateless. Constructing its tiny value on use
    /// avoids publishing a non-Sendable existential as global shared state.
    private static var keyStore: any SecureStorageKeyStore { KeychainMasterKeyStore() }

    // MARK: - Key Management

    private static func key(from data: Data) throws -> SymmetricKey {
        guard data.count == masterKeyByteCount else {
            throw SecureStorageError.invalidMasterKey
        }
        return SymmetricKey(data: data)
    }

    private static func getOrCreateMasterKey(
        using store: any SecureStorageKeyStore
    ) throws -> SymmetricKey {
        if let existing = try store.load() {
            return try key(from: existing)
        }

        let generated = SymmetricKey(size: .bits256)
        let bytes = generated.withUnsafeBytes { Data($0) }
        do {
            // SecItemAdd is the atomic operation. Never delete a working key:
            // ciphertext written under it would become permanently unreadable.
            try store.add(bytes)
            return generated
        } catch SecureStorageError.keychainWriteFailed(let status)
            where status == errSecDuplicateItem {
            // Another concurrent caller won the create race. Use its durable
            // key rather than the unpersisted key generated above.
            guard let winner = try store.load() else {
                throw SecureStorageError.keychainWriteFailed(status)
            }
            return try key(from: winner)
        }
    }

    private static func existingMasterKey(
        using store: any SecureStorageKeyStore
    ) throws -> SymmetricKey {
        guard let existing = try store.load() else {
            throw SecureStorageError.missingMasterKey
        }
        return try key(from: existing)
    }

    // MARK: - AES-GCM Encryption / Decryption

    static func encryptThrowing(_ plaintext: Data) throws -> Data {
        try encryptThrowing(plaintext, keyStore: keyStore)
    }

    static func encryptThrowing(
        _ plaintext: Data,
        keyStore: any SecureStorageKeyStore
    ) throws -> Data {
        let key = try getOrCreateMasterKey(using: keyStore)
        let sealedBox = try AES.GCM.seal(plaintext, using: key)
        guard let combined = sealedBox.combined else {
            throw SecureStorageError.encodingFailed
        }
        return combined
    }

    static func decryptThrowing(_ combinedCiphertext: Data) throws -> Data {
        try decryptThrowing(combinedCiphertext, keyStore: keyStore)
    }

    static func decryptThrowing(
        _ combinedCiphertext: Data,
        keyStore: any SecureStorageKeyStore
    ) throws -> Data {
        // Decryption must not silently manufacture a new key when Keychain is
        // missing or unavailable; doing so hides the real recovery condition.
        let key = try existingMasterKey(using: keyStore)
        let sealedBox = try AES.GCM.SealedBox(combined: combinedCiphertext)
        return try AES.GCM.open(sealedBox, using: key)
    }

    /// Compatibility API retained for current callers. New write paths can use
    /// the throwing variants to surface Keychain failures to their UI.
    static func encrypt(_ plaintext: Data) -> Data? {
        try? encryptThrowing(plaintext)
    }

    static func decrypt(_ combinedCiphertext: Data) -> Data? {
        try? decryptThrowing(combinedCiphertext)
    }

    // MARK: - Codable & UserDefaults Integration

    static func setEncryptedThrowing<T: Encodable>(
        _ value: T,
        forKey key: String,
        defaults: UserDefaults = .standard
    ) throws {
        let encoded: Data
        do {
            encoded = try JSONEncoder().encode(value)
        } catch {
            throw SecureStorageError.encodingFailed
        }
        defaults.set(try encryptThrowing(encoded), forKey: key)
    }

    static func setEncrypted<T: Encodable>(
        _ value: T,
        forKey key: String,
        defaults: UserDefaults = .standard
    ) {
        try? setEncryptedThrowing(value, forKey: key, defaults: defaults)
    }

    static func getEncrypted<T: Codable>(
        _ type: T.Type,
        forKey key: String,
        defaults: UserDefaults = .standard
    ) -> T? {
        try? getEncryptedThrowing(type, forKey: key, defaults: defaults)
    }

    /// Reads encrypted values and migrates a legacy plaintext value only after
    /// its ciphertext has been durably written. If the Keychain is unavailable,
    /// the error is propagated so callers do not silently keep writing plaintext.
    static func getEncryptedThrowing<T: Codable>(
        _ type: T.Type,
        forKey key: String,
        defaults: UserDefaults = .standard
    ) throws -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }

        if let plaintext = decrypt(data) {
            return try JSONDecoder().decode(T.self, from: plaintext)
        }

        let legacy = try JSONDecoder().decode(T.self, from: data)
        try setEncryptedThrowing(legacy, forKey: key, defaults: defaults)
        return legacy
    }

    static func setStringThrowing(
        _ value: String,
        forKey key: String,
        defaults: UserDefaults = .standard
    ) throws {
        guard let data = value.data(using: .utf8) else {
            throw SecureStorageError.encodingFailed
        }
        defaults.set(try encryptThrowing(data), forKey: key)
    }

    static func setString(
        _ value: String,
        forKey key: String,
        defaults: UserDefaults = .standard
    ) {
        try? setStringThrowing(value, forKey: key, defaults: defaults)
    }

    static func getString(
        forKey key: String,
        defaults: UserDefaults = .standard
    ) -> String? {
        guard let data = defaults.data(forKey: key) else {
            if let rawString = defaults.string(forKey: key) {
                setString(rawString, forKey: key, defaults: defaults)
                return rawString
            }
            return nil
        }

        guard let plaintext = decrypt(data) else { return nil }
        return String(data: plaintext, encoding: .utf8)
    }

    static func remove(forKey key: String, defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
    }
}

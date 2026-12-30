import XCTest
import Security
@testable import Rolyn

final class SecureStorageTests: XCTestCase {

    struct SampleData: Codable, Equatable {
        var id: String
        var balanceMinor: Int
        var title: String
    }

    func testEncryptAndDecryptBytes() {
        let plaintext = "fixture payload".data(using: .utf8)!
        guard let ciphertext = SecureStorage.encrypt(plaintext) else {
            XCTFail("Encryption failed")
            return
        }

        XCTAssertNotEqual(plaintext, ciphertext, "Ciphertext must not match plaintext")

        guard let decrypted = SecureStorage.decrypt(ciphertext) else {
            XCTFail("Decryption failed")
            return
        }

        XCTAssertEqual(plaintext, decrypted, "Decrypted data must match original plaintext")
    }

    func testSetAndGetEncryptedCodable() {
        let suiteName = "test.Rolyn.securestorage.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let sample = SampleData(id: "acc_1", balanceMinor: 500_000, title: "Main Wallet")
        let key = "sample.key"

        SecureStorage.setEncrypted(sample, forKey: key, defaults: defaults)

        // Verify that raw data in UserDefaults is not plain JSON containing "Main Wallet"
        if let rawData = defaults.data(forKey: key),
           let rawString = String(data: rawData, encoding: .utf8) {
            XCTAssertFalse(rawString.contains("Main Wallet"), "Raw data in UserDefaults must be encrypted")
            XCTAssertFalse(rawString.contains("500000"), "Financial numbers must not appear in plaintext in UserDefaults")
        }

        // Decrypt and verify
        let retrieved = SecureStorage.getEncrypted(SampleData.self, forKey: key, defaults: defaults)
        XCTAssertEqual(retrieved, sample)
    }

    func testEncryptedStringStorage() {
        let suiteName = "test.Rolyn.securestorage.string.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let secretName = "Alice Private User"
        let key = "user.name"

        SecureStorage.setString(secretName, forKey: key, defaults: defaults)

        // Raw UserDefaults must not contain "Alice Private User"
        if let rawData = defaults.data(forKey: key),
           let rawString = String(data: rawData, encoding: .utf8) {
            XCTAssertFalse(rawString.contains("Alice"), "Plain string must not appear in UserDefaults")
        }

        let retrieved = SecureStorage.getString(forKey: key, defaults: defaults)
        XCTAssertEqual(retrieved, secretName)
    }

    func testHomeSnapshotEncryptedStorage() {
        let snapshot = HomeSnapshot(
            workspaceId: UUID(),
            accountId: UUID(),
            balanceText: "$1,234.56",
            chartValues: [1000, 1200, 1500],
            chartStartDay: Date(),
            updatedAt: Date()
        )

        HomeSnapshotCache.save(snapshot)
        let loaded = HomeSnapshotCache.load()

        XCTAssertNotNil(loaded)
        XCTAssertEqual(loaded?.balanceText, "$1,234.56")
        XCTAssertEqual(loaded?.chartValues, [1000, 1200, 1500])

        HomeSnapshotCache.clear()
        XCTAssertNil(HomeSnapshotCache.load())
    }

    func testKeychainWriteFailureNeverReturnsEphemeralCiphertext() {
        let store = TestKeyStore()
        store.addError = .keychainWriteFailed(errSecAuthFailed)

        XCTAssertThrowsError(
            try SecureStorage.encryptThrowing(Data("secret".utf8), keyStore: store)
        ) { error in
            XCTAssertEqual(error as? SecureStorageError, .keychainWriteFailed(errSecAuthFailed))
        }
        XCTAssertNil(store.data)
    }

    func testConcurrentCreateRaceUsesPersistedWinner() throws {
        let winner = Data(repeating: 0xA7, count: 32)
        let store = TestKeyStore()
        store.duplicateWinner = winner

        let plaintext = Data("durable ciphertext".utf8)
        let encrypted = try SecureStorage.encryptThrowing(plaintext, keyStore: store)

        XCTAssertEqual(store.data, winner)
        XCTAssertEqual(
            try SecureStorage.decryptThrowing(encrypted, keyStore: store),
            plaintext
        )
    }

    func testKeychainReadFailureDoesNotAttemptKeyReplacement() {
        let store = TestKeyStore()
        store.loadError = .keychainReadFailed(errSecInteractionNotAllowed)

        XCTAssertThrowsError(
            try SecureStorage.encryptThrowing(Data("secret".utf8), keyStore: store)
        )
        XCTAssertEqual(store.addCount, 0)
    }

    func testDecryptWithMissingKeyDoesNotCreateOne() {
        let store = TestKeyStore()

        XCTAssertThrowsError(
            try SecureStorage.decryptThrowing(Data(repeating: 0, count: 32), keyStore: store)
        ) { error in
            XCTAssertEqual(error as? SecureStorageError, .missingMasterKey)
        }
        XCTAssertEqual(store.addCount, 0)
    }
}

private final class TestKeyStore: SecureStorageKeyStore {
    var data: Data?
    var loadError: SecureStorageError?
    var addError: SecureStorageError?
    var duplicateWinner: Data?
    private(set) var addCount = 0

    func load() throws -> Data? {
        if let loadError { throw loadError }
        return data
    }

    func add(_ data: Data) throws {
        addCount += 1
        if let winner = duplicateWinner {
            self.data = winner
            duplicateWinner = nil
            throw SecureStorageError.keychainWriteFailed(errSecDuplicateItem)
        }
        if let addError { throw addError }
        self.data = data
    }
}

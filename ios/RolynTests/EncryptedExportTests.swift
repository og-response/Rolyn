import XCTest
import CryptoKit
import CommonCrypto
@testable import Rolyn

final class EncryptedExportTests: XCTestCase {

    func testEncryptAndDecryptExportPayload() throws {
        let originalCSV = """
        Date,Type,Amount,Currency,Wallet,Category,Comment
        2026-08-15,expense,150.00,PLN,Main,Groceries,Weekly food
        """
        let payload = Data(originalCSV.utf8)
        let password = "SuperSecurePassword123!"

        let encrypted = try EncryptedExportService.encrypt(data: payload, password: password)

        XCTAssertTrue(EncryptedExportService.isEncryptedBackup(encrypted), "Export must have valid backup magic header")
        XCTAssertNotEqual(encrypted, payload)

        let decrypted = try EncryptedExportService.decrypt(data: encrypted, password: password)
        let decryptedString = String(data: decrypted, encoding: .utf8)

        XCTAssertEqual(decryptedString, originalCSV)
    }

    func testPasswordTypedWithDecomposedAccentsStillOpensTheFile() throws {
        let composed = "Zażółć gęślą 2026"
        let decomposed = composed.decomposedStringWithCanonicalMapping
        XCTAssertNotEqual(Array(composed.utf8), Array(decomposed.utf8))
        let payload = Data("Date,Amount\n2026-01-01,-5\n".utf8)

        let encrypted = try EncryptedExportService.encrypt(data: payload, password: composed)
        XCTAssertEqual(try EncryptedExportService.decrypt(data: encrypted, password: decomposed), payload)

        let plan = try TransactionImporter.parse(
            csv: try CSVTextDecoder.decode(try EncryptedExportService.decrypt(data: encrypted, password: composed))
        )
        XCTAssertEqual(plan.rows.count, 1, "an unlocked export goes through the ordinary CSV import")
    }

    func testDecryptionWithWrongPasswordFails() throws {
        let payload = Data("fixture export payload".utf8)
        let password = "CorrectPassword123"
        let wrongPassword = "WrongPassword456"

        let encrypted = try EncryptedExportService.encrypt(data: payload, password: password)

        XCTAssertThrowsError(try EncryptedExportService.decrypt(data: encrypted, password: wrongPassword)) { error in
            guard let cryptoError = error as? EncryptedExportService.ExportCryptoError else {
                XCTFail("Expected ExportCryptoError, got \(error)")
                return
            }
            XCTAssertEqual(cryptoError, .invalidPasswordOrCorruptedData)
        }
    }

    func testDecryptionOfCorruptedDataFails() {
        var corrupted = "Rolyn_ENC_V1".data(using: .utf8)!
        corrupted.append(Data(repeating: 0x42, count: 64))

        XCTAssertThrowsError(try EncryptedExportService.decrypt(data: corrupted, password: "test"))
    }

    // MARK: - Header versioning

    /// New exports carry the iteration count, so it can be raised again later
    /// without any file written today becoming unreadable.
    func testNewBackupsCarryIterationCountInHeader() throws {
        let encrypted = try EncryptedExportService.encrypt(
            data: Data("payload".utf8),
            password: "SuperSecurePassword123!"
        )

        XCTAssertEqual(encrypted.prefix(12), Data("Rolyn_ENC_V2".utf8))
        let rounds = encrypted.subdata(in: 12..<16).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        XCTAssertEqual(rounds, 600_000)
    }

    /// The whole point of versioning the header: a backup written by the old
    /// build, with 100 000 rounds and no count in the file, still opens.
    func testLegacyV1BackupStillDecrypts() throws {
        let payload = Data("legacy backup payload".utf8)
        let password = "CorrectPassword123"
        let salt = Data((0..<16).map { UInt8($0) })

        let key = try Self.legacyKey(password: password, salt: salt, rounds: 100_000)
        let sealed = try AES.GCM.seal(payload, using: key)

        var legacy = Data("Rolyn_ENC_V1".utf8)
        legacy.append(salt)
        legacy.append(try XCTUnwrap(sealed.combined))

        XCTAssertTrue(EncryptedExportService.isEncryptedBackup(legacy))
        XCTAssertEqual(
            try EncryptedExportService.decrypt(data: legacy, password: password),
            payload
        )
    }

    /// The header comes from the file, so it is attacker-controlled: a count
    /// low enough to make brute force cheap must be refused outright.
    func testImplausibleIterationCountIsRejected() throws {
        var tampered = try EncryptedExportService.encrypt(
            data: Data("payload".utf8),
            password: "SuperSecurePassword123!"
        )
        tampered.replaceSubrange(12..<16, with: [0, 0, 0, 1])

        XCTAssertThrowsError(
            try EncryptedExportService.decrypt(data: tampered, password: "SuperSecurePassword123!")
        ) { error in
            XCTAssertEqual(
                error as? EncryptedExportService.ExportCryptoError,
                .invalidHeader
            )
        }
    }

    /// PBKDF2-HMAC-SHA256 exactly as the V1 build derived it.
    private static func legacyKey(
        password: String,
        salt: Data,
        rounds: UInt32
    ) throws -> SymmetricKey {
        let passwordData = Data(password.utf8)
        var derived = Data(count: 32)
        let length = derived.count
        let status = derived.withUnsafeMutableBytes { derivedBytes in
            salt.withUnsafeBytes { saltBytes in
                passwordData.withUnsafeBytes { passwordBytes in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passwordBytes.baseAddress?.assumingMemoryBound(to: Int8.self),
                        passwordData.count,
                        saltBytes.baseAddress?.assumingMemoryBound(to: UInt8.self),
                        salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        rounds,
                        derivedBytes.baseAddress?.assumingMemoryBound(to: UInt8.self),
                        length
                    )
                }
            }
        }
        guard status == kCCSuccess else {
            throw EncryptedExportService.ExportCryptoError.keyDerivationFailed
        }
        return SymmetricKey(data: derived)
    }
}

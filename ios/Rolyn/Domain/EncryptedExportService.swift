import Foundation
import CryptoKit
import CommonCrypto

enum EncryptedExportService {

    enum ExportCryptoError: Error, LocalizedError {
        case keyDerivationFailed
        case encryptionFailed
        case decryptionFailed
        case invalidHeader
        case invalidPasswordOrCorruptedData

        var errorDescription: String? {
            switch self {
            case .keyDerivationFailed:
                "Failed to derive cryptographic key from the password."
            case .encryptionFailed:
                "Failed to encrypt export payload."
            case .decryptionFailed:
                "Failed to decrypt file."
            case .invalidHeader:
                "This isn't an encrypted Rolyn export."
            case .invalidPasswordOrCorruptedData:
                "Wrong password, or the file is damaged."
            }
        }
    }

    // V1 layout: magic | salt(16) | AES-GCM combined, with the iteration count
    // fixed in code. V2 writes the count into the header, so it can be raised
    // again later and every backup ever written still opens.
    private static let magicV1 = "Rolyn_ENC_V1".data(using: .utf8)!
    private static let magicV2 = "Rolyn_ENC_V2".data(using: .utf8)!
    private static let magicSize = 12
    private static let roundsSize = 4
    private static let saltSize = 16
    /// Smallest AES-GCM envelope: 12-byte nonce + 16-byte tag.
    private static let minimumSealedSize = 28

    /// OWASP guidance for PBKDF2-HMAC-SHA256. A backup holds the whole
    /// financial history and travels off-device, so the only thing standing
    /// between a stolen file and the data is the cost of one derivation.
    private static let pbkdf2Rounds: UInt32 = 600_000
    /// What V1 files were written with.
    private static let legacyRounds: UInt32 = 100_000
    /// A header is attacker-controlled input: refuse counts that are too weak
    /// to be genuine or so large the derivation would never finish.
    private static let acceptedRounds: ClosedRange<UInt32> = 10_000...2_000_000

    static func isEncryptedBackup(_ data: Data) -> Bool {
        guard data.count >= magicSize else { return false }
        let header = data.prefix(magicSize)
        return header == magicV1 || header == magicV2
    }

    static func encrypt(data: Data, password: String) throws -> Data {
        guard !password.isEmpty else { throw ExportCryptoError.keyDerivationFailed }

        var salt = Data(count: saltSize)
        let saltStatus = salt.withUnsafeMutableBytes {
            SecRandomCopyBytes(kSecRandomDefault, saltSize, $0.baseAddress!)
        }
        guard saltStatus == errSecSuccess else { throw ExportCryptoError.encryptionFailed }

        let symmetricKey = try deriveKey(from: normalized(password), salt: salt, rounds: pbkdf2Rounds)

        do {
            let sealedBox = try AES.GCM.seal(data, using: symmetricKey)
            guard let combined = sealedBox.combined else { throw ExportCryptoError.encryptionFailed }

            var output = Data()
            output.append(magicV2)
            output.append(bigEndianBytes(pbkdf2Rounds))
            output.append(salt)
            output.append(combined)
            return output
        } catch {
            throw ExportCryptoError.encryptionFailed
        }
    }

    static func decrypt(data: Data, password: String) throws -> Data {
        guard isEncryptedBackup(data) else { throw ExportCryptoError.invalidHeader }
        let isV2 = data.prefix(magicSize) == magicV2

        let saltStart = magicSize + (isV2 ? roundsSize : 0)
        guard data.count > saltStart + saltSize + minimumSealedSize else {
            throw ExportCryptoError.invalidPasswordOrCorruptedData
        }

        let rounds: UInt32
        if isV2 {
            rounds = readBigEndian(data, at: magicSize)
            guard acceptedRounds.contains(rounds) else { throw ExportCryptoError.invalidHeader }
        } else {
            rounds = legacyRounds
        }

        let saltEnd = saltStart + saltSize
        let salt = data.subdata(in: saltStart..<saltEnd)
        let payload = data.subdata(in: saltEnd..<data.count)

        // Files written before passwords were normalized used the text exactly as typed.
        for candidate in Set([normalized(password), password]) {
            let symmetricKey = try deriveKey(from: candidate, salt: salt, rounds: rounds)
            if let sealedBox = try? AES.GCM.SealedBox(combined: payload),
               let decryptedData = try? AES.GCM.open(sealedBox, using: symmetricKey) {
                return decryptedData
            }
        }
        throw ExportCryptoError.invalidPasswordOrCorruptedData
    }

    /// "é" typed as one character or as e plus an accent has to derive the same key.
    private static func normalized(_ password: String) -> String {
        password.precomposedStringWithCanonicalMapping
    }

    private static func bigEndianBytes(_ value: UInt32) -> Data {
        Data([
            UInt8(truncatingIfNeeded: value >> 24),
            UInt8(truncatingIfNeeded: value >> 16),
            UInt8(truncatingIfNeeded: value >> 8),
            UInt8(truncatingIfNeeded: value),
        ])
    }

    private static func readBigEndian(_ data: Data, at offset: Int) -> UInt32 {
        let bytes = [UInt8](data.subdata(in: offset..<(offset + roundsSize)))
        return (UInt32(bytes[0]) << 24) | (UInt32(bytes[1]) << 16)
            | (UInt32(bytes[2]) << 8) | UInt32(bytes[3])
    }

    // MARK: - PBKDF2 Key Derivation

    private static func deriveKey(
        from password: String,
        salt: Data,
        rounds: UInt32
    ) throws -> SymmetricKey {
        guard let passwordData = password.data(using: .utf8) else {
            throw ExportCryptoError.keyDerivationFailed
        }

        var derivedKeyData = Data(count: 32) // 256-bit key
        let derivedKeyLength = derivedKeyData.count
        let status = derivedKeyData.withUnsafeMutableBytes { derivedKeyBytes in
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
                        derivedKeyBytes.baseAddress?.assumingMemoryBound(to: UInt8.self),
                        derivedKeyLength
                    )
                }
            }
        }

        guard status == kCCSuccess else {
            throw ExportCryptoError.keyDerivationFailed
        }

        return SymmetricKey(data: derivedKeyData)
    }
}

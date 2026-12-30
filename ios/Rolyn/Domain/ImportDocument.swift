import Foundation

/// One dispatch path for both picked files and unlocked payloads. Extensions
/// are hints: a renamed backup must still be treated as a backup.
enum ImportDocument {
    enum Content: Sendable {
        case encrypted(Data)
        case backup(BackupArchive)
        case transactions(ImportPlan)
    }

    enum ReadError: Error, LocalizedError {
        case unsupported(String)

        var errorDescription: String? {
            switch self {
            case .unsupported(let detail):
                "This file format can't be imported. \(detail) Supported files: Rolyn backups and exports, CSV, TSV, XLSX, JSON, OFX/QFX and QIF."
            }
        }
    }

    static let maximumBytes = BackupArchive.maximumEncodedBytes

    static func read(at url: URL, defaults: ImportDefaults, encoding: CSVTextDecoder.Encoding = .automatic) throws -> Content {
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        var result: Result<Content, Error> = .failure(CocoaError(.fileReadUnknown))
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { coordinatedURL in
            result = Result {
                let data = try ImportFileReader.readData(at: coordinatedURL, maximumBytes: maximumBytes, kind: "import")
                return try parse(data: data, fileName: url.lastPathComponent, defaults: defaults, sourceURL: coordinatedURL, encoding: encoding)
            }
        }
        if let coordinationError { throw coordinationError }
        return try result.get()
    }

    static func parse(
        data: Data,
        fileName: String,
        defaults: ImportDefaults = ImportDefaults(),
        sourceURL: URL? = nil,
        encoding: CSVTextDecoder.Encoding = .automatic
    ) throws -> Content {
        guard data.count <= maximumBytes else {
            throw ImportResourceError.fileTooLarge(kind: "import", maximumBytes: maximumBytes)
        }
        guard !data.isEmpty else { throw TransactionImporter.ImportError.emptyFile }
        let ext = (fileName as NSString).pathExtension.lowercased()
        if data.starts(with: Data("Rolyn_ENC_".utf8)) {
            guard EncryptedExportService.isEncryptedBackup(data) else {
                throw ReadError.unsupported("This encrypted file needs a newer version of Rolyn.")
            }
            return .encrypted(data)
        }
        if data.starts(with: Data("SQLite format 3\0".utf8)) {
            if let sourceURL {
                return .transactions(try StoreBackupImporter.parse(at: sourceURL))
            }
            let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".store")
            try data.write(to: temporary, options: .atomic)
            defer { try? FileManager.default.removeItem(at: temporary) }
            return .transactions(try StoreBackupImporter.parse(at: temporary))
        }
        if data.starts(with: Data([0x50, 0x4B, 0x03, 0x04])) {
            return .transactions(try XLSXTransactionImporter.parse(data: data, defaults: defaults))
        }
        if data.starts(with: Data("%PDF-".utf8)) || data.starts(with: Data([0xD0, 0xCF, 0x11, 0xE0])) {
            throw ReadError.unsupported("Export the statement as CSV or XLSX and choose that file.")
        }
        let text = try CSVTextDecoder.decode(data, encoding: encoding)
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
        if text.hasPrefix("{") || text.hasPrefix("[") {
            let jsonData = Data(text.utf8)
            if let object = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
               object["format"] as? String == BackupArchive.formatIdentifier {
                return .backup(try BackupArchive.decode(jsonData))
            }
            return .transactions(try StructuredTransactionImporter.parse(data: jsonData, format: .json, defaults: defaults))
        }
        if text.uppercased().contains("<OFX") {
            return .transactions(try StructuredTransactionImporter.parse(data: Data(text.utf8), format: .ofx, defaults: defaults))
        }
        if text.lowercased().hasPrefix("!type:") || text.lowercased().hasPrefix("!account") {
            return .transactions(try StructuredTransactionImporter.parse(data: Data(text.utf8), format: .qif, defaults: defaults))
        }
        guard data.count <= TransactionImporter.Limits.default.maxFileBytes else {
            throw ImportResourceError.fileTooLarge(kind: "table", maximumBytes: TransactionImporter.Limits.default.maxFileBytes)
        }
        // A table's header is stronger evidence than a renamed extension.
        do {
            return .transactions(try TransactionImporter.parse(csv: text, defaults: defaults))
        } catch let error as TransactionImporter.ImportError {
            switch ext {
            case "rolynbackup": return .backup(try BackupArchive.decode(Data(text.utf8)))
            case "json": return .transactions(try StructuredTransactionImporter.parse(data: Data(text.utf8), format: .json, defaults: defaults))
            case "ofx", "qfx": return .transactions(try StructuredTransactionImporter.parse(data: Data(text.utf8), format: .ofx, defaults: defaults))
            case "qif": return .transactions(try StructuredTransactionImporter.parse(data: Data(text.utf8), format: .qif, defaults: defaults))
            case "xlsx": return .transactions(try XLSXTransactionImporter.parse(data: data, defaults: defaults))
            case "xls", "ods", "pdf", "zip", "store", "sqlite", "db", "rolynexport":
                throw ReadError.unsupported("The file's contents don't match a supported document.")
            default: throw error
            }
        }
    }
}

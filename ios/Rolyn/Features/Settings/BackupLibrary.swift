import Foundation
import UniformTypeIdentifiers

enum BackupLocation: String, CaseIterable, Identifiable, Sendable {
    case device
    case iCloudDrive

    var id: String { rawValue }

    static let iCloudContainerIdentifier = AppIdentity.cloudContainer

    // Blocks while iCloud resolves the container, so call it off the main actor.
    func directory() -> URL? {
        switch self {
        case .device:
            URL.documentsDirectory.appending(path: "Backups", directoryHint: .isDirectory)
        case .iCloudDrive:
            FileManager.default.url(forUbiquityContainerIdentifier: Self.iCloudContainerIdentifier)?
                .appending(path: "Documents", directoryHint: .isDirectory)
        }
    }
}

struct BackupFile: Identifiable, Hashable, Sendable {
    let url: URL
    let createdAt: Date
    let isAutomatic: Bool
    let byteCount: Int?
    var id: URL { url }
}

struct BackupLibrary: Sendable {
    static let fileExtension = "rolynbackup"
    static let automaticKeepCount = 10
    static let contentType = UTType(filenameExtension: fileExtension, conformingTo: .json) ?? .json

    let directory: URL

    func files() throws -> [BackupFile] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default
            .contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey, .creationDateKey])
            .compactMap(Self.file(at:))
            .sorted { $0.createdAt > $1.createdAt }
    }

    @discardableResult
    func save(_ data: Data, createdAt: Date, automatic: Bool) throws -> BackupFile {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var url = directory.appending(path: Self.name(for: createdAt, automatic: automatic))
        if FileManager.default.fileExists(atPath: url.path)
            || FileManager.default.fileExists(atPath: directory.appending(path: ".\(url.lastPathComponent).icloud").path) {
            let name = "Rolyn \(Self.nameDate.string(from: createdAt)) \(UUID().uuidString)\(automatic ? " Auto" : "").\(Self.fileExtension)"
            url = directory.appending(path: name)
        }
        try Self.coordinate(writing: url, options: .forReplacing) { try data.write(to: $0, options: .atomic) }
        return BackupFile(url: url, createdAt: createdAt, isAutomatic: automatic, byteCount: data.count)
    }

    func pruneAutomatic(keeping count: Int = automaticKeepCount) throws {
        for file in try files().filter(\.isAutomatic).dropFirst(count) {
            try delete(file)
        }
    }

    func delete(_ file: BackupFile) throws {
        try Self.coordinate(writing: file.url, options: .forDeleting) { try FileManager.default.removeItem(at: $0) }
    }

    // A coordinated read downloads an iCloud copy that is not on this device yet.
    static func read(_ url: URL) throws -> Data {
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        var result: Result<Data, Error> = .failure(CocoaError(.fileReadUnknown))
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { url in
            result = Result {
                try ImportFileReader.readData(at: url, maximumBytes: BackupArchive.maximumEncodedBytes, kind: "backup")
            }
        }
        if let coordinationError { throw coordinationError }
        return try result.get()
    }

    static func name(for date: Date, automatic: Bool) -> String {
        "Rolyn \(nameDate.string(from: date))\(automatic ? " Auto" : "").\(fileExtension)"
    }

    private static func file(at url: URL) -> BackupFile? {
        var name = url.lastPathComponent
        var logicalURL = url
        let placeholderSuffix = ".icloud"
        if name.hasPrefix("."), name.hasSuffix(placeholderSuffix) {
            name = String(name.dropFirst().dropLast(placeholderSuffix.count))
            logicalURL = url.deletingLastPathComponent().appending(path: name)
        }
        guard name.hasSuffix(".\(fileExtension)"), !name.hasPrefix(".") else { return nil }
        let stem = String(name.dropLast(fileExtension.count + 1))
        let isAutomatic = stem.hasSuffix(" Auto")
        let dateText = stem.dropFirst("Rolyn ".count).prefix("yyyy-MM-dd HH.mm.ss".count)
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .creationDateKey])
        guard let createdAt = nameDate.date(from: String(dateText)) ?? values?.creationDate else { return nil }
        return BackupFile(
            url: logicalURL,
            createdAt: createdAt,
            isAutomatic: isAutomatic,
            byteCount: logicalURL == url ? values?.fileSize : nil
        )
    }

    private static func coordinate(
        writing url: URL, options: NSFileCoordinator.WritingOptions, _ body: (URL) throws -> Void
    ) throws {
        var result: Result<Void, Error> = .success(())
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: options, error: &coordinationError) { url in
            result = Result { try body(url) }
        }
        if let coordinationError { throw coordinationError }
        try result.get()
    }

    private static let nameDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return formatter
    }()
}

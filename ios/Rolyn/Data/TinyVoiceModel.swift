import Compression
import CryptoKit
import Foundation

enum TinyVoiceModel: String, CaseIterable, Sendable {
    case polish = "pl-cs-sk"
    case ukrainianAndEnglish = "en-ru-uk"

    enum Failure: Error, Equatable { case badArchive }

    static let languages = ["pl-PL", "uk-UA", "en-US"].compactMap(VoiceLanguage.init(rawValue:))

    init?(_ language: VoiceLanguage) {
        switch language.locale.language.languageCode?.identifier {
        case "pl": self = .polish
        case "uk", "en": self = .ukrainianAndEnglish
        default: return nil
        }
    }

    var url: URL {
        URL(string: "https://raw.githubusercontent.com/dkaraush/tinyasr/c2e03f26442ab2e4b9e14c3919a85eede2f86d84/models/\(rawValue).tzf.gz")!
    }

    var archiveSize: Int {
        switch self {
        case .polish: 31_813_790
        case .ukrainianAndEnglish: 33_400_935
        }
    }

    var archiveSHA256: String {
        switch self {
        case .polish: "571550b959e5214de3d8426db75cf108eda63bb532795200c32f0838fbb91849"
        case .ukrainianAndEnglish: "5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53"
        }
    }

    static let folder = URL.applicationSupportDirectory.appending(path: "VoiceModels", directoryHint: .isDirectory)

    func file(in folder: URL = Self.folder) -> URL { folder.appending(path: "\(rawValue).tzf") }

    func isInstalled(in folder: URL = Self.folder) -> Bool {
        FileManager.default.fileExists(atPath: file(in: folder).path)
    }

    func install(session: URLSession = .shared) async throws {
        guard !isInstalled() else { return }
        let (archive, response) = try await session.download(from: url)
        defer { try? FileManager.default.removeItem(at: archive) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        try await Task.detached(priority: .userInitiated) { try unpack(archive) }.value
    }

    func unpack(_ archive: URL, into folder: URL = Self.folder) throws {
        let data = try Data(contentsOf: archive, options: .mappedIfSafe)
        guard data.count == archiveSize,
              SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == archiveSHA256 else {
            throw Failure.badArchive
        }
        let model = try Self.gunzip(data)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var target = file(in: folder)
        try model.write(to: target, options: .atomic)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try target.setResourceValues(values)
    }

    static func gunzip(_ data: Data) throws -> Data {
        let bytes = [UInt8](data)
        guard bytes.count > 18, bytes[0] == 0x1F, bytes[1] == 0x8B, bytes[2] == 8, bytes[3] & ~8 == 0 else { throw Failure.badArchive }
        var start = 10
        if bytes[3] & 8 != 0 {
            guard let end = bytes[start...].firstIndex(of: 0) else { throw Failure.badArchive }
            start = end + 1
        }
        let size = bytes.suffix(4).reversed().reduce(0) { $0 << 8 | Int($1) }
        guard size > 0, size < 200_000_000, start < bytes.count - 8 else { throw Failure.badArchive }
        var output = Data(count: size)
        let written = output.withUnsafeMutableBytes { target in
            bytes[start..<(bytes.count - 8)].withUnsafeBufferPointer { source in
                compression_decode_buffer(
                    target.bindMemory(to: UInt8.self).baseAddress!, size,
                    source.baseAddress!, source.count, nil, COMPRESSION_ZLIB
                )
            }
        }
        guard written == size else { throw Failure.badArchive }
        return output
    }
}

import Foundation

enum ApplePayShortcutPackage {
    enum Mode: String, CaseIterable, Sendable {
        case wallet
        case cardTap
        case bank

        var resourceName: String {
            switch self {
            case .wallet: "Rolyn Wallet"
            case .cardTap: "Rolyn Apple Pay"
            case .bank: "Rolyn Bank"
            }
        }
    }

    static let resourceName = Mode.cardTap.resourceName

    enum InstallationError: LocalizedError {
        case missingSignedShortcut(Mode)
        case invalidSignedShortcut(Mode)

        var errorDescription: String? {
            switch self {
            case .missingSignedShortcut(let mode):
                "This build is missing the signed \(mode.resourceName) shortcut. Please update Rolyn, then try again."
            case .invalidSignedShortcut(let mode):
                "The \(mode.resourceName) shortcut in this build is damaged or unsigned. Please update Rolyn, then try again."
            }
        }
    }

    static func exportURL(bundle: Bundle = .main) throws -> URL {
        try exportURL(for: .cardTap, bundle: bundle)
    }

    static func exportURL(for mode: Mode, bundle: Bundle = .main) throws -> URL {
        guard let source = bundle.url(forResource: mode.resourceName, withExtension: "shortcut") else {
            throw InstallationError.missingSignedShortcut(mode)
        }
        guard let data = try? Data(contentsOf: source), data.count > 12,
              data.starts(with: Data("AEA1".utf8)) else {
            throw InstallationError.invalidSignedShortcut(mode)
        }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ApplePayShortcut", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent(mode.resourceName).appendingPathExtension("shortcut")
        try data.write(to: destination, options: .atomic)
        return destination
    }
}

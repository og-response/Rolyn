import Foundation
import Observation

@MainActor
@Observable
final class ImportViewModel {

    enum Stage {
        case idle
        case reading(String)
        case locked
        case preview(ImportPlan)
        case backupPreview(BackupArchive)
        case importing(Int)
        case restoring
        case done(ImportResult)
        case restored(BackupSummary)
        case failed(title: String, message: String)
    }

    private(set) var stage: Stage = .idle
    private(set) var fileName: String = ""
    /// Where the rows will land, said before anything is saved.
    private(set) var destinationText: String = ""
    private(set) var passwordError: String?
    var textEncoding: CSVTextDecoder.Encoding = .automatic

    private let deps: AppDependencies
    private var importWorkspaceId: UUID?
    private var lockedData: Data?
    private var loadID = UUID()
    private var pendingScope: AppDependencies.WorkspaceScope?
    private let safetyLibrary: BackupLibrary?

    init(deps: AppDependencies, safetyLibrary: BackupLibrary? = nil) {
        self.deps = deps
        self.safetyLibrary = safetyLibrary
    }

    var isBusy: Bool {
        switch stage {
        case .reading, .importing, .restoring: true
        default: false
        }
    }

    func pickerFailed(_ error: Error) {
        stage = .failed(title: "Couldn't open the file", message: error.localizedDescription)
    }

    func load(url: URL) async {
        guard !isBusy else { return }
        reset()
        let requestID = loadID
        fileName = url.lastPathComponent
        stage = .reading("Reading \(fileName)…")
        let needsScope = url.startAccessingSecurityScopedResource()
        defer { if needsScope { url.stopAccessingSecurityScopedResource() } }
        do {
            let scope = try await deps.activeScope()
            guard loadID == requestID else { return }
            pendingScope = scope
            let defaults = importDefaults(scope: scope)
            let encoding = textEncoding
            let content = try await Task.detached(priority: .userInitiated) {
                try ImportDocument.read(at: url, defaults: defaults, encoding: encoding)
            }.value
            guard loadID == requestID else { return }
            await finish(content, requestID: requestID)
        } catch {
            guard loadID == requestID else { return }
            fail(error)
        }
    }

    func unlock(password: String) async {
        guard case .locked = stage, let lockedData, !password.isEmpty else { return }
        let requestID = loadID
        passwordError = nil
        stage = .reading("Unlocking…")
        let data: Data
        do {
            data = try await Task.detached(priority: .userInitiated) {
                try EncryptedExportService.decrypt(data: lockedData, password: password)
            }.value
        } catch {
            guard loadID == requestID else { return }
            if let cryptoError = error as? EncryptedExportService.ExportCryptoError {
                switch cryptoError {
                case .invalidHeader, .keyDerivationFailed, .encryptionFailed, .decryptionFailed:
                    self.lockedData = nil
                    fail(error)
                    return
                case .invalidPasswordOrCorruptedData:
                    break
                }
            }
            passwordError = (error as? LocalizedError)?.errorDescription ?? "Couldn't unlock the file."
            stage = .locked
            return
        }
        guard loadID == requestID, let scope = pendingScope else { return }
        self.lockedData = nil
        do {
            let defaults = importDefaults(scope: scope)
            let name = fileName
            let encoding = textEncoding
            let content = try await Task.detached(priority: .userInitiated) {
                // The decrypted document determines its format, not .rolynexport.
                try ImportDocument.parse(data: data, fileName: (name as NSString).deletingPathExtension, defaults: defaults, encoding: encoding)
            }.value
            guard loadID == requestID else { return }
            await finish(content, requestID: requestID)
        } catch {
            guard loadID == requestID else { return }
            fail(error)
        }
    }

    func confirm() async {
        guard case .preview(let plan) = stage,
              let importWorkspaceId else { return }
        stage = .importing(plan.rows.count - plan.duplicateCount)
        do {
            let result = try await deps.activeImports().apply(
                plan: plan,
                workspaceId: importWorkspaceId
            )
            deps.noteDataChanged()
            HapticsEngine.shared.saved()
            stage = .done(result)
        } catch {
            stage = .failed(
                title: "Import failed",
                message: "Nothing was changed. " + ((error as? LocalizedError)?.errorDescription ?? "")
            )
        }
    }

    func reset() {
        loadID = UUID()
        stage = .idle
        fileName = ""
        destinationText = ""
        passwordError = nil
        importWorkspaceId = nil
        lockedData = nil
        pendingScope = nil
    }

    /// Called only after the user confirms replacement in the restore alert.
    func confirmRestore() async {
        guard case .backupPreview(let archive) = stage else { return }
        stage = .restoring
        do {
            try await deps.restoreBackupSafely(archive, library: safetyLibrary)
            HapticsEngine.shared.saved()
            stage = .restored(archive.summary)
        } catch {
            stage = .failed(title: "Couldn't restore the backup", message: error.localizedDescription)
        }
    }

    // MARK: - Private

    private func finish(_ content: ImportDocument.Content, requestID: UUID) async {
        switch content {
        case .encrypted(let data):
            lockedData = data
            passwordError = nil
            stage = .locked
        case .backup(let archive):
            destinationText = "Full backup · \(archive.workspaces.count) spaces"
            stage = .backupPreview(archive)
        case .transactions(let plan):
            await finish(plan, requestID: requestID)
        }
    }

    private func finish(_ parsed: ImportPlan, requestID: UUID) async {
        guard !parsed.isEmpty else {
            let reasons = parsed.problems.prefix(3).map { "Row \($0.line): \($0.reason)" }
            stage = .failed(
                title: "Nothing to import",
                message: reasons.isEmpty
                    ? "The file has no operations."
                    : "No row could be read.\n" + reasons.joined(separator: "\n")
            )
            return
        }
        do {
            stage = .reading(parsed.rows.count > 1 ? "Checking \(parsed.rows.count) operations…" : "Checking…")
            guard let scope = pendingScope else { throw StoreError.notReady }
            importWorkspaceId = scope.workspace.id
            let enriched = await MerchantAIEnricher.enrich(parsed)
            guard loadID == requestID else { return }
            let resolved = try await deps.activeImports().resolve(
                plan: enriched,
                workspaceId: scope.workspace.id
            )
            guard loadID == requestID else { return }
            destinationText = destination(for: resolved, scope: scope)
            stage = .preview(resolved)
        } catch {
            guard loadID == requestID else { return }
            fail(error)
        }
    }

    private func destination(for plan: ImportPlan, scope: AppDependencies.WorkspaceScope) -> String {
        guard plan.rows.contains(where: \.deduplicationIgnoresWallet),
              let account = scope.anchorAccount else {
            return "Into \(scope.workspace.name)"
        }
        return "Into \(scope.workspace.name) · \(account.name), \(account.currency.code)"
    }

    private func fail(_ error: Error) {
        stage = .failed(
            title: "Couldn't import this file",
            message: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        )
    }

    /// Rows without an account column go to the account Home has in focus, in its currency.
    private func importDefaults(scope: AppDependencies.WorkspaceScope) -> ImportDefaults {
        guard let account = scope.anchorAccount else {
            return ImportDefaults(currency: AppSettings.shared.mainCurrency)
        }
        return ImportDefaults(walletName: account.name, currency: account.currency)
    }
}

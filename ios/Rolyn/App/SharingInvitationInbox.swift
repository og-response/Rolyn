import Foundation
import CloudKit
import Observation
import os

@MainActor
@Observable
final class SharingInvitationInbox {
    struct Invitation: Identifiable {
        let id: String
        let url: URL?
        let metadata: CKShare.Metadata?

    }

    private struct StoredInvitation: Codable {
        let id: String
        let url: URL?
        let metadata: Data?
    }

    static let shared = SharingInvitationInbox()
    private(set) var pending: [Invitation] = []
    private(set) var isProcessing = false
    var errorMessage: String?
    private(set) var recoveryWarning: String?
    var canDismissFailedInvitation: Bool {
        !isProcessing && failedInvitationID != nil && pending.first?.id == failedInvitationID
    }
    @ObservationIgnored var receive: (@MainActor (Invitation) async throws -> Void)? {
        didSet { startProcessing() }
    }
    @ObservationIgnored private let fileURL: URL
    @ObservationIgnored private var unreadableQueue: Data?
    @ObservationIgnored private var queueReadFailed = false
    @ObservationIgnored private var failedInvitationID: String?
    @ObservationIgnored private var isErasing = false

    init(root: URL = URL.applicationSupportDirectory.appendingPathComponent("SharingInvitations", isDirectory: true)) {
        fileURL = root.appendingPathComponent("pending.json")
        do {
            if FileManager.default.fileExists(atPath: fileURL.path) {
                queueReadFailed = true
                let data = try Data(contentsOf: fileURL)
                queueReadFailed = false
                unreadableQueue = data
                guard let stored = try JSONSerialization.jsonObject(with: data) as? [Any] else {
                    throw WorkspaceSharingError.invalidData
                }
                var damaged = false
                for item in stored {
                    do {
                        let entry = try JSONDecoder().decode(StoredInvitation.self,
                            from: JSONSerialization.data(withJSONObject: item, options: .fragmentsAllowed))
                        if let url = entry.url, url.scheme?.lowercased() != "https" {
                            throw WorkspaceSharingError.invalidData
                        }
                        let metadata = entry.url == nil ? try entry.metadata.flatMap {
                            try NSKeyedUnarchiver.unarchivedObject(ofClass: CKShare.Metadata.self, from: $0)
                        } : nil
                        guard entry.url != nil || metadata != nil else { throw WorkspaceSharingError.invalidData }
                        pending.append(Invitation(id: entry.id, url: entry.url, metadata: metadata))
                    } catch { damaged = true }
                }
                if damaged {
                    recoveryWarning = "A damaged invitation was preserved on this device. Open any missing invitation links again."
                    try persist(pending)
                    errorMessage = recoveryWarning
                } else {
                    unreadableQueue = nil
                }
            }
        } catch {
            errorMessage = "Couldn't reopen a pending invitation. Open the invitation link again."
            recoveryWarning = errorMessage
        }
    }

    func append(_ metadata: CKShare.Metadata) {
        let record = metadata.share.recordID
        let id = "\(metadata.containerIdentifier):\(record.zoneID.ownerName):\(record.zoneID.zoneName):\(record.recordName)"
        enqueue(Invitation(id: id, url: nil, metadata: metadata))
    }

    func append(url: URL) {
        guard url.scheme?.lowercased() == "https" else {
            errorMessage = WorkspaceSharingError.invalidData.localizedDescription
            return
        }
        enqueue(Invitation(id: url.absoluteString, url: url, metadata: nil))
    }

    private func enqueue(_ invitation: Invitation) {
        guard !isErasing else {
            errorMessage = "Data is being deleted. Open the invitation link again when deletion finishes."
            return
        }
        if pending.contains(where: { $0.id == invitation.id || (invitation.url != nil && $0.url == invitation.url) }) {
            retry()
            return
        }
        do {
            let updated = pending + [invitation]
            try persist(updated)
            pending = updated
            failedInvitationID = nil
            errorMessage = nil
            startProcessing()
        } catch {
            errorMessage = "Couldn't save the invitation on this device. Open the invitation link again."
        }
    }

    func retry() {
        failedInvitationID = nil
        errorMessage = nil
        startProcessing()
    }

    func discardFirst() {
        guard canDismissFailedInvitation else { return }
        do {
            let remaining = Array(pending.dropFirst())
            try persist(remaining)
            pending = remaining
            retry()
        } catch {
            errorMessage = "Couldn't update the pending invitation. Please try again."
        }
    }

    func beginErasing() { isErasing = true }
    func endErasing() { isErasing = false }

    func erase() throws {
        guard !isProcessing else { throw CocoaError(.fileWriteUnknown) }
        let quarantine = fileURL.deletingLastPathComponent().appendingPathComponent("Quarantine", isDirectory: true)
        if FileManager.default.fileExists(atPath: quarantine.path) { try FileManager.default.removeItem(at: quarantine) }
        try SharedFiles.write(JSONEncoder().encode([StoredInvitation]()), to: fileURL)
        pending = []
        unreadableQueue = nil
        queueReadFailed = false
        failedInvitationID = nil
        recoveryWarning = nil
        errorMessage = nil
    }

    private func startProcessing() {
        guard receive != nil, !pending.isEmpty, !isProcessing, !isErasing, errorMessage == nil else { return }
        Task { await processPending() }
    }

    func processPending() async {
        guard let receive, !isProcessing, !isErasing, errorMessage == nil else { return }
        isProcessing = true
        defer { isProcessing = false }
        var deadLinkError: Error?
        var joined = false
        defer {
            if let deadLinkError, !joined, errorMessage == nil {
                errorMessage = "\(Self.noLongerValidMessage)\n\(WorkspaceSyncService.describe(deadLinkError))"
            }
        }
        while let invitation = pending.first {
            do {
                try await receive(invitation)
                let remaining = Array(pending.dropFirst())
                try persist(remaining)
                pending = remaining
                failedInvitationID = nil
                joined = true
            } catch where Self.isNoLongerValid(error) {
                Self.log.error("dead invitation skipped: \(String(describing: error), privacy: .public)")
                let remaining = Array(pending.dropFirst())
                try? persist(remaining)
                pending = remaining
                failedInvitationID = nil
                deadLinkError = error
            } catch {
                Self.log.error("invitation failed: \(String(describing: error), privacy: .public)")
                failedInvitationID = invitation.id
                errorMessage = WorkspaceSyncService.describe(error)
                return
            }
        }
    }

    private static let log = Logger(subsystem: "com.ostinos.rolyn.app", category: "sharing-invite")
    static let noLongerValidMessage = "This invitation no longer works. The owner cancelled it or sent a new one. Ask them for a fresh link."

    nonisolated static func isNoLongerValid(_ error: Error) -> Bool {
        if String(describing: error).localizedCaseInsensitiveContains("share not found") { return true }
        guard let cloud = error as? CKError else { return false }
        let gone: Set<CKError.Code> = [.unknownItem, .zoneNotFound, .userDeletedZone]
        if gone.contains(cloud.code) { return true }
        let items = (cloud.partialErrorsByItemID ?? [:]).values.compactMap { ($0 as? CKError)?.code }
        return cloud.code == .partialFailure && !items.isEmpty && items.allSatisfy(gone.contains)
    }

    private func persist(_ invitations: [Invitation]) throws {
        guard !queueReadFailed else { throw CocoaError(.fileReadUnknown) }
        if let unreadableQueue {
            let quarantine = fileURL.deletingLastPathComponent().appendingPathComponent("Quarantine", isDirectory: true)
                .appendingPathComponent("\(UUID().uuidString).json")
            try SharedFiles.write(unreadableQueue, to: quarantine)
            self.unreadableQueue = nil
        }
        let stored = try invitations.map { invitation in
            let metadata: Data?
            if invitation.url == nil, let value = invitation.metadata {
                metadata = try NSKeyedArchiver.archivedData(withRootObject: value, requiringSecureCoding: true)
            } else {
                metadata = nil
            }
            return StoredInvitation(id: invitation.id, url: invitation.url, metadata: metadata)
        }
        try SharedFiles.write(JSONEncoder().encode(stored), to: fileURL)
    }
}

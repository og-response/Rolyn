import Foundation
import CryptoKit

struct SharedEntity: Codable, Equatable, Sendable {
    var kind: String
    var id: UUID
    var payload: Data
    var key: String { "\(kind):\(id.uuidString.lowercased())" }
}

struct SharedRevision: Codable, Equatable, Comparable, Sendable {
    var counter: Int64
    var device: String
    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.counter == rhs.counter ? lhs.device < rhs.device : lhs.counter < rhs.counter
    }
}

struct SharedEnvelope: Codable, Equatable, Sendable {
    var entity: SharedEntity
    var revision: SharedRevision
    var deleted: Bool

    static func merged(_ lhs: Self, _ rhs: Self) -> Self {
        precondition(lhs.entity.key == rhs.entity.key)
        if lhs.deleted != rhs.deleted { return lhs.deleted ? lhs : rhs }
        if lhs.revision != rhs.revision { return lhs.revision < rhs.revision ? rhs : lhs }
        return lhs.entity.payload.lexicographicallyPrecedes(rhs.entity.payload) ? rhs : lhs
    }
}

enum WorkspaceSharingError: LocalizedError {
    case invalidData, unsupportedVersion, crossWorkspaceTransfer, migrationInProgress
    case unavailable, inviteNeedsNewerSystem, ownerOnly, ownerManagesAccess, pendingChanges, accountChanged, sharedSpacesExist, sharedDataPending
    case iCloudUnavailable, iCloudRestricted, iCloudTemporarilyUnavailable
    var errorDescription: String? {
        switch self {
        case .invalidData: "Shared workspace data is incomplete or invalid."
        case .unsupportedVersion: "Update Rolyn to open this shared workspace."
        case .crossWorkspaceTransfer: "Transfers between this workspace and another workspace must be resolved before sharing."
        case .migrationInProgress: "This workspace is being moved to iCloud sharing. Please wait and retry."
        case .unavailable: "This shared workspace is not available. Connect to iCloud and retry."
        case .inviteNeedsNewerSystem: "Invite links need iOS 26 or later. You can still join a shared workspace from someone else's link."
        case .ownerOnly: "Only the owner can delete this workspace. Use Leave to stop participating."
        case .ownerManagesAccess: "Only the owner can cancel invitations or remove people."
        case .pendingChanges: "Some changes have not reached iCloud yet. Please retry when connected."
        case .sharedSpacesExist: "First leave or delete each shared workspace in Workspaces → Shared access. This prevents deleting another person's data by mistake."
        case .accountChanged: "The iCloud account changed. Shared data is locked until the original account is available."
        case .sharedDataPending: "The invitation was accepted, but the workspace is still downloading. Connect to iCloud and retry."
        case .iCloudUnavailable: "Sign in to iCloud in Settings and enable iCloud access for Rolyn, then retry."
        case .iCloudRestricted: "iCloud access is restricted on this device. Check Screen Time or device management settings before sharing."
        case .iCloudTemporarilyUnavailable: "iCloud is temporarily unavailable. Check your connection and retry."
        }
    }
}

struct WorkspaceMember: Equatable, Sendable, Identifiable {
    var id: String
    var name: String?
    var contact: String?
    var isPending: Bool

    var title: String { name ?? contact ?? "Invited person" }
    var detail: String? { name == nil ? nil : contact }
}

struct WorkspaceCollaboration: Equatable, Sendable {
    var acceptedMembers: Int
    var pendingMembers: Int
    var workspaceName: String?
    var isOwner: Bool
    var members: [WorkspaceMember] = []
}

enum SharedIdentity {
    static func uuid(_ text: String) -> UUID {
        var bytes = Array(SHA256.hash(data: Data(text.utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0f) | 0x50
        bytes[8] = (bytes[8] & 0x3f) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7], bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
    static func occurrence(rule: UUID, date: Date, calendar: Calendar) -> UUID {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return uuid("occurrence:\(rule.uuidString):\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)")
    }
}

extension ImportPlan {
    func namespaced(for workspaceID: UUID) throws -> ImportPlan {
        if sharedNamespace == workspaceID { return self }
        guard sharedNamespace == nil else { throw WorkspaceSharingError.invalidData }
        func map(_ id: UUID) -> UUID {
            id == Category.uncategorizedId ? id : SharedIdentity.uuid("\(workspaceID):\(id)")
        }
        func kind(_ value: TransactionKind) -> TransactionKind {
            if case .transfer(let target) = value { return .transfer(toAccountId: map(target)) }
            return value
        }
        var result = self
        result.sharedNamespace = workspaceID
        result.wallets = wallets.map { var row = $0; row.id = map(row.id); return row }
        result.categories = categories.map { var row = $0; row.id = map(row.id); row.parentId = row.parentId.map(map); return row }
        result.recurringRules = recurringRules.map {
            var row = $0; row.id = map(row.id); row.walletId = map(row.walletId)
            row.categoryId = row.categoryId.map(map); row.kind = kind(row.kind); return row
        }
        result.rows = rows.map {
            var row = $0
            row.sourceId = row.sourceId.map(map) ?? SharedIdentity.uuid("import:\(workspaceID):\(TransactionImporter.normalizedImportKey(row.importKey, ignoringWallet: row.deduplicationIgnoresWallet))")
            row.walletId = row.walletId.map(map)
            row.destinationWalletId = row.destinationWalletId.map(map)
            row.categoryId = row.categoryId.map(map)
            row.kind = kind(row.kind)
            return row
        }
        return result
    }
}

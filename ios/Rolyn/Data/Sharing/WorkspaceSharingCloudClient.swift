import Foundation
import CloudKit

struct WorkspaceShareInvitation {
    var containerIdentifier: String
    var zoneID: CKRecordZone.ID
    var isAlreadyAccepted: Bool
    var metadata: CKShare.Metadata? = nil

    init(containerIdentifier: String, zoneID: CKRecordZone.ID, isAlreadyAccepted: Bool) {
        self.containerIdentifier = containerIdentifier
        self.zoneID = zoneID
        self.isAlreadyAccepted = isAlreadyAccepted
    }

    init(_ metadata: CKShare.Metadata) {
        containerIdentifier = metadata.containerIdentifier
        zoneID = metadata.share.recordID.zoneID
        isAlreadyAccepted = metadata.participantStatus == .accepted
        self.metadata = metadata
    }
}

struct WorkspaceCloudShare {
    var share: CKShare
    var collaboration: WorkspaceCollaboration
}

@MainActor
protocol WorkspaceSharingCloudClient {
    func accountName() async throws -> String
    func zones(isOwner: Bool) async throws -> [CKRecordZone]
    func fetchShare(zoneID: CKRecordZone.ID, isOwner: Bool) async throws -> WorkspaceCloudShare
    func saveShare(_ share: CKShare, isOwner: Bool) async throws -> WorkspaceCloudShare
    func addInviteLink(to share: CKShare) async throws -> (WorkspaceCloudShare, URL)
    func invitation(for url: URL) async throws -> WorkspaceShareInvitation
    func accept(_ invitation: WorkspaceShareInvitation) async throws
    func startSync(_ sync: WorkspaceSyncService, account: String) throws
    func synchronize(_ sync: WorkspaceSyncService) async throws
}

@MainActor
struct CloudKitWorkspaceSharingClient: WorkspaceSharingCloudClient {
    var container: CKContainer

    func accountName() async throws -> String {
        if let error = Self.availabilityError(for: try await container.accountStatus()) { throw error }
        return try await container.userRecordID().recordName
    }
    static func availabilityError(for status: CKAccountStatus) -> WorkspaceSharingError? {
        switch status {
        case .available: nil
        case .noAccount: .iCloudUnavailable
        case .restricted: .iCloudRestricted
        case .temporarilyUnavailable, .couldNotDetermine: .iCloudTemporarilyUnavailable
        @unknown default: .iCloudTemporarilyUnavailable
        }
    }
    private func database(isOwner: Bool) -> CKDatabase {
        isOwner ? container.privateCloudDatabase : container.sharedCloudDatabase
    }
    func zones(isOwner: Bool) async throws -> [CKRecordZone] {
        try await database(isOwner: isOwner).allRecordZones()
    }
    func fetchShare(zoneID: CKRecordZone.ID, isOwner: Bool) async throws -> WorkspaceCloudShare {
        let id = CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: zoneID)
        guard let share = try await database(isOwner: isOwner).record(for: id) as? CKShare else {
            throw WorkspaceSharingError.invalidData
        }
        return .init(share: share, collaboration: Self.collaboration(for: share, isOwner: isOwner))
    }
    func saveShare(_ share: CKShare, isOwner: Bool) async throws -> WorkspaceCloudShare {
        guard let saved = try await database(isOwner: isOwner).save(share) as? CKShare else {
            throw WorkspaceSharingError.invalidData
        }
        return .init(share: saved, collaboration: Self.collaboration(for: saved, isOwner: isOwner))
    }
    func addInviteLink(to share: CKShare) async throws -> (WorkspaceCloudShare, URL) {
        guard #available(iOS 26.0, *) else { throw WorkspaceSharingError.inviteNeedsNewerSystem }
        let invitee = CKShare.Participant.oneTimeURLParticipant()
        invitee.permission = .readWrite
        share.addParticipant(invitee)
        let saved = try await saveShare(share, isOwner: true)
        guard let url = saved.share.oneTimeURL(for: invitee.participantID) else {
            throw WorkspaceSharingError.invalidData
        }
        return (saved, url)
    }
    func invitation(for url: URL) async throws -> WorkspaceShareInvitation {
        WorkspaceShareInvitation(try await container.shareMetadata(for: url))
    }
    func accept(_ invitation: WorkspaceShareInvitation) async throws {
        guard let metadata = invitation.metadata else { throw WorkspaceSharingError.invalidData }
        _ = try await container.accept(metadata)
    }
    func startSync(_ sync: WorkspaceSyncService, account: String) throws { try sync.start(account: account) }
    func synchronize(_ sync: WorkspaceSyncService) async throws { try await sync.synchronize() }

    static func collaboration(for share: CKShare, isOwner: Bool) -> WorkspaceCollaboration {
        summarize(workspaceName: share[CKShare.SystemFieldKey.title] as? String, isOwner: isOwner,
                  participants: share.participants.map(SharedParticipant.init))
    }
    struct SharedParticipant {
        var id: String
        var name: String?
        var contact: String?
        var role: CKShare.ParticipantRole
        var status: CKShare.ParticipantAcceptanceStatus

        init(id: String = UUID().uuidString, name: String? = nil, contact: String? = nil,
             role: CKShare.ParticipantRole, status: CKShare.ParticipantAcceptanceStatus) {
            self.id = id
            self.name = name
            self.contact = contact
            self.role = role
            self.status = status
        }

        init(_ participant: CKShare.Participant) {
            let identity = participant.userIdentity
            let name = identity.nameComponents.map { PersonNameComponentsFormatter.localizedString(from: $0, style: .default) }
            self.init(id: participant.participantID,
                      name: name?.isEmpty == false ? name : nil,
                      contact: identity.lookupInfo?.emailAddress ?? identity.lookupInfo?.phoneNumber,
                      role: participant.role, status: participant.acceptanceStatus)
        }
    }
    static func summarize(workspaceName: String?, isOwner: Bool, participants: [SharedParticipant]) -> WorkspaceCollaboration {
        let members = participants.filter { $0.role != .owner && ($0.status == .accepted || $0.status == .pending) }
        return WorkspaceCollaboration(
            acceptedMembers: members.filter { $0.status == .accepted }.count,
            pendingMembers: members.filter { $0.status == .pending }.count,
            workspaceName: workspaceName, isOwner: isOwner,
            members: members
                .map { WorkspaceMember(id: $0.id, name: $0.name, contact: $0.contact, isPending: $0.status == .pending) }
                .sorted { $0.isPending != $1.isPending ? !$0.isPending
                    : $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        )
    }
}

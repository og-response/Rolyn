import Foundation
import SwiftData

/// Lives only in the explicit-sync local store, in the same transaction as model edits.
@Model final class SharedSyncRecord {
    var key: String
    var envelopeData: Data
    var pending: Bool
    var counter: Int64 = 0
    var systemFields: Data?
    init(_ envelope: SharedEnvelope, pending: Bool) throws {
        key = envelope.entity.key
        envelopeData = try SharedRecordCodec.encode(envelope)
        counter = envelope.revision.counter
        self.pending = pending
    }
    func envelope() throws -> SharedEnvelope {
        try JSONDecoder().decode(SharedEnvelope.self, from: envelopeData)
    }
}

/// Mirrored by the existing private SwiftData store, so the owner's other devices
/// route away from the archived graph before accepting new writes there.
@Model final class SharedMigrationRecord {
    var id: UUID = UUID()
    var sharedID: UUID = UUID()
    var zoneName: String = ""
    var ownerName: String = ""
    var timeZone: String = "UTC"
    var ready: Bool = false
    @Attribute(.externalStorage) var backup: Data?
    init(id: UUID, sharedID: UUID, zoneName: String, ownerName: String, timeZone: String, backup: Data) {
        self.id = id
        self.sharedID = sharedID
        self.zoneName = zoneName
        self.ownerName = ownerName
        self.timeZone = timeZone
        self.backup = backup
    }
}

struct SharedWorkspaceDescriptor: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var zoneName: String
    var ownerName: String
    var isOwner: Bool
    var timeZone: String
    var accountName: String
    var ready: Bool = false
    var revoked: Bool = false
    var sourceID: UUID?
}

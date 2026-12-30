import Foundation
import CloudKit
import Observation
import os

@MainActor
@Observable
final class WorkspaceSyncService: CKSyncEngineDelegate {
    @ObservationIgnored lazy var container = CKContainer(identifier: DataStack.cloudKitContainerIdentifier)
    private(set) var status = "Not connected"
    private(set) var errorMessage: String?
    @ObservationIgnored var didReceiveChanges: (@MainActor () async -> Void)?
    @ObservationIgnored var didChangeAccount: (@MainActor () async -> Void)?
    @ObservationIgnored var didLoseZone: (@MainActor (CKRecordZone.ID) async -> Void)?
    @ObservationIgnored private var stores: [CKRecordZone.ID: RolynStore] = [:]
    @ObservationIgnored private var readyZones = Set<CKRecordZone.ID>()
    @ObservationIgnored private var ownerZones = Set<CKRecordZone.ID>()
    @ObservationIgnored private var privateEngine: CKSyncEngine?
    @ObservationIgnored private var sharedEngine: CKSyncEngine?
    @ObservationIgnored private var replayRequired = false
    @ObservationIgnored private var syncing = false
    @ObservationIgnored private var root: URL
    @ObservationIgnored private var expectedAccount = ""
    @ObservationIgnored private var blocked = false

    init(root: URL) { self.root = root }

    func register(_ descriptor: SharedWorkspaceDescriptor, store: RolynStore) {
        let id = descriptor.zoneID
        stores[id] = store
        if descriptor.ready { readyZones.insert(id) }
        if descriptor.isOwner { ownerZones.insert(id) }
    }
    func requireReplay() { replayRequired = true }
    func suspendForAccountChange() async {
        blocked = true
        replayRequired = true
        await privateEngine?.cancelOperations()
        await sharedEngine?.cancelOperations()
        for store in stores.values { await store.lockSharedWrites(true) }
        fail(WorkspaceSharingError.accountChanged)
    }
    func unregister(_ zone: CKRecordZone.ID) {
        stores.removeValue(forKey: zone)
        ownerZones.remove(zone)
        readyZones.remove(zone)
        try? FileManager.default.removeItem(at: assetDirectory(zone))
    }

    func start(account: String) throws {
        let accountURL = root.appendingPathComponent("sync-account.json")
        let previous = FileManager.default.fileExists(atPath: accountURL.path)
            ? try JSONDecoder().decode(String.self, from: Data(contentsOf: accountURL)) : nil
        if replayRequired || previous != account {
            for name in ["private-state.json", "shared-state.json"] {
                let url = root.appendingPathComponent(name)
                if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            }
        }
        try SharedFiles.write(JSONEncoder().encode(account), to: accountURL)
        expectedAccount = account
        blocked = false
        privateEngine = try engine(database: container.privateCloudDatabase, name: "private")
        sharedEngine = try engine(database: container.sharedCloudDatabase, name: "shared")
    }
    private func engine(database: CKDatabase, name: String) throws -> CKSyncEngine {
        let url = root.appendingPathComponent("\(name)-state.json")
        let state = (!replayRequired && FileManager.default.fileExists(atPath: url.path))
            ? try JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: Data(contentsOf: url)) : nil
        var config = CKSyncEngine.Configuration(database: database, stateSerialization: state, delegate: self)
        config.subscriptionID = "rolyn-workspaces-v1-\(name)"
        return CKSyncEngine(config)
    }
    func enqueue() async {
        guard !blocked else { return }
        do {
            var count = 0
            for (zone, store) in stores {
                let envelopes = try await store.pendingSharedEnvelopes()
                count += envelopes.count
                let engine = ownerZones.contains(zone) ? privateEngine : sharedEngine
                engine?.state.add(pendingRecordZoneChanges: envelopes.map {
                    .saveRecord(CKRecord.ID(recordName: $0.entity.key, zoneID: zone))
                })
            }
            if !syncing { status = count == 0 ? "Up to date" : "Changes waiting to sync" }
        } catch { fail(error) }
    }
    func synchronize() async throws {
        guard !blocked else { throw WorkspaceSharingError.accountChanged }
        guard !syncing else { throw WorkspaceSharingError.pendingChanges }
        syncing = true
        defer { syncing = false }
        errorMessage = nil
        status = "Syncing…"
        do {
            let current = try await container.userRecordID().recordName
            guard current == expectedAccount else { throw WorkspaceSharingError.accountChanged }
            if replayRequired {
                await privateEngine?.cancelOperations()
                await sharedEngine?.cancelOperations()
                try start(account: expectedAccount)
                replayRequired = false
            }
            await enqueue()
            try await privateEngine?.fetchChanges()
            try await sharedEngine?.fetchChanges()
            try await privateEngine?.sendChanges()
            try await sharedEngine?.sendChanges()
            try await privateEngine?.fetchChanges()
            try await sharedEngine?.fetchChanges()
            if let errorMessage { throw NSError(domain: "RolynSharing", code: 1, userInfo: [NSLocalizedDescriptionKey: errorMessage]) }
            var pending = false
            for store in stores.values { if try await !store.pendingSharedEnvelopes().isEmpty { pending = true } }
            status = pending ? "Changes waiting to sync" : "Up to date"
        } catch { fail(error); throw error }
    }
    private static let log = Logger(subsystem: "com.ostinos.rolyn.app", category: "sharing-sync")

    nonisolated static func describe(_ error: Error) -> String {
        guard let cloud = error as? CKError else { return error.localizedDescription }
        let items = (cloud.partialErrorsByItemID ?? [:]).values.compactMap { ($0 as? CKError)?.code.rawValue }
        let codes = ([cloud.code.rawValue] + Set(items).sorted()).map(String.init).joined(separator: ", ")
        return "\(cloud.localizedDescription) (iCloud code \(codes))"
    }

    private func fail(_ error: Error) {
        Self.log.error("sync failed: \(String(describing: error), privacy: .public)")
        errorMessage = Self.describe(error)
        let code = (error as? CKError)?.code
        status = code == .networkUnavailable || code == .networkFailure ? "Offline — changes saved on this device" : "Sync needs attention"
    }

    func nextFetchChangesOptions(_ context: CKSyncEngine.FetchChangesContext, syncEngine: CKSyncEngine) async -> CKSyncEngine.FetchChangesOptions {
        let ids = stores.keys.filter { (syncEngine === privateEngine) == ownerZones.contains($0) }
        return .init(scope: .zoneIDs(Array(ids)))
    }
    func nextRecordZoneChangeBatch(_ context: CKSyncEngine.SendChangesContext, syncEngine: CKSyncEngine) async -> CKSyncEngine.RecordZoneChangeBatch? {
        guard !blocked else { return nil }
        let changes = syncEngine.state.pendingRecordZoneChanges.filter { change in
            let id: CKRecord.ID
            switch change {
            case .saveRecord(let value), .deleteRecord(let value): id = value
            @unknown default: return false
            }
            return context.options.scope.contains(change) && stores[id.zoneID] != nil
        }
        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: changes) { [weak self] id in
            await self?.record(for: id)
        }
    }
    private func assetDirectory(_ zone: CKRecordZone.ID) -> URL {
        root.appendingPathComponent("assets", isDirectory: true)
            .appendingPathComponent(SharedIdentity.uuid(zone.ownerName + zone.zoneName).uuidString, isDirectory: true)
    }
    private func record(for id: CKRecord.ID) async -> CKRecord? {
        do {
            guard let store = stores[id.zoneID], let (envelope, fields) = try await store.sharedRecordData(key: id.recordName) else { return nil }
            let record: CKRecord
            if let fields {
                let decoder = try NSKeyedUnarchiver(forReadingFrom: fields)
                decoder.requiresSecureCoding = true
                defer { decoder.finishDecoding() }
                guard let restored = CKRecord(coder: decoder) else { throw WorkspaceSharingError.invalidData }
                record = restored
            } else { record = CKRecord(recordType: "RolynSharedEntityV1", recordID: id) }
            let directory = assetDirectory(id.zoneID)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent(SharedIdentity.uuid(id.zoneID.zoneName + id.recordName + String(envelope.revision.counter) + envelope.revision.device).uuidString)
            try SharedFiles.write(SharedRecordCodec.encode(envelope), to: url)
            record["envelope"] = CKAsset(fileURL: url)
            record["schemaVersion"] = 1 as CKRecordValue
            return record
        } catch { fail(error); return nil }
    }
    nonisolated static func carriesEnvelope(_ record: CKRecord) -> Bool {
        guard let url = (record["envelope"] as? CKAsset)?.fileURL else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }
    func decode(_ record: CKRecord) throws -> SharedEnvelope {
        guard record.recordType == "RolynSharedEntityV1", record["schemaVersion"] as? Int == 1,
              let asset = record["envelope"] as? CKAsset, let url = asset.fileURL else { throw WorkspaceSharingError.unsupportedVersion }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count <= 32 * 1_048_576 else { throw WorkspaceSharingError.invalidData }
        let envelope = try JSONDecoder().decode(SharedEnvelope.self, from: data)
        guard envelope.entity.key == record.recordID.recordName, envelope.revision.counter >= 0 else { throw WorkspaceSharingError.invalidData }
        return envelope
    }
    private func fields(_ record: CKRecord) -> Data {
        let encoder = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: encoder)
        encoder.finishEncoding()
        return encoder.encodedData
    }
    private func lostAccess(_ error: CKError, zone: CKRecordZone.ID) -> Bool {
        guard readyZones.contains(zone) else { return false }
        return error.code == .zoneNotFound || error.code == .userDeletedZone
            || (error.code == .permissionFailure && !ownerZones.contains(zone))
    }

    func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        guard syncEngine === privateEngine || syncEngine === sharedEngine else { return }
        do {
            switch event {
            case .stateUpdate(let update):
                guard !replayRequired, !blocked else { return }
                let name = syncEngine === privateEngine ? "private" : "shared"
                try SharedFiles.write(JSONEncoder().encode(update.stateSerialization), to: root.appendingPathComponent("\(name)-state.json"))
            case .accountChange(let change):
                switch change.changeType {
                case .signIn(let user) where user.recordName == expectedAccount: break
                default:
                    blocked = true
                    for store in stores.values { await store.lockSharedWrites(true) }
                    fail(WorkspaceSharingError.accountChanged)
                    Task { await didChangeAccount?() }
                }
            case .fetchedDatabaseChanges(let changes):
                for deletion in changes.deletions where stores[deletion.zoneID] != nil && readyZones.contains(deletion.zoneID) {
                    await didLoseZone?(deletion.zoneID)
                }
            case .fetchedRecordZoneChanges(let changes):
                let groups = Dictionary(grouping: changes.modifications.filter { $0.record.recordType == "RolynSharedEntityV1" }, by: { $0.record.recordID.zoneID })
                for (zone, records) in groups {
                    guard let store = stores[zone] else { continue }
                    try await store.receiveShared(records.map { (try decode($0.record), fields($0.record)) })
                }
                if changes.deletions.contains(where: { $0.recordType == "RolynSharedEntityV1" && stores[$0.recordID.zoneID] != nil }) { throw WorkspaceSharingError.invalidData }
                await didReceiveChanges?()
                await enqueue()
            case .sentRecordZoneChanges(let changes):
                for record in changes.savedRecords {
                    guard let store = stores[record.recordID.zoneID] else { continue }
                    let envelope = try decode(record)
                    try await store.acknowledgeShared(envelope, systemFields: fields(record))
                    let assetName = SharedIdentity.uuid(record.recordID.zoneID.zoneName + record.recordID.recordName + String(envelope.revision.counter) + envelope.revision.device).uuidString
                    try? FileManager.default.removeItem(at: assetDirectory(record.recordID.zoneID).appendingPathComponent(assetName))
                }
                for failure in changes.failedRecordSaves {
                    if failure.error.code == .serverRecordChanged, let server = failure.error.serverRecord,
                       let store = stores[server.recordID.zoneID] {
                        let complete = Self.carriesEnvelope(server) ? server : try await syncEngine.database.record(for: server.recordID)
                        try await store.receiveShared([(try decode(complete), fields(complete))])
                    } else if lostAccess(failure.error, zone: failure.record.recordID.zoneID) {
                        await didLoseZone?(failure.record.recordID.zoneID)
                    } else { fail(failure.error) }
                }
                await enqueue()
                await didReceiveChanges?()
            case .didFetchRecordZoneChanges(let change):
                if let error = change.error {
                    if lostAccess(error, zone: change.zoneID) { await didLoseZone?(change.zoneID) }
                    else { fail(error) }
                }
            default: break
            }
        } catch {
            replayRequired = true
            fail(error)
        }
    }
}

extension SharedWorkspaceDescriptor {
    var zoneID: CKRecordZone.ID { .init(zoneName: zoneName, ownerName: ownerName) }
}

enum SharedFiles {
    static func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
    }
}

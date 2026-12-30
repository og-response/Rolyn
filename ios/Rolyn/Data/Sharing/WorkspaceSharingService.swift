import Foundation
import SwiftData
import CloudKit
import Observation
import os

@MainActor
@Observable
final class WorkspaceSharingService {
    private static let log = Logger(subsystem: "com.ostinos.rolyn.app", category: "sharing-invite")
    static var isEnabled: Bool {
        guard DataStack.cloudServicesEnabled else { return false }
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
              NSClassFromString("XCTestCase") == nil else { return false }
        return true
    }
    let sync: WorkspaceSyncService
    private(set) var descriptors: [SharedWorkspaceDescriptor] = []
    private(set) var collaboration: [UUID: WorkspaceCollaboration] = [:]
    private(set) var busy = false
    private(set) var errorMessage: String?
    @ObservationIgnored private let personal: RolynStore
    @ObservationIgnored private let router: WorkspaceStoreRouter
    @ObservationIgnored private let root: URL
    @ObservationIgnored private let cloudClient: any WorkspaceSharingCloudClient
    @ObservationIgnored private let storeFactory: (@MainActor (SharedWorkspaceDescriptor) throws -> RolynStore)?
    @ObservationIgnored private var localStores: [UUID: RolynStore] = [:]
    @ObservationIgnored private var deviceID = ""
    @ObservationIgnored private var started = false
    @ObservationIgnored private var currentAccount = ""
    @ObservationIgnored private var identityGeneration: UInt64 = 0
    @ObservationIgnored private var operationWaiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored var didChange: (@MainActor () async -> Void)?

    init(personal: RolynStore, router: WorkspaceStoreRouter,
         root: URL = URL.applicationSupportDirectory.appendingPathComponent("SharedWorkspaces", isDirectory: true),
         cloudClient: (any WorkspaceSharingCloudClient)? = nil,
         storeFactory: (@MainActor (SharedWorkspaceDescriptor) throws -> RolynStore)? = nil) {
        self.personal = personal
        self.router = router
        self.root = root
        let sync = WorkspaceSyncService(root: root)
        self.sync = sync
        self.cloudClient = cloudClient ?? CloudKitWorkspaceSharingClient(container: sync.container)
        self.storeFactory = storeFactory
    }
    func restore() async throws {
        let generation = identityGeneration
        let deviceURL = root.appendingPathComponent("device.json")
        if FileManager.default.fileExists(atPath: deviceURL.path) {
            deviceID = try JSONDecoder().decode(String.self, from: Data(contentsOf: deviceURL))
        } else {
            deviceID = UUID().uuidString
            try SharedFiles.write(JSONEncoder().encode(deviceID), to: deviceURL)
        }
        let url = root.appendingPathComponent("workspaces.json")
        if FileManager.default.fileExists(atPath: url.path) {
            descriptors = try JSONDecoder().decode([SharedWorkspaceDescriptor].self, from: Data(contentsOf: url))
        }
        try await abandonUnfinishedShares()
        sync.didReceiveChanges = { [weak self] in await self?.didChange?() }
        sync.didChangeAccount = { [weak self] in await self?.identityChanged(force: true) }
        sync.didLoseZone = { [weak self] zone in await self?.quarantine(zone) }
        if try matchesCachedIdentity() {
            for descriptor in descriptors where !descriptor.revoked { try await open(descriptor, generation: generation) }
        }
        NotificationCenter.default.addObserver(forName: .NSUbiquityIdentityDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.identityChanged() }
        }
    }
    private func matchesCachedIdentity() throws -> Bool {
        guard let token = FileManager.default.ubiquityIdentityToken else { return false }
        let url = root.appendingPathComponent("identity.archive")
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        let decoder = try NSKeyedUnarchiver(forReadingFrom: Data(contentsOf: url))
        decoder.requiresSecureCoding = false
        defer { decoder.finishDecoding() }
        return token.isEqual(decoder.decodeObject(forKey: NSKeyedArchiveRootObjectKey))
    }
    private func cacheIdentity() throws {
        guard let token = FileManager.default.ubiquityIdentityToken else { return }
        try SharedFiles.write(NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: false),
                              to: root.appendingPathComponent("identity.archive"))
    }
    private func identityChanged(force: Bool = false) async {
        do {
            if !force, try matchesCachedIdentity() { return }
            identityGeneration &+= 1
            await sync.suspendForAccountChange()
            started = false
            collaboration = [:]
            for descriptor in descriptors where !descriptor.revoked {
                await localStores[descriptor.id]?.lockSharedWrites(true)
                await router.unregister(id: descriptor.id)
            }
            await didChange?()
        } catch { errorMessage = error.localizedDescription }
    }
    private func abandonUnfinishedShares() async throws {
        try await personal.cancelUnfinishedSharedMigrations()
        let unfinished = descriptors.filter { $0.isOwner && !$0.ready && !$0.revoked && $0.sourceID != nil }
        guard !unfinished.isEmpty else { return }
        for descriptor in unfinished {
            sync.unregister(descriptor.zoneID)
            localStores[descriptor.id] = nil
        }
        let ids = Set(unfinished.map(\.id))
        descriptors.removeAll { ids.contains($0.id) }
        try persist()
    }
    private func persist() throws {
        try SharedFiles.write(JSONEncoder().encode(descriptors), to: root.appendingPathComponent("workspaces.json"))
    }
    private func checkIdentity(_ generation: UInt64) throws {
        guard generation == identityGeneration else { throw WorkspaceSharingError.accountChanged }
    }
    private func register(_ descriptor: SharedWorkspaceDescriptor, store: RolynStore, generation: UInt64) async throws {
        try checkIdentity(generation)
        await router.register(id: descriptor.id, store: store)
        do { try checkIdentity(generation) }
        catch {
            await router.unregister(id: descriptor.id)
            await store.lockSharedWrites(true)
            throw error
        }
    }
    private func open(_ descriptor: SharedWorkspaceDescriptor, generation: UInt64) async throws {
        try checkIdentity(generation)
        if localStores[descriptor.id] != nil { return }
        let store: RolynStore
        if let storeFactory { store = try storeFactory(descriptor) }
        else {
            let schema = Schema(RolynSchema.models + [SharedSyncRecord.self])
            let url = root.appendingPathComponent(descriptor.id.uuidString + ".store")
            let config = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.completeUnlessOpen])
            let container = try ModelContainer(for: schema, configurations: [config])
            for suffix in ["", "-wal", "-shm"] {
                let path = url.path + suffix
                if FileManager.default.fileExists(atPath: path) {
                    try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUnlessOpen], ofItemAtPath: path)
                }
            }
            store = RolynStore(modelContainer: container)
        }
        await store.configureSharing(descriptor, deviceID: deviceID) { [weak sync] in
            Task { @MainActor in await sync?.enqueue() }
        }
        try checkIdentity(generation)
        localStores[descriptor.id] = store
        sync.register(descriptor, store: store)
        if descriptor.ready { try await register(descriptor, store: store, generation: generation) }
    }
    private func verifyAccount(generation: UInt64) async throws -> String {
        let account = try await cloudClient.accountName()
        try checkIdentity(generation)
        if descriptors.contains(where: { !$0.revoked && $0.accountName != account }) {
            identityGeneration &+= 1
            await sync.suspendForAccountChange()
            started = false
            for descriptor in descriptors where !descriptor.revoked { await quarantine(descriptor.zoneID) }
            throw WorkspaceSharingError.accountChanged
        }
        try cacheIdentity()
        for descriptor in descriptors where !descriptor.revoked {
            try await open(descriptor, generation: generation)
            if let store = localStores[descriptor.id] {
                await store.lockSharedWrites(false)
                do { try checkIdentity(generation) }
                catch { await store.lockSharedWrites(true); throw error }
                if descriptor.ready { try await register(descriptor, store: store, generation: generation) }
            }
        }
        if !started {
            try cloudClient.startSync(sync, account: account)
            started = true
        }
        currentAccount = account
        return account
    }
    private func beginOperation() async {
        if !busy {
            busy = true
            return
        }
        await withCheckedContinuation { operationWaiters.append($0) }
    }
    private func finishOperation() {
        if operationWaiters.isEmpty { busy = false }
        else { operationWaiters.removeFirst().resume() }
    }
    func refresh() async {
        guard !busy else { return }
        busy = true
        defer { finishOperation() }
        let generation = identityGeneration
        do {
            _ = try await verifyAccount(generation: generation)
            try await discover(generation: generation)
            try await cloudClient.synchronize(sync)
            try checkIdentity(generation)
            try await router.runRecurring(asOf: Date())
            try checkIdentity(generation)
            await sync.enqueue()
            try checkIdentity(generation)
            await didChange?()
            try checkIdentity(generation)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
    private func discover(generation: UInt64) async throws {
        let migrations = try await personal.sharedMigrations()
        try checkIdentity(generation)
        for var descriptor in migrations where !descriptors.contains(where: { $0.id == descriptor.id }) {
            guard descriptor.accountName == currentAccount else { continue }
            descriptor.ownerName = CKCurrentUserDefaultName
            descriptors.append(descriptor)
            try persist()
            try await open(descriptor, generation: generation)
        }
        for owner in [true, false] {
            let zones = try await cloudClient.zones(isOwner: owner)
            try checkIdentity(generation)
            let available = Set(zones.map(\.zoneID))
            for descriptor in descriptors where descriptor.isOwner == owner && descriptor.ready && !descriptor.revoked && !available.contains(descriptor.zoneID) {
                await quarantine(descriptor.zoneID)
                try checkIdentity(generation)
            }
            for zone in zones where zone.zoneID.zoneName.hasPrefix("RolynShared-") {
                guard let id = UUID(uuidString: String(zone.zoneID.zoneName.dropFirst("RolynShared-".count))) else { continue }
                let cloudShare: WorkspaceCloudShare
                do { cloudShare = try await cloudClient.fetchShare(zoneID: zone.zoneID, isOwner: owner) }
                catch let error as CKError where error.code == .unknownItem {
                    try checkIdentity(generation)
                    collaboration[id] = nil
                    continue
                }
                try checkIdentity(generation)
                collaboration[id] = cloudShare.collaboration
                if let index = descriptors.firstIndex(where: { $0.id == id }) {
                    guard descriptors[index].zoneID == zone.zoneID else { throw WorkspaceSharingError.invalidData }
                    if descriptors[index].revoked, descriptors[index].accountName == currentAccount {
                        descriptors[index].revoked = false
                        descriptors[index].ready = true
                        try persist()
                        try await open(descriptors[index], generation: generation)
                        sync.requireReplay()
                    }
                    continue
                }
                let descriptor = SharedWorkspaceDescriptor(id: id, zoneName: zone.zoneID.zoneName,
                    ownerName: zone.zoneID.ownerName, isOwner: owner,
                    timeZone: cloudShare.share["timeZone"] as? String ?? "UTC", accountName: currentAccount, ready: true)
                descriptors.append(descriptor)
                try persist()
                try await open(descriptor, generation: generation)
                sync.requireReplay()
            }
        }
        for marker in migrations where marker.ready {
            if let index = descriptors.firstIndex(where: { $0.id == marker.id && !$0.revoked }) {
                descriptors[index].sourceID = marker.sourceID
                descriptors[index].ready = true
                if let store = localStores[marker.id] {
                    sync.register(descriptors[index], store: store)
                    try await register(descriptors[index], store: store, generation: generation)
                }
            }
        }
        try persist()
    }
    func share(workspaceID: UUID) async throws -> CKShare {
        await beginOperation()
        defer { finishOperation() }
        let generation = identityGeneration
        let account = try await verifyAccount(generation: generation)
        if let descriptor = descriptors.first(where: { $0.id == workspaceID && $0.ready && !$0.revoked }) {
            return try await existingShare(descriptor, generation: generation)
        }
        guard Self.isEnabled else { throw WorkspaceSharingError.unavailable }
        let existing = Set(try await cloudClient.zones(isOwner: true).map(\.zoneID.zoneName))
        try checkIdentity(generation)
        var descriptor: SharedWorkspaceDescriptor
        if let known = descriptors.first(where: { $0.sourceID == workspaceID }) {
            descriptor = known
            if !known.ready, !known.revoked, existing.contains(known.zoneName) {
                descriptor.id = Self.newSharedID(account: account, workspaceID: workspaceID, existingZoneNames: existing.union([known.zoneName]), forceFresh: true)
                descriptor.zoneName = "RolynShared-\(descriptor.id.uuidString)"
                sync.unregister(known.zoneID)
                localStores[known.id] = nil
                descriptors.removeAll { $0.id == known.id }
                try persist()
                try await personal.retargetSharedMigration(sourceID: workspaceID, to: descriptor)
                try checkIdentity(generation)
            }
        } else {
            let sharedID = Self.newSharedID(account: account, workspaceID: workspaceID, existingZoneNames: existing)
            descriptor = SharedWorkspaceDescriptor(
                id: sharedID, zoneName: "RolynShared-\(sharedID.uuidString)", ownerName: CKCurrentUserDefaultName,
                isOwner: true, timeZone: TimeZone.current.identifier, accountName: account, sourceID: workspaceID)
        }
        guard !descriptor.revoked else { throw WorkspaceSharingError.unavailable }
        let original = try await personal.beginSharedMigration(descriptor, sourceID: workspaceID)
        let store: RolynStore
        let cloudShare: WorkspaceCloudShare
        do {
            try checkIdentity(generation)
            let snapshot = try Self.remap(original, sourceID: workspaceID, descriptor: descriptor)
            try Self.validate(snapshot, workspaceID: descriptor.id)
            if !descriptors.contains(where: { $0.id == descriptor.id }) { descriptors.append(descriptor); try persist() }
            _ = try await sync.container.privateCloudDatabase.save(CKRecordZone(zoneID: descriptor.zoneID))
            try checkIdentity(generation)
            try await open(descriptor, generation: generation)
            guard let opened = localStores[descriptor.id] else { throw WorkspaceSharingError.unavailable }
            store = opened
            try await store.installSharedSnapshot(snapshot)
            try checkIdentity(generation)
            try await cloudClient.synchronize(sync)
            try checkIdentity(generation)
            let pending = try await store.pendingSharedEnvelopes()
            try checkIdentity(generation)
            guard pending.isEmpty else { throw WorkspaceSharingError.pendingChanges }
            try await verifyUpload(snapshot, descriptor: descriptor, generation: generation)
            do {
                cloudShare = try await cloudClient.fetchShare(zoneID: descriptor.zoneID, isOwner: true)
            }
            catch let error as CKError where error.code == .unknownItem {
                try checkIdentity(generation)
                let created = CKShare(recordZoneID: descriptor.zoneID)
                created.publicPermission = .none
                created[CKShare.SystemFieldKey.title] = (try await workspaceTitle(descriptor, generation: generation) ?? "Rolyn workspace") as CKRecordValue
                created["timeZone"] = descriptor.timeZone as CKRecordValue
                cloudShare = try await cloudClient.saveShare(created, isOwner: true)
            }
            try checkIdentity(generation)
            collaboration[descriptor.id] = cloudShare.collaboration
            try await personal.finishSharedMigration(sourceID: workspaceID)
        } catch {
            try? await abandonUnfinishedShares()
            throw error
        }
        try checkIdentity(generation)
        descriptor.ready = true
        if let index = descriptors.firstIndex(where: { $0.id == descriptor.id }) { descriptors[index] = descriptor }
        try persist()
        sync.register(descriptor, store: store)
        try await register(descriptor, store: store, generation: generation)
        await didChange?()
        try checkIdentity(generation)
        return cloudShare.share
    }
    func restoreOriginal(id: UUID) async throws {
        guard let descriptor = descriptors.first(where: { $0.id == id }),
              let sourceID = descriptor.sourceID, descriptor.isOwner else { throw WorkspaceSharingError.unavailable }
        let backup = try await personal.migrationBackup(sourceID: sourceID)
        var recovered = descriptor
        recovered.id = UUID()
        var snapshot = try Self.remap(backup, sourceID: sourceID, descriptor: recovered)
        if let index = snapshot.firstIndex(where: { $0.kind == "Workspace" }),
           var object = try JSONSerialization.jsonObject(with: snapshot[index].payload) as? [String: Any] {
            object["name"] = (object["name"] as? String ?? "Workspace") + " (Recovered)"
            snapshot[index].payload = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        }
        try Self.validate(snapshot, workspaceID: recovered.id)
        try await personal.restorePersonalSnapshot(snapshot)
        await didChange?()
    }

    func recoverySummary(id: UUID) async throws -> ArchivedWorkspaceRecoverySummary {
        guard let descriptor = descriptors.first(where: { $0.id == id }),
              let sourceID = descriptor.sourceID, descriptor.isOwner else { throw WorkspaceSharingError.unavailable }
        return try await personal.archivedWorkspaceRecoverySummary(sourceID: sourceID)
    }

    func restoreLatestArchive(id: UUID) async throws -> UUID {
        guard let descriptor = descriptors.first(where: { $0.id == id }),
              let sourceID = descriptor.sourceID, descriptor.isOwner else { throw WorkspaceSharingError.unavailable }
        let restored = try await personal.recoverLatestArchivedWorkspace(sourceID: sourceID)
        await didChange?()
        return restored
    }

    func eraseRecoveryData(erasingPersonalData: @MainActor () async throws -> Void = {}) async throws {
        await beginOperation()
        defer { finishOperation() }
        guard descriptors.allSatisfy(\.revoked) else { throw WorkspaceSharingError.sharedSpacesExist }
        try await erasingPersonalData()
        identityGeneration &+= 1
        await sync.suspendForAccountChange()
        started = false
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
        descriptors = []
        collaboration = [:]
        try persist()
    }

    func recoveryData(id: UUID) throws -> Data {
        let url = root.appendingPathComponent("Recovery/\(id.uuidString)-pending.json")
        guard FileManager.default.fileExists(atPath: url.path) else { throw WorkspaceSharingError.unavailable }
        return try Data(contentsOf: url)
    }

    private func existingShare(_ descriptor: SharedWorkspaceDescriptor, generation: UInt64) async throws -> CKShare {
        var result: WorkspaceCloudShare
        do {
            result = try await cloudClient.fetchShare(zoneID: descriptor.zoneID, isOwner: descriptor.isOwner)
        } catch let error as CKError where error.code == .unknownItem && descriptor.isOwner {
            try checkIdentity(generation)
            let share = CKShare(recordZoneID: descriptor.zoneID)
            share.publicPermission = .none
            share[CKShare.SystemFieldKey.title] = (try await workspaceTitle(descriptor, generation: generation) ?? "Rolyn workspace") as CKRecordValue
            share["timeZone"] = descriptor.timeZone as CKRecordValue
            result = try await cloudClient.saveShare(share, isOwner: true)
        }
        try checkIdentity(generation)
        if descriptor.isOwner, let title = try await workspaceTitle(descriptor, generation: generation),
           result.share[CKShare.SystemFieldKey.title] as? String != title {
            result.share[CKShare.SystemFieldKey.title] = title as CKRecordValue
            result = try await cloudClient.saveShare(result.share, isOwner: true)
            try checkIdentity(generation)
        }
        collaboration[descriptor.id] = result.collaboration
        return result.share
    }

    private func workspaceTitle(_ descriptor: SharedWorkspaceDescriptor, generation: UInt64) async throws -> String? {
        if let store = localStores[descriptor.id] {
            let workspaces: [Workspace] = try await store.all()
            try checkIdentity(generation)
            if let name = workspaces.first(where: { $0.id == descriptor.id })?.name,
               !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return name }
        }
        if let sourceID = descriptor.sourceID {
            let workspaces: [Workspace] = try await personal.all()
            try checkIdentity(generation)
            if let name = workspaces.first(where: { $0.id == sourceID })?.name,
               !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return name }
        }
        return nil
    }

    func refreshCollaboration(workspaceID: UUID) async {
        let generation = identityGeneration
        guard let descriptor = descriptors.first(where: { $0.id == workspaceID || $0.sourceID == workspaceID }),
              descriptor.ready, !descriptor.revoked else { return }
        do {
            let fetched = try await cloudClient.fetchShare(zoneID: descriptor.zoneID, isOwner: descriptor.isOwner)
            try checkIdentity(generation)
            collaboration[descriptor.id] = fetched.collaboration
            errorMessage = nil
        } catch {
            collaboration[descriptor.id] = nil
            errorMessage = error.localizedDescription
        }
    }

    func inviteLink(workspaceID: UUID) async throws -> URL {
        await beginOperation()
        defer { finishOperation() }
        let generation = identityGeneration
        guard let descriptor = descriptors.first(where: { $0.id == workspaceID || $0.sourceID == workspaceID }),
              descriptor.ready, !descriptor.revoked else { throw WorkspaceSharingError.unavailable }
        guard descriptor.isOwner else { throw WorkspaceSharingError.ownerManagesAccess }
        let fetched = try await cloudClient.fetchShare(zoneID: descriptor.zoneID, isOwner: true)
        try checkIdentity(generation)
        let (saved, url) = try await cloudClient.addInviteLink(to: fetched.share)
        try checkIdentity(generation)
        do { _ = try await cloudClient.invitation(for: url); Self.log.notice("invite link resolves") }
        catch { Self.log.error("new invite link does not resolve: \(String(describing: error), privacy: .public)") }
        collaboration[descriptor.id] = saved.collaboration
        return url
    }

    func removeMember(_ memberID: String, workspaceID: UUID) async throws {
        await beginOperation()
        defer { finishOperation() }
        let generation = identityGeneration
        guard let descriptor = descriptors.first(where: { $0.id == workspaceID || $0.sourceID == workspaceID }),
              descriptor.ready, !descriptor.revoked else { throw WorkspaceSharingError.unavailable }
        guard descriptor.isOwner else { throw WorkspaceSharingError.ownerManagesAccess }
        let fetched = try await cloudClient.fetchShare(zoneID: descriptor.zoneID, isOwner: true)
        try checkIdentity(generation)
        if let participant = fetched.share.participants.first(where: { $0.participantID == memberID && $0.role != .owner }) {
            fetched.share.removeParticipant(participant)
            let saved = try await cloudClient.saveShare(fetched.share, isOwner: true)
            try checkIdentity(generation)
            collaboration[descriptor.id] = saved.collaboration
        } else {
            collaboration[descriptor.id] = fetched.collaboration
        }
    }

    @discardableResult
    func accept(_ metadata: CKShare.Metadata) async throws -> UUID {
        await beginOperation()
        defer { finishOperation() }
        return try await accept(WorkspaceShareInvitation(metadata), generation: identityGeneration)
    }

    @discardableResult
    func accept(url: URL) async throws -> UUID {
        await beginOperation()
        defer { finishOperation() }
        let generation = identityGeneration
        let invitation: WorkspaceShareInvitation
        do { invitation = try await cloudClient.invitation(for: url) } catch {
            Self.log.error("invitation lookup failed: \(String(describing: error), privacy: .public)")
            throw error
        }
        try checkIdentity(generation)
        return try await accept(invitation, generation: generation)
    }

    private func accept(_ invitation: WorkspaceShareInvitation, generation: UInt64) async throws -> UUID {
        guard invitation.containerIdentifier == DataStack.cloudKitContainerIdentifier,
              invitation.zoneID.zoneName.hasPrefix("RolynShared-"),
              let workspaceID = UUID(uuidString: String(invitation.zoneID.zoneName.dropFirst("RolynShared-".count))) else {
            throw WorkspaceSharingError.invalidData
        }
        _ = try await verifyAccount(generation: generation)
        let previouslyAccepted = descriptors.contains {
            $0.zoneID == invitation.zoneID && !$0.revoked && !$0.isOwner
        }
        if !invitation.isAlreadyAccepted && !previouslyAccepted {
            do { try await cloudClient.accept(invitation) } catch {
                Self.log.error("accept failed: \(String(describing: error), privacy: .public)")
                throw error
            }
        }
        try checkIdentity(generation)
        sync.requireReplay()
        do {
            try await discover(generation: generation)
            try await cloudClient.synchronize(sync)
        } catch where SharingInvitationInbox.isNoLongerValid(error) {
            Self.log.error("download after accept failed: \(String(describing: error), privacy: .public)")
            throw WorkspaceSharingError.sharedDataPending
        }
        try checkIdentity(generation)
        guard let descriptor = descriptors.first(where: { $0.id == workspaceID && $0.zoneID == invitation.zoneID }),
              descriptor.ready, !descriptor.revoked, let store = localStores[workspaceID] else {
            throw WorkspaceSharingError.sharedDataPending
        }
        let workspaces: [Workspace] = try await store.all()
        try checkIdentity(generation)
        let accounts: [Account] = try await store.all(workspaceId: workspaceID)
        try checkIdentity(generation)
        guard workspaces.contains(where: { $0.id == workspaceID }), !accounts.isEmpty else {
            throw WorkspaceSharingError.sharedDataPending
        }
        await didChange?()
        try checkIdentity(generation)
        return workspaceID
    }
    func leaveOrDelete(id: UUID) async throws {
        await beginOperation()
        defer { finishOperation() }
        let generation = identityGeneration
        guard let descriptor = descriptors.first(where: { $0.id == id }) else { throw WorkspaceSharingError.unavailable }
        _ = try await verifyAccount(generation: generation)
        if let store = localStores[id] {
            let pending = try await store.pendingSharedEnvelopes()
            try checkIdentity(generation)
            try SharedFiles.write(SharedRecordCodec.encode(pending),
                to: root.appendingPathComponent("Recovery/\(id.uuidString)-pending.json"))
        }
        if descriptor.isOwner { _ = try await sync.container.privateCloudDatabase.deleteRecordZone(withID: descriptor.zoneID) }
        else {
            _ = try await sync.container.sharedCloudDatabase.deleteRecord(withID: CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: descriptor.zoneID))
        }
        try checkIdentity(generation)
        await quarantine(descriptor.zoneID)
    }
    private func quarantine(_ zone: CKRecordZone.ID) async {
        guard let index = descriptors.firstIndex(where: { $0.zoneID == zone }) else { return }
        let id = descriptors[index].id
        collaboration[id] = nil
        if let store = localStores[id] {
            await store.lockSharedWrites(true)
            do {
                let pending = try await store.pendingSharedEnvelopes()
                if !pending.isEmpty { try SharedFiles.write(SharedRecordCodec.encode(pending), to: root.appendingPathComponent("Recovery/\(id.uuidString)-pending.json")) }
                try await store.clearSharedProjection()
            } catch { errorMessage = error.localizedDescription }
        }
        descriptors[index].revoked = true
        do { try persist() } catch { errorMessage = error.localizedDescription }
        await router.unregister(id: id)
        do { try await router.ensureVisibleWorkspace() } catch { errorMessage = error.localizedDescription }
        sync.unregister(zone)
        localStores.removeValue(forKey: id)
        await didChange?()
    }
    private func verifyUpload(_ snapshot: [SharedEntity], descriptor: SharedWorkspaceDescriptor, generation: UInt64) async throws {
        var token: CKServerChangeToken?
        var found: [String: SharedEntity] = [:]
        repeat {
            let page = try await sync.container.privateCloudDatabase.recordZoneChanges(inZoneWith: descriptor.zoneID, since: token)
            try checkIdentity(generation)
            for (_, result) in page.modificationResultsByID {
                let record = try result.get().record
                if record.recordType == "RolynSharedEntityV1" {
                    let envelope = try sync.decode(record)
                    if !envelope.deleted { found[envelope.entity.key] = envelope.entity }
                }
            }
            token = page.changeToken
            if !page.moreComing { break }
        } while true
        guard found.count == snapshot.count, snapshot.allSatisfy({ found[$0.key] == $0 }) else { throw WorkspaceSharingError.invalidData }
    }
    nonisolated static func newSharedID(account: String, workspaceID: UUID, existingZoneNames: Set<String>, forceFresh: Bool = false) -> UUID {
        let stable = SharedIdentity.uuid("workspace:\(account):\(workspaceID.uuidString)")
        guard forceFresh || existingZoneNames.contains("RolynShared-\(stable.uuidString)") else { return stable }
        return SharedIdentity.uuid("workspace:\(account):\(workspaceID.uuidString):\(UUID().uuidString)")
    }
    nonisolated static func remap(_ source: [SharedEntity], sourceID: UUID, descriptor: SharedWorkspaceDescriptor) throws -> [SharedEntity] {
        var mapping: [UUID: UUID] = [:]
        for entity in source {
            mapping[entity.id] = (entity.kind == "Merchant" || entity.id == Category.uncategorizedId) ? entity.id : SharedIdentity.uuid("\(descriptor.id):\(entity.id)")
        }
        for group in try SharedRecordCodec.groupIDs(in: source) { mapping[group] = SharedIdentity.uuid("\(descriptor.id):\(group)") }
        mapping[sourceID] = descriptor.id
        return try source.map { entity in
            guard var object = try JSONSerialization.jsonObject(with: entity.payload) as? [String: Any], let id = mapping[entity.id] else { throw WorkspaceSharingError.invalidData }
            for (key, value) in object where key == "id" || key.hasSuffix("Id") {
                if let text = value as? String, let uuid = UUID(uuidString: text), let replacement = mapping[uuid] { object[key] = replacement.uuidString }
            }
            if entity.kind == "Category" { object["workspaceId"] = descriptor.id.uuidString }
            let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
            return try SharedRecordCodec.canonical(SharedEntity(kind: entity.kind, id: id, payload: data))
        }
    }
    nonisolated static func validate(_ entities: [SharedEntity], workspaceID: UUID) throws {
        guard Set(entities.map(\.key)).count == entities.count,
              entities.filter({ $0.kind == "Workspace" }).map(\.id) == [workspaceID] else { throw WorkspaceSharingError.invalidData }
        let accounts = Set(entities.filter { $0.kind == "Account" }.map(\.id))
        let categories = Set(entities.filter { $0.kind == "Category" }.map(\.id))
        let groups = try SharedRecordCodec.groupIDs(in: entities)
        let goals = Set(entities.filter { $0.kind == "Goal" }.map(\.id))
        guard !accounts.isEmpty else { throw WorkspaceSharingError.invalidData }
        for entity in entities {
            let object = try JSONSerialization.jsonObject(with: entity.payload) as? [String: Any] ?? [:]
            func id(_ key: String) -> UUID? { (object[key] as? String).flatMap(UUID.init(uuidString:)) }
            if ["Account", "Category", "Budget", "Subscription", "Goal", "GoalEntry", "QuickTemplate"].contains(entity.kind), id("workspaceId") != workspaceID { throw WorkspaceSharingError.invalidData }
            if entity.kind == "GoalEntry" {
                guard let goal = id("goalId"), goals.contains(goal) else { throw WorkspaceSharingError.invalidData }
            }
            if ["Transaction", "RecurringRule", "QuickTemplate"].contains(entity.kind) {
                guard let account = id("accountId"), accounts.contains(account) else { throw WorkspaceSharingError.invalidData }
                if let target = id("transferToAccountId"), !accounts.contains(target) { throw WorkspaceSharingError.crossWorkspaceTransfer }
            }
            for key in ["categoryId", "subcategoryId", "parentId"] {
                guard let category = id(key), !categories.contains(category) else { continue }
                guard entity.kind == "Budget", groups.contains(category) else { throw WorkspaceSharingError.invalidData }
            }
        }
    }
}

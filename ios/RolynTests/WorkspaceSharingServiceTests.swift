import XCTest
import SwiftData
import CloudKit
@testable import Rolyn

@MainActor
final class WorkspaceSharingServiceTests: XCTestCase {
    private func makePersonal() throws -> RolynStore {
        RolynStore(modelContainer: try DataStack.makeContainer(inMemory: true))
    }
    private func shared(id: UUID, name: String? = "Family budget") async throws -> RolynStore {
        let schema = Schema(RolynSchema.models + [SharedSyncRecord.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let store = RolynStore(modelContainer: try ModelContainer(for: schema, configurations: [config]))
        await store.configureSharing(
            SharedWorkspaceDescriptor(id: id, zoneName: "RolynShared-\(id)", ownerName: "fixture-owner",
                                      isOwner: false, timeZone: "UTC", accountName: "fixture-account", ready: true),
            deviceID: "fixture-device", didCommit: {}
        )
        if let name { try await store.save(Workspace(id: id, name: name)) }
        return store
    }
    private func root() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
    private func makeZone(id: UUID) -> CKRecordZone {
        CKRecordZone(zoneID: .init(zoneName: "RolynShared-\(id)", ownerName: "fixture-owner"))
    }
    private func cloudShare(_ zone: CKRecordZone, owner: Bool = false) -> WorkspaceCloudShare {
        let share = CKShare(recordZoneID: zone.zoneID)
        share[CKShare.SystemFieldKey.title] = "Cloud family budget" as CKRecordValue
        share["timeZone"] = "UTC" as CKRecordValue
        return WorkspaceCloudShare(share: share,
            collaboration: .init(acceptedMembers: 1, pendingMembers: 1,
                                 workspaceName: "Cloud family budget", isOwner: owner))
    }

    func testFirstShareUsesStableZoneWhenNoEarlierZoneExists() {
        let workspace = UUID()
        let first = WorkspaceSharingService.newSharedID(account: "fixture-account", workspaceID: workspace, existingZoneNames: [])
        let again = WorkspaceSharingService.newSharedID(account: "fixture-account", workspaceID: workspace, existingZoneNames: [])
        XCTAssertEqual(first, again)
    }

    func testShareAfterUnfinishedAttemptLeavesEarlierZoneAndItsDataUntouched() {
        let workspace = UUID()
        let stable = WorkspaceSharingService.newSharedID(account: "fixture-account", workspaceID: workspace, existingZoneNames: [])
        let earlierZone = "RolynShared-\(stable.uuidString)"
        let fresh = WorkspaceSharingService.newSharedID(account: "fixture-account", workspaceID: workspace, existingZoneNames: [earlierZone])
        XCTAssertNotEqual(fresh, stable)
        XCTAssertNotEqual("RolynShared-\(fresh.uuidString)", earlierZone)
    }

    func testContinueSharingMovesUnfinishedMigrationToFreshZone() async throws {
        let personal = try makePersonal()
        let workspace = Workspace(id: UUID(), name: "Home")
        try await personal.save(workspace)
        try await personal.save(Account(id: UUID(), workspaceId: workspace.id, name: "Cash", iconAsset: "banknote", currency: .pln, initialBalance: .zero(.pln), sortOrder: 0, isMain: false))
        let first = SharedWorkspaceDescriptor(id: UUID(), zoneName: "RolynShared-first", ownerName: "fixture-owner",
            isOwner: true, timeZone: "UTC", accountName: "fixture-account", sourceID: workspace.id)
        _ = try await personal.beginSharedMigration(first, sourceID: workspace.id)
        var fresh = first
        fresh.id = WorkspaceSharingService.newSharedID(account: "fixture-account", workspaceID: workspace.id,
                                                       existingZoneNames: [first.zoneName], forceFresh: true)
        fresh.zoneName = "RolynShared-\(fresh.id.uuidString)"
        try await personal.retargetSharedMigration(sourceID: workspace.id, to: fresh)
        let migrations = try await personal.sharedMigrations()
        let migration = try XCTUnwrap(migrations.first)
        XCTAssertEqual(migration.id, fresh.id)
        XCTAssertEqual(migration.zoneName, fresh.zoneName)
        XCTAssertNotEqual(migration.id, first.id)
        let backup = try await personal.migrationBackup(sourceID: workspace.id)
        XCTAssertFalse(backup.isEmpty)
    }

    func testRestoreUnlocksWorkspaceLeftByFailedShare() async throws {
        let personal = try makePersonal()
        try await personal.seedIfNeeded()
        let stuck = SharedWorkspaceDescriptor(id: UUID(), zoneName: "RolynShared-stuck", ownerName: "fixture-owner",
            isOwner: true, timeZone: "UTC", accountName: "fixture-account", sourceID: Workspace.defaultId)
        _ = try await personal.beginSharedMigration(stuck, sourceID: Workspace.defaultId)
        let router = WorkspaceStoreRouter(personal: personal)
        let folder = try root()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode([stuck]).write(to: folder.appendingPathComponent("workspaces.json"))
        let service = WorkspaceSharingService(personal: personal, router: router, root: folder, cloudClient: CloudSpy())

        try await service.restore()

        XCTAssertTrue(service.descriptors.isEmpty)

        let expense = Transaction(id: UUID(), money: Money(amountMinor: 1200, currency: .pln), kind: .expense,
            date: Date(timeIntervalSince1970: 1_800_000_000), accountId: Account.defaultCashId, categoryId: nil,
            comment: "", needsReview: false, recurringRuleId: nil)
        try await router.save(expense)
    }

    func testEmptyLocalStateDiscoversPreviouslyAcceptedWorkspaceOnSecondDevice() async throws {
        let id = UUID(), zone = makeZone(id: id)
        let store = try await shared(id: id)
        let personal = try makePersonal()
        try await personal.seedIfNeeded()
        let router = WorkspaceStoreRouter(personal: personal)
        let cloud = CloudSpy()
        cloud.sharedZones = [zone]
        cloud.shares[zone.zoneID] = cloudShare(zone)
        let service = WorkspaceSharingService(personal: personal, router: router, root: try root(),
                                             cloudClient: cloud, storeFactory: { _ in store })

        await service.refresh()

        XCTAssertNil(service.errorMessage)
        XCTAssertEqual(service.descriptors.map(\.id), [id])
        XCTAssertEqual(service.collaboration[id]?.acceptedMembers, 1)
        XCTAssertEqual(service.collaboration[id]?.pendingMembers, 1)
        let workspaces: [Workspace] = try await router.all()
        XCTAssertTrue(workspaces.contains { $0.id == id })
    }

    func testReopeningAcceptedInvitationIsIdempotentAndReturnsHydratedWorkspace() async throws {
        let id = UUID(), zone = makeZone(id: id), store = try await shared(id: id)
        let personal = try makePersonal(), router = WorkspaceStoreRouter(personal: personal)
        let cloud = CloudSpy()
        cloud.sharedZones = [zone]
        cloud.shares[zone.zoneID] = cloudShare(zone)
        cloud.currentInvitation = WorkspaceShareInvitation(containerIdentifier: DataStack.cloudKitContainerIdentifier,
                                                           zoneID: zone.zoneID, isAlreadyAccepted: false)
        let service = WorkspaceSharingService(personal: personal, router: router, root: try root(),
                                             cloudClient: cloud, storeFactory: { _ in store })
        let url = try XCTUnwrap(URL(string: "https://www.icloud.com/share/fixture"))

        let first = try await service.accept(url: url)
        let second = try await service.accept(url: url)

        XCTAssertEqual(first, id)
        XCTAssertEqual(second, id)
        XCTAssertEqual(cloud.acceptanceCalls, 1)
        XCTAssertEqual(service.descriptors.count, 1)
    }

    func testAcceptanceWaitsForHydrationAndRetryDoesNotAcceptAgain() async throws {
        let id = UUID(), zone = makeZone(id: id), store = try await shared(id: id, name: nil)
        let personal = try makePersonal(), router = WorkspaceStoreRouter(personal: personal)
        let cloud = CloudSpy()
        cloud.sharedZones = [zone]
        cloud.shares[zone.zoneID] = cloudShare(zone)
        cloud.currentInvitation = WorkspaceShareInvitation(containerIdentifier: DataStack.cloudKitContainerIdentifier,
                                                           zoneID: zone.zoneID, isAlreadyAccepted: false)
        let service = WorkspaceSharingService(personal: personal, router: router, root: try root(),
                                             cloudClient: cloud, storeFactory: { _ in store })
        let url = try XCTUnwrap(URL(string: "https://www.icloud.com/share/fixture"))
        do {
            _ = try await service.accept(url: url)
            XCTFail("Acceptance cannot activate an empty workspace")
        } catch WorkspaceSharingError.sharedDataPending {}

        cloud.synchronization = { try await store.save(Workspace(id: id, name: "Downloaded family budget")) }
        let accepted = try await service.accept(url: url)

        XCTAssertEqual(accepted, id)
        XCTAssertEqual(cloud.acceptanceCalls, 1)
        let accounts: [Account] = try await store.all(workspaceId: id)
        XCTAssertFalse(accounts.isEmpty)
    }

    func testMissingZoneRightAfterAcceptanceIsADownloadDelayNotADeadLink() async throws {
        let id = UUID(), zone = makeZone(id: id), store = try await shared(id: id)
        let personal = try makePersonal(), router = WorkspaceStoreRouter(personal: personal)
        let cloud = CloudSpy()
        cloud.sharedZones = [zone]
        cloud.shares[zone.zoneID] = cloudShare(zone)
        cloud.currentInvitation = WorkspaceShareInvitation(containerIdentifier: DataStack.cloudKitContainerIdentifier,
                                                           zoneID: zone.zoneID, isAlreadyAccepted: false)
        cloud.synchronization = { throw CKError(.zoneNotFound) }
        let service = WorkspaceSharingService(personal: personal, router: router, root: try root(),
                                             cloudClient: cloud, storeFactory: { _ in store })
        let url = try XCTUnwrap(URL(string: "https://www.icloud.com/share/fixture"))

        do {
            _ = try await service.accept(url: url)
            XCTFail("A zone that is not downloaded yet must not end the invitation")
        } catch WorkspaceSharingError.sharedDataPending {}
        XCTAssertEqual(cloud.acceptanceCalls, 1)

        cloud.synchronization = nil
        let accepted = try await service.accept(url: url)
        XCTAssertEqual(accepted, id)
        XCTAssertEqual(cloud.acceptanceCalls, 1)
    }

    func testAcceptanceWaitsForActiveRefreshWithoutConcurrentSynchronization() async throws {
        let id = UUID(), zone = makeZone(id: id), store = try await shared(id: id)
        let personal = try makePersonal(), router = WorkspaceStoreRouter(personal: personal)
        let cloud = CloudSpy()
        cloud.sharedZones = [zone]
        cloud.shares[zone.zoneID] = cloudShare(zone)
        cloud.currentInvitation = WorkspaceShareInvitation(containerIdentifier: DataStack.cloudKitContainerIdentifier,
                                                           zoneID: zone.zoneID, isAlreadyAccepted: true)
        let service = WorkspaceSharingService(personal: personal, router: router, root: try root(),
                                             cloudClient: cloud, storeFactory: { _ in store })
        let enteredRefreshSync = expectation(description: "Refresh is waiting for cloud sync")
        var releaseRefreshSync: CheckedContinuation<Void, Never>?
        cloud.synchronization = {
            if cloud.synchronizationCalls == 1 {
                await withCheckedContinuation { continuation in
                    releaseRefreshSync = continuation
                    enteredRefreshSync.fulfill()
                }
            }
        }
        let refresh = Task { await service.refresh() }
        await fulfillment(of: [enteredRefreshSync], timeout: 5)
        XCTAssertTrue(service.busy)

        await service.refresh()
        XCTAssertEqual(cloud.synchronizationCalls, 1)
        let enteredAcceptance = expectation(description: "Acceptance has started")
        let url = try XCTUnwrap(URL(string: "https://www.icloud.com/share/fixture"))
        let acceptance = Task {
            enteredAcceptance.fulfill()
            return try await service.accept(url: url)
        }
        await fulfillment(of: [enteredAcceptance], timeout: 5)
        releaseRefreshSync?.resume()
        releaseRefreshSync = nil
        await refresh.value
        let accepted = try await acceptance.value

        XCTAssertEqual(accepted, id)
        XCTAssertEqual(cloud.synchronizationCalls, 2)
        XCTAssertEqual(cloud.maximumConcurrentSynchronizations, 1)
        XCTAssertNil(service.errorMessage)
        XCTAssertFalse(service.busy)
    }

    func testIdentityInvalidationPreventsSuspendedDiscoveryFromExposingOldWorkspace() async throws {
        let id = UUID(), zone = makeZone(id: id), store = try await shared(id: id)
        let personal = try makePersonal(), router = WorkspaceStoreRouter(personal: personal)
        let cloud = CloudSpy()
        cloud.sharedZones = [zone]
        cloud.shares[zone.zoneID] = cloudShare(zone)
        let service = WorkspaceSharingService(personal: personal, router: router, root: try root(),
                                             cloudClient: cloud, storeFactory: { _ in store })
        try await service.restore()
        let enteredFetch = expectation(description: "Old account share fetch is suspended")
        var releaseFetch: CheckedContinuation<Void, Never>?
        cloud.shareFetch = {
            await withCheckedContinuation { continuation in
                releaseFetch = continuation
                enteredFetch.fulfill()
            }
        }
        let refresh = Task { await service.refresh() }
        await fulfillment(of: [enteredFetch], timeout: 5)

        await service.sync.didChangeAccount?()
        let afterInvalidation: [Workspace] = try await router.all()
        XCTAssertFalse(afterInvalidation.contains { $0.id == id })
        releaseFetch?.resume()
        releaseFetch = nil
        await refresh.value

        let afterOldFetch: [Workspace] = try await router.all()
        XCTAssertFalse(afterOldFetch.contains { $0.id == id })
        XCTAssertTrue(service.descriptors.isEmpty)
        XCTAssertNil(service.collaboration[id])
        XCTAssertEqual(cloud.synchronizationCalls, 0)
        XCTAssertNotNil(service.errorMessage)
        XCTAssertFalse(service.busy)
    }

    func testIdentityInvalidationRejectsSuspendedAccountVerification() async throws {
        let personal = try makePersonal(), router = WorkspaceStoreRouter(personal: personal)
        let cloud = CloudSpy()
        let service = WorkspaceSharingService(personal: personal, router: router, root: try root(), cloudClient: cloud)
        try await service.restore()
        let enteredAccountLookup = expectation(description: "Old account lookup is suspended")
        var releaseAccountLookup: CheckedContinuation<Void, Never>?
        cloud.accountLookup = {
            await withCheckedContinuation { continuation in
                releaseAccountLookup = continuation
                enteredAccountLookup.fulfill()
            }
        }
        let refresh = Task { await service.refresh() }
        await fulfillment(of: [enteredAccountLookup], timeout: 5)

        await service.sync.didChangeAccount?()
        releaseAccountLookup?.resume()
        releaseAccountLookup = nil
        await refresh.value

        XCTAssertEqual(cloud.startSyncCalls, 0)
        XCTAssertEqual(cloud.synchronizationCalls, 0)
        XCTAssertNotNil(service.errorMessage)
        XCTAssertFalse(service.busy)
    }

    func testParticipantSummarySeparatesPendingAcceptedAndOwner() {
        let summary = CloudKitWorkspaceSharingClient.summarize(
            workspaceName: "Family", isOwner: true,
            participants: [.init(role: .owner, status: .accepted), .init(role: .privateUser, status: .accepted),
                           .init(role: .privateUser, status: .pending), .init(role: .privateUser, status: .removed),
                           .init(role: .unknown, status: .unknown)]
        )
        XCTAssertEqual(summary.acceptedMembers, 1)
        XCTAssertEqual(summary.pendingMembers, 1)
        XCTAssertEqual(summary.workspaceName, "Family")
        XCTAssertTrue(summary.isOwner)
    }

    func testMemberListShowsWhoJoinedFirstThenWhoIsStillInvited() {
        let summary = CloudKitWorkspaceSharingClient.summarize(
            workspaceName: "Family", isOwner: true,
            participants: [.init(id: "owner", name: "Maria", role: .owner, status: .accepted),
                           .init(id: "kate", name: "Kate", contact: "kate@example.com", role: .privateUser, status: .pending),
                           .init(id: "anna", name: "Anna", role: .privateUser, status: .accepted),
                           .init(id: "gone", name: "Gone", role: .privateUser, status: .removed),
                           .init(id: "mail", contact: "friend@example.com", role: .privateUser, status: .pending)]
        )
        XCTAssertEqual(summary.members.map(\.id), ["anna", "mail", "kate"])
        XCTAssertEqual(summary.members.map(\.title), ["Anna", "friend@example.com", "Kate"])
        XCTAssertEqual(summary.members.map(\.detail), [nil, nil, "kate@example.com"])
        XCTAssertEqual(summary.members.map(\.isPending), [false, true, true])
    }

    func testOwnerGetsAFreshOneTimeLinkForEachInvitation() async throws {
        let id = UUID(), zone = makeZone(id: id), store = try await shared(id: id)
        let personal = try makePersonal(), router = WorkspaceStoreRouter(personal: personal)
        let cloud = CloudSpy()
        cloud.privateZones = [zone]
        cloud.shares[zone.zoneID] = cloudShare(zone, owner: true)
        let service = WorkspaceSharingService(personal: personal, router: router, root: try root(),
                                             cloudClient: cloud, storeFactory: { _ in store })
        await service.refresh()

        let first = try await service.inviteLink(workspaceID: id)
        let second = try await service.inviteLink(workspaceID: id)

        XCTAssertNotEqual(first, second)
        XCTAssertEqual(service.collaboration[id]?.pendingMembers, 2)
        XCTAssertFalse(service.busy)
    }

    func testMembersCannotCreateInvitationLinks() async throws {
        let id = UUID(), zone = makeZone(id: id), store = try await shared(id: id)
        let personal = try makePersonal(), router = WorkspaceStoreRouter(personal: personal)
        let cloud = CloudSpy()
        cloud.sharedZones = [zone]
        cloud.shares[zone.zoneID] = cloudShare(zone)
        let service = WorkspaceSharingService(personal: personal, router: router, root: try root(),
                                             cloudClient: cloud, storeFactory: { _ in store })
        await service.refresh()

        do {
            _ = try await service.inviteLink(workspaceID: id)
            XCTFail("Only the owner invites people")
        } catch WorkspaceSharingError.ownerManagesAccess {}
        XCTAssertEqual(cloud.inviteLinks, 0)
    }

    func testOnlyTheOwnerCanCancelInvitations() async throws {
        let id = UUID(), zone = makeZone(id: id), store = try await shared(id: id)
        let personal = try makePersonal(), router = WorkspaceStoreRouter(personal: personal)
        let cloud = CloudSpy()
        cloud.sharedZones = [zone]
        cloud.shares[zone.zoneID] = cloudShare(zone)
        let service = WorkspaceSharingService(personal: personal, router: router, root: try root(),
                                             cloudClient: cloud, storeFactory: { _ in store })
        await service.refresh()

        do {
            try await service.removeMember("someone", workspaceID: id)
            XCTFail("A member cannot cancel another person's invitation")
        } catch WorkspaceSharingError.ownerManagesAccess {}
        XCTAssertTrue(cloud.savedTitles.isEmpty)
        XCTAssertFalse(service.busy)
    }

    func testInitialICloudAvailabilityErrorsDoNotClaimAnAccountChanged() {
        XCTAssertNil(CloudKitWorkspaceSharingClient.availabilityError(for: .available))
        guard case .iCloudUnavailable? = CloudKitWorkspaceSharingClient.availabilityError(for: .noAccount),
              case .iCloudRestricted? = CloudKitWorkspaceSharingClient.availabilityError(for: .restricted),
              case .iCloudTemporarilyUnavailable? = CloudKitWorkspaceSharingClient.availabilityError(for: .temporarilyUnavailable),
              case .iCloudTemporarilyUnavailable? = CloudKitWorkspaceSharingClient.availabilityError(for: .couldNotDetermine) else {
            return XCTFail("Initial iCloud availability needs actionable sign-in, restriction or retry guidance")
        }
    }

    func testOwnerShareTitleUsesActualWorkspaceName() async throws {
        let id = UUID(), zone = makeZone(id: id), store = try await shared(id: id, name: "Our household")
        let personal = try makePersonal(), router = WorkspaceStoreRouter(personal: personal)
        let cloud = CloudSpy()
        cloud.privateZones = [zone]
        cloud.shares[zone.zoneID] = cloudShare(zone, owner: true)
        let service = WorkspaceSharingService(personal: personal, router: router, root: try root(),
                                             cloudClient: cloud, storeFactory: { _ in store })
        await service.refresh()

        let share = try await service.share(workspaceID: id)

        XCTAssertEqual(share[CKShare.SystemFieldKey.title] as? String, "Our household")
        XCTAssertEqual(cloud.savedTitles, ["Our household"])
        XCTAssertEqual(service.collaboration[id]?.workspaceName, "Our household")
    }

    func testParticipantRefreshFailureClearsPreviouslyLoadedMemberCounts() async throws {
        let id = UUID(), zone = makeZone(id: id), store = try await shared(id: id)
        let personal = try makePersonal(), router = WorkspaceStoreRouter(personal: personal)
        let cloud = CloudSpy()
        cloud.sharedZones = [zone]
        cloud.shares[zone.zoneID] = cloudShare(zone)
        let service = WorkspaceSharingService(personal: personal, router: router, root: try root(),
                                             cloudClient: cloud, storeFactory: { _ in store })
        await service.refresh()
        XCTAssertNotNil(service.collaboration[id])
        cloud.shareError = CKError(.networkUnavailable)

        await service.refreshCollaboration(workspaceID: id)

        XCTAssertNil(service.collaboration[id])
        XCTAssertNotNil(service.errorMessage)
    }

    func testParticipantsLoadWhileALongSyncIsRunning() async throws {
        let id = UUID(), zone = makeZone(id: id), store = try await shared(id: id)
        let personal = try makePersonal(), router = WorkspaceStoreRouter(personal: personal)
        let cloud = CloudSpy()
        cloud.sharedZones = [zone]
        cloud.shares[zone.zoneID] = cloudShare(zone)
        let service = WorkspaceSharingService(personal: personal, router: router, root: try root(),
                                             cloudClient: cloud, storeFactory: { _ in store })
        await service.refresh()
        let enteredSync = expectation(description: "A second sync is hanging")
        var releaseSync: CheckedContinuation<Void, Never>?
        cloud.synchronization = {
            await withCheckedContinuation { continuation in
                releaseSync = continuation
                enteredSync.fulfill()
            }
        }
        let hangingRefresh = Task { await service.refresh() }
        await fulfillment(of: [enteredSync], timeout: 5)
        XCTAssertTrue(service.busy)

        await service.refreshCollaboration(workspaceID: id)

        XCTAssertEqual(service.collaboration[id]?.acceptedMembers, 1)
        XCTAssertEqual(service.collaboration[id]?.pendingMembers, 1)
        releaseSync?.resume()
        await hangingRefresh.value
    }

    private final class CloudSpy: WorkspaceSharingCloudClient {
        var privateZones: [CKRecordZone] = []
        var sharedZones: [CKRecordZone] = []
        var shares: [CKRecordZone.ID: WorkspaceCloudShare] = [:]
        var currentInvitation: WorkspaceShareInvitation?
        var acceptanceCalls = 0
        var savedTitles: [String] = []
        var shareError: Error?
        var synchronization: (@MainActor () async throws -> Void)?
        var accountLookup: (@MainActor () async -> Void)?
        var shareFetch: (@MainActor () async -> Void)?
        var startSyncCalls = 0
        var synchronizationCalls = 0
        var maximumConcurrentSynchronizations = 0
        private var activeSynchronizations = 0
        func accountName() async throws -> String {
            await accountLookup?()
            return "fixture-account"
        }
        func zones(isOwner: Bool) async throws -> [CKRecordZone] { isOwner ? privateZones : sharedZones }
        func fetchShare(zoneID: CKRecordZone.ID, isOwner: Bool) async throws -> WorkspaceCloudShare {
            await shareFetch?()
            if let shareError { throw shareError }
            return try XCTUnwrap(shares[zoneID])
        }
        func saveShare(_ share: CKShare, isOwner: Bool) async throws -> WorkspaceCloudShare {
            savedTitles.append(share[CKShare.SystemFieldKey.title] as? String ?? "")
            let saved = WorkspaceCloudShare(share: share,
                collaboration: CloudKitWorkspaceSharingClient.collaboration(for: share, isOwner: isOwner))
            shares[share.recordID.zoneID] = saved
            return saved
        }
        var inviteLinks = 0
        func addInviteLink(to share: CKShare) async throws -> (WorkspaceCloudShare, URL) {
            inviteLinks += 1
            let saved = WorkspaceCloudShare(share: share, collaboration: .init(
                acceptedMembers: 0, pendingMembers: inviteLinks, workspaceName: nil, isOwner: true))
            shares[share.recordID.zoneID] = saved
            return (saved, try XCTUnwrap(URL(string: "https://www.icloud.com/share/one-time-\(inviteLinks)")))
        }
        func invitation(for url: URL) async throws -> WorkspaceShareInvitation {
            guard let currentInvitation else { throw CKError(.unknownItem) }
            return currentInvitation
        }
        func accept(_ invitation: WorkspaceShareInvitation) async throws { acceptanceCalls += 1 }
        func startSync(_ sync: WorkspaceSyncService, account: String) throws { startSyncCalls += 1 }
        func synchronize(_ sync: WorkspaceSyncService) async throws {
            synchronizationCalls += 1
            activeSynchronizations += 1
            maximumConcurrentSynchronizations = max(maximumConcurrentSynchronizations, activeSynchronizations)
            defer { activeSynchronizations -= 1 }
            guard activeSynchronizations == 1 else { throw WorkspaceSharingError.pendingChanges }
            try await synchronization?()
        }
    }
}

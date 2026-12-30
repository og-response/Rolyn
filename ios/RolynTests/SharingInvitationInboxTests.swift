import XCTest
import SwiftData
import CloudKit
@testable import Rolyn

@MainActor
final class SharingInvitationInboxTests: XCTestCase {
    private enum Failure: Error { case offline }
    private func root() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }
    private let first = URL(string: "https://www.icloud.com/share/first-test-invitation")!
    private let second = URL(string: "https://www.icloud.com/share/second-test-invitation")!

    func testInvitationWaitsForBootstrapAndDuplicateCallbacksAreCoalesced() async {
        let inbox = SharingInvitationInbox(root: root())
        inbox.append(url: first)
        inbox.append(url: first)
        await inbox.processPending()
        XCTAssertEqual(inbox.pending.count, 1)
        var received: [URL?] = []
        inbox.receive = { received.append($0.url) }
        await inbox.processPending()
        XCTAssertEqual(received, [first])
        XCTAssertTrue(inbox.pending.isEmpty)
    }

    func testFailedAcceptanceSurvivesReopenAndIsRemovedOnlyAfterSuccess() async {
        let directory = root()
        let inbox = SharingInvitationInbox(root: directory)
        inbox.receive = { _ in throw Failure.offline }
        inbox.append(url: first)
        await inbox.processPending()
        XCTAssertNotNil(inbox.errorMessage)
        XCTAssertEqual(inbox.pending.count, 1)

        let reopened = SharingInvitationInbox(root: directory)
        XCTAssertEqual(reopened.pending.first?.url, first)
        var attempts = 0
        reopened.receive = { _ in attempts += 1 }
        await reopened.processPending()
        XCTAssertEqual(attempts, 1)
        XCTAssertTrue(reopened.pending.isEmpty)
        XCTAssertTrue(SharingInvitationInbox(root: directory).pending.isEmpty)
    }

    func testInvitationsArrivingDuringAcceptanceAreNotDropped() async {
        let inbox = SharingInvitationInbox(root: root())
        var received: [URL?] = []
        inbox.receive = { invitation in
            received.append(invitation.url)
            if invitation.url == self.first { inbox.append(url: self.second) }
        }
        inbox.append(url: first)
        await inbox.processPending()
        XCTAssertEqual(received, [first, second])
        XCTAssertTrue(inbox.pending.isEmpty)
    }

    func testDiscardFailedInvitationAllowsNextInvitationToProceed() async {
        let inbox = SharingInvitationInbox(root: root())
        inbox.append(url: first)
        inbox.append(url: second)
        var received: [URL?] = []
        inbox.receive = { invitation in
            if invitation.url == self.first { throw Failure.offline }
            received.append(invitation.url)
        }
        await inbox.processPending()
        inbox.discardFirst()
        await inbox.processPending()
        XCTAssertEqual(received, [second])
        XCTAssertTrue(inbox.pending.isEmpty)
    }

    func testCancelledInvitationLeavesTheQueueWithAPlainExplanation() async {
        let directory = root()
        let inbox = SharingInvitationInbox(root: directory)
        inbox.receive = { _ in throw CKError(.unknownItem) }
        inbox.append(url: first)
        await inbox.processPending()

        XCTAssertTrue(inbox.pending.isEmpty)
        XCTAssertTrue(inbox.errorMessage?.hasPrefix(SharingInvitationInbox.noLongerValidMessage) == true)
        XCTAssertTrue(inbox.errorMessage?.contains("iCloud code \(CKError.Code.unknownItem.rawValue)") == true)
        XCTAssertFalse(inbox.canDismissFailedInvitation)
        XCTAssertTrue(SharingInvitationInbox(root: directory).pending.isEmpty)
    }

    func testDeadLinksAheadInTheQueueDoNotBlockTheFreshInvitation() async {
        let inbox = SharingInvitationInbox(root: root())
        inbox.append(url: first)
        inbox.append(url: second)
        var joined: [URL?] = []
        inbox.receive = { invitation in
            if invitation.url == self.first { throw CKError(.unknownItem) }
            joined.append(invitation.url)
        }
        await inbox.processPending()

        XCTAssertEqual(joined, [second])
        XCTAssertTrue(inbox.pending.isEmpty)
        XCTAssertNil(inbox.errorMessage)
    }

    func testServerShareNotFoundCountsAsCancelled() {
        let error = CKError(.internalError, userInfo: [NSLocalizedDescriptionKey:
            "Error fetching short token metadata for https://www.icloud.com/share/abc: share not found"])
        XCTAssertTrue(SharingInvitationInbox.isNoLongerValid(error))
    }

    func testOfflineFailureStillOffersRetry() {
        XCTAssertFalse(SharingInvitationInbox.isNoLongerValid(CKError(.networkUnavailable)))
        XCTAssertFalse(SharingInvitationInbox.isNoLongerValid(Failure.offline))
    }

    func testNonHTTPSInvitationDoesNotEnterTheQueue() {
        let inbox = SharingInvitationInbox(root: root())
        inbox.append(url: URL(string: "file:///tmp/invitation")!)
        XCTAssertTrue(inbox.pending.isEmpty)
        XCTAssertNotNil(inbox.errorMessage)
    }

    func testDamagedEntryDoesNotHideValidDurableInvitations() throws {
        let directory = root()
        let original = Data("""
        [{"id":"first","url":"\(first.absoluteString)"},
         {"id":"damaged","url":null,"metadata":null},
         {"id":"unsafe","url":"file:///tmp/invitation"},
         {"id":"second","url":"\(second.absoluteString)"}]
        """.utf8)
        try SharedFiles.write(original, to: directory.appendingPathComponent("pending.json"))

        let reopened = SharingInvitationInbox(root: directory)

        XCTAssertEqual(reopened.pending.compactMap(\.url), [first, second])
        XCTAssertNotNil(reopened.errorMessage)
        XCTAssertNotNil(reopened.recoveryWarning)
        XCTAssertFalse(reopened.canDismissFailedInvitation)
        XCTAssertEqual(SharingInvitationInbox(root: directory).pending.compactMap(\.url), [first, second])
        let quarantine = try FileManager.default.contentsOfDirectory(
            at: directory.appendingPathComponent("Quarantine"), includingPropertiesForKeys: nil)
        XCTAssertEqual(quarantine.count, 1)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(quarantine.first)), original)
    }

    func testUnreadableQueueIsPreservedBeforeSavingANewInvitation() throws {
        let directory = root(), file = directory.appendingPathComponent("pending.json")
        let original = Data("{broken invitation JSON".utf8)
        try SharedFiles.write(original, to: file)
        let reopened = SharingInvitationInbox(root: directory)
        XCTAssertEqual(try Data(contentsOf: file), original)
        XCTAssertNotNil(reopened.errorMessage)

        reopened.append(url: first)

        XCTAssertEqual(reopened.pending.first?.url, first)
        XCTAssertNotNil(reopened.recoveryWarning)
        XCTAssertFalse(reopened.canDismissFailedInvitation)
        let quarantine = try FileManager.default.contentsOfDirectory(
            at: directory.appendingPathComponent("Quarantine"), includingPropertiesForKeys: nil)
        XCTAssertEqual(quarantine.count, 1)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(quarantine.first)), original)
        XCTAssertEqual(SharingInvitationInbox(root: directory).pending.first?.url, first)
    }

    func testUnreadableQueueIsNotOverwrittenIfQuarantineCannotBeSaved() throws {
        let directory = root(), file = directory.appendingPathComponent("pending.json")
        let original = Data("{broken invitation JSON".utf8)
        try SharedFiles.write(original, to: file)
        try Data("not a directory".utf8).write(to: directory.appendingPathComponent("Quarantine"))
        let inbox = SharingInvitationInbox(root: directory)

        inbox.append(url: first)

        XCTAssertTrue(inbox.pending.isEmpty)
        XCTAssertNotNil(inbox.errorMessage)
        XCTAssertEqual(try Data(contentsOf: file), original)
    }

    func testEraseRejectsAnInvitationBeforeCloudAcceptanceStarts() async throws {
        let deps = AppDependencies(inMemory: true), inbox = SharingInvitationInbox(root: root())
        let personal = try await deps.bootstrap()
        let cloud = InvitationCloud()
        let service = WorkspaceSharingService(personal: personal, router: WorkspaceStoreRouter(personal: personal),
                                             root: root(), cloudClient: cloud)
        deps.connectSharing(service: service, inbox: inbox)
        XCTAssertTrue(deps.beginQuickImport())
        let erase = Task { try await deps.eraseAllData() }
        for _ in 0..<100 where !deps.isErasing { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(deps.isErasing)

        inbox.append(url: first)
        await inbox.processPending()

        XCTAssertEqual(cloud.invitationCalls, 0)
        XCTAssertTrue(inbox.pending.isEmpty)
        XCTAssertNotNil(inbox.errorMessage)
        XCTAssertFalse(inbox.canDismissFailedInvitation)
        deps.endQuickImport()
        try await erase.value
    }

    func testSuccessfulEraseClearsPendingAndDamagedInvitationsWithoutLaterAcceptance() async throws {
        let deps = AppDependencies(inMemory: true), directory = root()
        try SharedFiles.write(Data("broken JSON".utf8), to: directory.appendingPathComponent("pending.json"))
        let inbox = SharingInvitationInbox(root: directory)
        inbox.append(url: first)
        let personal = try await deps.bootstrap(), cloud = InvitationCloud()
        let service = WorkspaceSharingService(personal: personal, router: WorkspaceStoreRouter(personal: personal),
                                             root: root(), cloudClient: cloud)
        deps.connectSharing(service: service, inbox: inbox)
        await inbox.processPending()
        XCTAssertEqual(inbox.pending.first?.url, first)
        XCTAssertEqual(cloud.invitationCalls, 1)
        XCTAssertTrue(deps.beginQuickImport())
        let erase = Task { try await deps.eraseAllData() }
        for _ in 0..<100 where !deps.isErasing { try await Task.sleep(for: .milliseconds(10)) }

        inbox.append(url: second)
        deps.endQuickImport()
        try await erase.value
        inbox.retry()
        await inbox.processPending()

        XCTAssertTrue(inbox.pending.isEmpty)
        XCTAssertTrue(SharingInvitationInbox(root: directory).pending.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("Quarantine").path))
        XCTAssertNil(inbox.recoveryWarning)
        XCTAssertEqual(cloud.invitationCalls, 1)
    }

    func testEraseWaitsForAcceptanceAndRechecksSharedAccessBeforeDeletingPersonalData() async throws {
        let deps = AppDependencies(inMemory: true), inbox = SharingInvitationInbox(root: root())
        let personal = try await deps.bootstrap()
        let before: [Account] = try await personal.all(workspaceId: nil)
        let id = UUID()
        let zone = CKRecordZone(zoneID: .init(zoneName: "RolynShared-\(id)", ownerName: "fixture-owner"))
        let schema = Schema(RolynSchema.models + [SharedSyncRecord.self])
        let shared = RolynStore(modelContainer: try ModelContainer(for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)]))
        await shared.configureSharing(.init(id: id, zoneName: zone.zoneID.zoneName, ownerName: "fixture-owner",
            isOwner: false, timeZone: "UTC", accountName: "fixture-account", ready: true),
            deviceID: "fixture-device", didCommit: {})
        try await shared.save(Workspace(id: id, name: "Shared household"))
        let cloud = InvitationCloud()
        cloud.zone = zone
        let started = expectation(description: "Cloud acceptance started")
        let finished = expectation(description: "Invitation handler finished")
        cloud.acceptanceStarted = { started.fulfill() }
        let service = WorkspaceSharingService(personal: personal, router: WorkspaceStoreRouter(personal: personal),
                                             root: root(), cloudClient: cloud, storeFactory: { _ in shared })
        deps.connectSharing(service: service, inbox: inbox)
        let receiver = try XCTUnwrap(inbox.receive)
        inbox.receive = { invitation in
            defer { finished.fulfill() }
            try await receiver(invitation)
        }
        inbox.append(url: first)
        await fulfillment(of: [started], timeout: 3)
        let erase = Task { try await deps.eraseAllData() }
        for _ in 0..<100 where !deps.isErasing { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(deps.isErasing)
        XCTAssertTrue(service.descriptors.isEmpty)
        cloud.resumeAcceptance()
        await fulfillment(of: [finished], timeout: 3)

        do {
            try await erase.value
            XCTFail("An accepted shared workspace must prevent personal deletion")
        } catch WorkspaceSharingError.sharedSpacesExist {}
        let after: [Account] = try await personal.all(workspaceId: nil)
        XCTAssertEqual(Set(after.map(\.id)), Set(before.map(\.id)))
        XCTAssertEqual(service.descriptors.first?.id, id)
        XCTAssertFalse(service.descriptors.first?.revoked ?? true)
    }

    private final class InvitationCloud: WorkspaceSharingCloudClient {
        var zone: CKRecordZone?
        var invitationCalls = 0
        var accepted = false
        var acceptanceStarted: (() -> Void)?
        private var acceptance: CheckedContinuation<Void, Never>?
        func resumeAcceptance() { acceptance?.resume(); acceptance = nil }
        func accountName() async throws -> String { "fixture-account" }
        func zones(isOwner: Bool) async throws -> [CKRecordZone] {
            !isOwner && accepted ? zone.map { [$0] } ?? [] : []
        }
        func fetchShare(zoneID: CKRecordZone.ID, isOwner: Bool) async throws -> WorkspaceCloudShare {
            let share = CKShare(recordZoneID: zoneID)
            return .init(share: share, collaboration: .init(acceptedMembers: 1, pendingMembers: 0,
                                                          workspaceName: "Shared household", isOwner: false))
        }
        func saveShare(_ share: CKShare, isOwner: Bool) async throws -> WorkspaceCloudShare {
            throw WorkspaceSharingError.unavailable
        }
        func addInviteLink(to share: CKShare) async throws -> (WorkspaceCloudShare, URL) { throw WorkspaceSharingError.unavailable }
        func invitation(for url: URL) async throws -> WorkspaceShareInvitation {
            invitationCalls += 1
            guard let zone else { throw WorkspaceSharingError.invalidData }
            return .init(containerIdentifier: DataStack.cloudKitContainerIdentifier,
                         zoneID: zone.zoneID, isAlreadyAccepted: accepted)
        }
        func accept(_ invitation: WorkspaceShareInvitation) async throws {
            await withCheckedContinuation { continuation in
                acceptance = continuation
                acceptanceStarted?()
            }
            accepted = true
        }
        func startSync(_ sync: WorkspaceSyncService, account: String) throws {}
        func synchronize(_ sync: WorkspaceSyncService) async throws {}
    }
}

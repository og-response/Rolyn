import XCTest
import CloudKit
import SwiftData
@testable import Rolyn

@MainActor
final class WorkspaceSharingTests: XCTestCase {
    private func descriptor() -> SharedWorkspaceDescriptor {
        let id = UUID()
        return SharedWorkspaceDescriptor(id: id, zoneName: "RolynShared-\(id)", ownerName: "owner",
                                         isOwner: true, timeZone: "Europe/Warsaw", accountName: "owner", ready: true)
    }
    private func shared(_ descriptor: SharedWorkspaceDescriptor, device: String = "A", url: URL? = nil) async throws -> RolynStore {
        let schema = Schema(RolynSchema.models + [SharedSyncRecord.self])
        let config: ModelConfiguration
        if let url { config = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none) }
        else { config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none) }
        let store = RolynStore(modelContainer: try ModelContainer(for: schema, configurations: [config]))
        await store.configureSharing(descriptor, deviceID: device, didCommit: {})
        return store
    }
    private func personal() throws -> RolynStore { RolynStore(modelContainer: try DataStack.makeContainer(inMemory: true)) }
    private func baseline(_ descriptor: SharedWorkspaceDescriptor) async throws -> [SharedEntity] {
        let source = try personal()
        try await source.seedIfNeeded()
        let entities = try await source.sharingSnapshot(workspaceID: Workspace.defaultId)
        return try WorkspaceSharingService.remap(entities, sourceID: Workspace.defaultId, descriptor: descriptor)
    }
    private func tx(_ account: UUID, id: UUID = UUID(), amount: Int = 1200) -> Transaction {
        Transaction(id: id, money: Money(amountMinor: amount, currency: .pln), kind: .expense,
                    date: Date(timeIntervalSince1970: 1_800_000_000), accountId: account, categoryId: nil,
                    comment: "", needsReview: false, recurringRuleId: nil)
    }
    private func accounts(_ store: RolynStore) async throws -> [Account] { try await store.all(workspaceId: nil) }
    private func sync(_ from: RolynStore, to: RolynStore) async throws {
        let pending = try await from.pendingSharedEnvelopes()
        try await to.receiveShared(pending.map { ($0, Data()) })
        for envelope in pending { try await from.acknowledgeShared(envelope, systemFields: Data()) }
    }

    func testRestoringADeletedOperationReachesEveryoneUnderANewIdentity() async throws {
        let desc = descriptor(), a = try await shared(desc), b = try await shared(desc, device: "B")
        try await a.installSharedSnapshot(baseline(desc))
        let accountId = try await accounts(a)[0].id
        let original = tx(accountId)
        try await a.save([original])
        try await sync(a, to: b)
        try await a.replace(deleting: [original.id], saving: [])
        try await sync(a, to: b)

        let renewed = try await a.replace(deleting: [], saving: [original])
        try await sync(a, to: b)

        let newID = try XCTUnwrap(renewed[original.id])
        for store in [a, b] {
            let found = try await store.transactions(ids: [original.id, newID])
            XCTAssertEqual(found.map(\.id), [newID])
            XCTAssertEqual(found.first?.money, original.money)
        }
        let kept = try await a.replace(deleting: [], saving: [tx(accountId, id: newID, amount: 5)])
        XCTAssertTrue(kept.isEmpty)
    }

    func testSubscriptionsAndImagesSyncAndDeleteInBothDirections() async throws {
        let desc = descriptor(), a = try await shared(desc), b = try await shared(desc, device: "B")
        try await a.installSharedSnapshot(baseline(desc))
        let subscription = Subscription(name: "Family plan", amount: Money(amountMinor: 2499, currency: .pln),
            cadence: .monthly, nextChargeDate: Date(timeIntervalSince1970: 1_800_000_000),
            colorHex: 0x123456, logoData: Data([0, 1, 2, 255]))
        try await a.saveSubscription(subscription, workspaceId: desc.id)
        try await sync(a, to: b)
        let received = try await b.subscriptionItems(workspaceId: desc.id)
        XCTAssertEqual(received, [subscription])
        try await b.deleteSubscription(id: subscription.id)
        try await sync(b, to: a)
        let remaining = try await a.subscriptionItems(workspaceId: desc.id)
        XCTAssertTrue(remaining.isEmpty)
    }

    func testBalanceAdjustmentSyncsWithItsSign() async throws {
        let desc = descriptor(), a = try await shared(desc), b = try await shared(desc, device: "B")
        try await a.installSharedSnapshot(baseline(desc))
        try await sync(a, to: b)
        let account = try await accounts(a)[0]
        let entry = BalanceAdjustment.entry(
            account: account, differenceMinor: -4_200, date: Date(timeIntervalSince1970: 1_800_000_000), note: "Cash count"
        )
        try await a.save(entry)
        try await sync(a, to: b)
        let received = try await b.recent(limit: 5).first { $0.id == entry.id }
        XCTAssertEqual(received?.kind, .adjustment)
        XCTAssertEqual(received?.money.amountMinor, -4_200)
        let ours = try await a.balancesByAccount(accountIds: [account.id])
        let theirs = try await b.balancesByAccount(accountIds: [account.id])
        XCTAssertEqual(ours, theirs)
    }

    func testConcurrentBootstrapExposesFullyInitializedRouter() async throws {
        let deps = AppDependencies(inMemory: true)
        async let first = deps.bootstrap()
        async let second = deps.bootstrap()
        _ = try await (first, second)
        let accounts = try await deps.accounts.all(workspaceId: nil)
        XCTAssertFalse(accounts.isEmpty)
    }

    func testMigrationSnapshotMatchesJournalByteForByte() async throws {
        let source = try personal()
        try await source.seedIfNeeded()
        try await source.saveSubscription(Subscription(name: "Music / family", amount: Money(amountMinor: 1999, currency: .pln),
            cadence: .monthly, nextChargeDate: Date(timeIntervalSince1970: 1_800_000_000.123),
            colorHex: 0xABCDEF, logoData: Data([255, 255, 255])), workspaceId: Workspace.defaultId)
        let desc = descriptor(), target = try await shared(desc)
        let original = try await source.sharingSnapshot(workspaceID: Workspace.defaultId)
        let snapshot = try WorkspaceSharingService.remap(original,
            sourceID: Workspace.defaultId, descriptor: desc)
        try await target.installSharedSnapshot(snapshot)
        let journal = try await target.pendingSharedEnvelopes().map(\.entity)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: snapshot.map { ($0.key, $0.payload) }),
                       Dictionary(uniqueKeysWithValues: journal.map { ($0.key, $0.payload) }))
    }

    func testSharedSummariesUseWorkspaceTimeZone() async throws {
        var desc = descriptor()
        desc.timeZone = "Pacific/Honolulu"
        let store = try await shared(desc)
        try await store.installSharedSnapshot(baseline(desc))
        let account = try await accounts(store)[0]
        let transaction = tx(account.id)
        try await store.save(transaction)
        let rows = try await store.summaries(in: transaction.date.addingTimeInterval(-86400)...transaction.date.addingTimeInterval(86400), accountIds: [account.id])
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: desc.timeZone)!
        XCTAssertEqual(rows.map(\.day), [calendar.startOfDay(for: transaction.date)])
    }

    func testCloudSchemaPreparationIncludesPersonalModelsOnly() throws {
        let model = try CloudSchemaPreparation.makeModel()
        let names = Set(model.entities.compactMap(\.name))
        XCTAssertTrue(names.contains("SharedMigrationRecord"))
        XCTAssertTrue(names.contains("SubscriptionRecord"))
        XCTAssertFalse(names.contains("SharedSyncRecord"))
    }

    func testMergeIsCommutativeAssociativeAndIdempotent() throws {
        let entity = SharedEntity(kind: "Transaction", id: UUID(), payload: Data([1]))
        let a = SharedEnvelope(entity: entity, revision: .init(counter: 1, device: "A"), deleted: false)
        var b = a; b.revision.device = "B"; b.entity.payload = Data([2])
        var c = a; c.revision.counter = 2; c.deleted = true
        XCTAssertEqual(SharedEnvelope.merged(a, b), SharedEnvelope.merged(b, a))
        XCTAssertEqual(SharedEnvelope.merged(a, a), a)
        XCTAssertEqual(SharedEnvelope.merged(SharedEnvelope.merged(a, b), c), SharedEnvelope.merged(a, SharedEnvelope.merged(b, c)))
        var future = b; future.revision.counter = 1000
        XCTAssertTrue(SharedEnvelope.merged(c, future).deleted)
    }
    func testOutboxAndFinancialWriteSurviveReopen() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let desc = descriptor()
        let url = directory.appendingPathComponent("shared.store")
        var first: RolynStore? = try await shared(desc, url: url)
        try await first!.installSharedSnapshot(baseline(desc))
        let account = try await accounts(first!)[0]
        let transaction = tx(account.id)
        try await first!.save(transaction)
        first = nil
        let reopened = try await shared(desc, url: url)
        let rows = try await reopened.recent(limit: 10, accountIds: [account.id])
        let pending = try await reopened.pendingSharedEnvelopes()
        XCTAssertEqual(rows.map(\.id), [transaction.id])
        XCTAssertTrue(pending.contains { $0.entity.id == transaction.id && !$0.deleted })
    }
    func testAcknowledgingOldVersionDoesNotLoseNewEdit() async throws {
        let desc = descriptor(), store = try await shared(desc)
        try await store.installSharedSnapshot(baseline(desc))
        let account = try await accounts(store)[0]
        var transaction = tx(account.id)
        try await store.save(transaction)
        let sent = try await store.pendingSharedEnvelopes().first { $0.entity.id == transaction.id }!
        transaction.comment = "Edited while request is in flight"
        try await store.save(transaction)
        try await store.acknowledgeShared(sent, systemFields: Data())
        let pending = try await store.pendingSharedEnvelopes()
        XCTAssertTrue(pending.contains { $0.entity.id == transaction.id && $0.revision > sent.revision })
    }
    func testTwoOfflineDevicesConvergeWithoutDuplicateOperations() async throws {
        let desc = descriptor(), initial = try await baseline(desc)
        let a = try await shared(desc), b = try await shared(desc, device: "B")
        try await a.installSharedSnapshot(initial)
        try await sync(a, to: b)
        let account = try await accounts(a)[0]
        try await a.save(tx(account.id, amount: 1200))
        try await b.save(tx(account.id, amount: 800))
        try await sync(a, to: b)
        try await sync(b, to: a)
        try await sync(a, to: b)
        let aRows = try await a.recent(limit: 100, accountIds: [account.id])
        let bRows = try await b.recent(limit: 100, accountIds: [account.id])
        XCTAssertEqual(Set(aRows.map(\.id)), Set(bRows.map(\.id)))
        XCTAssertEqual(aRows.count, 2)
        let aBalances = try await a.balancesByAccount(accountIds: [account.id])
        let bBalances = try await b.balancesByAccount(accountIds: [account.id])
        XCTAssertEqual(aBalances, bBalances)
        XCTAssertEqual(aBalances[account.id], -2000)
    }
    func testConcurrentEditAndDeleteConvergeToDeleted() async throws {
        let desc = descriptor(), a = try await shared(desc), b = try await shared(desc, device: "B")
        try await a.installSharedSnapshot(baseline(desc))
        let account = try await accounts(a)[0]
        var transaction = tx(account.id)
        try await a.save(transaction)
        try await sync(a, to: b)
        try await a.delete(id: transaction.id)
        transaction.comment = "Offline edit"
        try await b.save(transaction)
        let aPending = try await a.pendingSharedEnvelopes()
        let bPending = try await b.pendingSharedEnvelopes()
        try await a.receiveShared(bPending.map { ($0, Data()) })
        try await b.receiveShared(aPending.map { ($0, Data()) })
        let aRows = try await a.recent(limit: 10, accountIds: [account.id])
        let bRows = try await b.recent(limit: 10, accountIds: [account.id])
        XCTAssertTrue(aRows.isEmpty)
        XCTAssertTrue(bRows.isEmpty)
    }
    func testRecurringGenerationHasSameIdentityOnBothDevices() async throws {
        let desc = descriptor(), a = try await shared(desc), b = try await shared(desc, device: "B")
        try await a.installSharedSnapshot(baseline(desc))
        let account = try await accounts(a)[0]
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        try await a.save(RecurringRule(id: UUID(), name: "Rent", money: Money(amountMinor: 3000, currency: .pln), kind: .expense, accountId: account.id, categoryId: nil, comment: "", schedule: .monthly(day: 15), nextFireDate: date))
        try await sync(a, to: b)
        try await a.runRecurring(asOf: date)
        try await b.runRecurring(asOf: date)
        try await sync(a, to: b)
        try await sync(b, to: a)
        let aRows = try await a.recent(limit: 10, accountIds: [account.id])
        let bRows = try await b.recent(limit: 10, accountIds: [account.id])
        XCTAssertEqual(aRows.count, 1)
        XCTAssertEqual(aRows.map(\.id), bRows.map(\.id))
    }
    func testMigrationKeepsPersonalWorkspaceOutAndRemapsReferences() async throws {
        let source = try personal()
        try await source.seedIfNeeded()
        let privateID = UUID()
        try await source.save(Workspace(id: privateID, name: "Private"))
        let desc = descriptor()
        let original = try await source.sharingSnapshot(workspaceID: Workspace.defaultId)
        let snapshot = try WorkspaceSharingService.remap(original, sourceID: Workspace.defaultId, descriptor: desc)
        try WorkspaceSharingService.validate(snapshot, workspaceID: desc.id)
        XCTAssertFalse(snapshot.contains { $0.id == privateID || $0.id == Account.defaultCashId })
        XCTAssertEqual(snapshot.filter { $0.kind == "Workspace" }.map(\.id), [desc.id])
        let retry = try WorkspaceSharingService.remap(original, sourceID: Workspace.defaultId, descriptor: desc)
        XCTAssertEqual(snapshot, retry)
    }
    func testCrossWorkspaceTransferBlocksMigration() async throws {
        let store = try personal()
        try await store.seedIfNeeded()
        let other = Workspace(id: UUID(), name: "Other")
        try await store.save(other)
        let all = try await accounts(store)
        var transaction = tx(Account.defaultCashId)
        transaction.kind = .transfer(toAccountId: all.first { $0.workspaceId == other.id }!.id)
        try await store.save(transaction)
        do {
            _ = try await store.sharingSnapshot(workspaceID: Workspace.defaultId)
            XCTFail("Cross-workspace transfers cannot be shared")
        } catch WorkspaceSharingError.crossWorkspaceTransfer {}
    }
    func testMigrationMarkerBlocksWritesButPreservesBackup() async throws {
        let store = try personal()
        try await store.seedIfNeeded()
        let desc = descriptor()
        let snapshot = try await store.beginSharedMigration(desc, sourceID: Workspace.defaultId)
        do { try await store.save(tx(Account.defaultCashId)); XCTFail("Archive must reject writes") }
        catch WorkspaceSharingError.migrationInProgress {}
        let retry = try await store.beginSharedMigration(desc, sourceID: Workspace.defaultId)
        XCTAssertEqual(snapshot, retry)
    }
    func testUnfinishedMigrationKeepsPersonalWorkspaceReadable() async throws {
        let store = try personal()
        try await store.seedIfNeeded()
        _ = try await store.beginSharedMigration(descriptor(), sourceID: Workspace.defaultId)
        let router = WorkspaceStoreRouter(personal: store)

        let workspaces: [Workspace] = try await router.all()
        let accounts: [Account] = try await router.all(workspaceId: nil)
        let categories: [Rolyn.Category] = try await router.all(workspaceId: Workspace.defaultId)

        XCTAssertEqual(workspaces.map(\.id), [Workspace.defaultId])
        XCTAssertTrue(accounts.contains { $0.id == Account.defaultCashId })
        XCTAssertFalse(categories.isEmpty)
        do { try await router.save(tx(Account.defaultCashId)); XCTFail("Archive must reject writes") }
        catch WorkspaceSharingError.migrationInProgress {}
    }

    func testCancellingUnfinishedMigrationUnlocksPersonalWrites() async throws {
        let store = try personal()
        try await store.seedIfNeeded()
        _ = try await store.beginSharedMigration(descriptor(), sourceID: Workspace.defaultId)

        try await store.cancelUnfinishedSharedMigrations()

        try await store.save(tx(Account.defaultCashId))
        let markers = try await store.sharedMigrations()
        XCTAssertTrue(markers.isEmpty)
    }

    func testCancellingUnfinishedMigrationKeepsFinishedOne() async throws {
        let store = try personal()
        try await store.seedIfNeeded()
        _ = try await store.beginSharedMigration(descriptor(), sourceID: Workspace.defaultId)
        try await store.finishSharedMigration(sourceID: Workspace.defaultId)

        try await store.cancelUnfinishedSharedMigrations()

        let markers = try await store.sharedMigrations()
        XCTAssertEqual(markers.map(\.sourceID), [Workspace.defaultId])
    }

    func testRouterListsDuplicatedWorkspaceRecordOnce() async throws {
        let container = try DataStack.makeContainer(inMemory: true)
        let store = RolynStore(modelContainer: container)
        try await store.seedIfNeeded()
        let context = ModelContext(container)
        context.insert(WorkspaceRecord(
            id: Workspace.defaultId, name: Workspace.defaultName, icon: "person.fill", colorHex: 0x2FA84C, sortOrder: 0
        ))
        try context.save()
        let router = WorkspaceStoreRouter(personal: store)

        let workspaces: [Workspace] = try await router.all()

        XCTAssertEqual(workspaces.map(\.id), [Workspace.defaultId])
    }

    func testFinishedMigrationHidesPersonalSourceBehindSharedCopy() async throws {
        let store = try personal()
        try await store.seedIfNeeded()
        let desc = descriptor()
        _ = try await store.beginSharedMigration(desc, sourceID: Workspace.defaultId)
        let router = WorkspaceStoreRouter(personal: store)
        let copy = try await shared(desc)
        try await copy.installSharedSnapshot(try await baseline(desc))
        await router.register(id: desc.id, store: copy)

        let workspaces: [Workspace] = try await router.all()

        XCTAssertEqual(workspaces.map(\.id), [desc.id])
    }

    func testInvalidMigrationGraphDoesNotArchiveOrLockPersonalWorkspace() async throws {
        let store = try personal()
        try await store.seedIfNeeded()
        let category = Category(id: UUID(), workspaceId: Workspace.defaultId,
                                name: "Old bill", icon: "receipt", colorHex: 0x123456)
        try await store.save(category)
        let rule = RecurringRule(id: UUID(), name: "Old bill",
            money: Money(amountMinor: 3000, currency: .pln), kind: .expense,
            accountId: Account.defaultCashId, categoryId: category.id, comment: "",
            schedule: .monthly(day: 15), nextFireDate: Date(timeIntervalSince1970: 1_800_000_000))
        try await store.save(rule)
        try await store.deleteCategory(id: category.id)
        let original = try await store.sharingSnapshot(workspaceID: Workspace.defaultId)

        do {
            _ = try await store.beginSharedMigration(descriptor(), sourceID: Workspace.defaultId)
            XCTFail("Invalid references must be checked before archiving the source")
        } catch WorkspaceSharingError.invalidData {}

        let archived = try await store.archivedWorkspaceIDs()
        let migrations = try await store.sharedMigrations()
        let after = try await store.sharingSnapshot(workspaceID: Workspace.defaultId)
        XCTAssertTrue(archived.isEmpty)
        XCTAssertTrue(migrations.isEmpty)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: original.map { ($0.key, $0.payload) }),
                       Dictionary(uniqueKeysWithValues: after.map { ($0.key, $0.payload) }))
        let preservedRules: [RecurringRule] = try await store.all()
        XCTAssertEqual(preservedRules.first { $0.id == rule.id }?.categoryId, category.id)
        let transaction = tx(Account.defaultCashId)
        try await store.save(transaction)
        let isSaved = try await store.hasTransaction(id: transaction.id)
        XCTAssertTrue(isSaved)
    }
    func testRevokedStoreRejectsWritesAndClearsVisibleProjection() async throws {
        let desc = descriptor(), store = try await shared(desc)
        try await store.installSharedSnapshot(baseline(desc))
        let account = try await accounts(store)[0]
        await store.lockSharedWrites(true)
        do { try await store.save(tx(account.id)); XCTFail("Revoked store must reject writes") }
        catch WorkspaceSharingError.unavailable {}
        try await store.clearSharedProjection()
        let rows = try await accounts(store)
        XCTAssertTrue(rows.isEmpty)
    }
    func testPartialDeliveryWaitsForAccountsWithoutCreatingTombstones() async throws {
        let desc = descriptor(), a = try await shared(desc), b = try await shared(desc, device: "B")
        try await a.installSharedSnapshot(baseline(desc))
        let initial = try await a.pendingSharedEnvelopes()
        for envelope in initial { try await a.acknowledgeShared(envelope, systemFields: Data()) }
        let account = try await accounts(a)[0]
        let transaction = tx(account.id)
        try await a.save(transaction)
        let changes = try await a.pendingSharedEnvelopes()
        try await b.receiveShared(changes.map { ($0, Data()) })
        let partial = try await b.recent(limit: 10, accountIds: nil)
        XCTAssertTrue(partial.isEmpty)
        try await b.receiveShared(initial.map { ($0, Data()) })
        let complete = try await b.recent(limit: 10, accountIds: nil)
        let outbox = try await b.pendingSharedEnvelopes()
        XCTAssertEqual(complete.map(\.id), [transaction.id])
        XCTAssertFalse(outbox.contains { $0.deleted })
    }

    func testReadingPartiallyDeliveredCategoryDoesNotOverwriteItsMissingParent() async throws {
        let desc = descriptor(), sender = try await shared(desc), receiver = try await shared(desc, device: "B")
        try await sender.installSharedSnapshot(baseline(desc))
        let baseline = try await sender.pendingSharedEnvelopes()
        let child = try XCTUnwrap(baseline.first {
            $0.entity.kind == "Category"
                && (try? JSONDecoder().decode(SharedCategoryValue.self, from: $0.entity.payload).parentId) != nil
        })
        let parentId = try XCTUnwrap(JSONDecoder().decode(SharedCategoryValue.self, from: child.entity.payload).parentId)

        try await receiver.receiveShared([(child, Data())])
        let partial: [Rolyn.Category] = try await receiver.all(workspaceId: desc.id)
        XCTAssertEqual(partial.first { $0.id == child.entity.id }?.parentId, parentId)
        let partialOutbox = try await receiver.pendingSharedEnvelopes()
        XCTAssertTrue(partialOutbox.isEmpty,
                      "Reading a partial projection must not create a newer local category revision")

        try await receiver.receiveShared(baseline.map { ($0, Data()) })
        let complete: [Rolyn.Category] = try await receiver.all(workspaceId: desc.id)
        XCTAssertNotNil(complete.first { $0.id == parentId })
        XCTAssertEqual(complete.first { $0.id == child.entity.id }?.parentId, parentId)
        let stored = try await receiver.sharedRecordData(key: child.entity.key)
        XCTAssertEqual(stored?.0, child)
        let completeOutbox = try await receiver.pendingSharedEnvelopes()
        XCTAssertTrue(completeOutbox.isEmpty)
    }

    func testReadingAccountBeforeMainAccountDoesNotRewriteSyncedMainFlags() async throws {
        let desc = descriptor(), sender = try await shared(desc), receiver = try await shared(desc, device: "B")
        try await sender.installSharedSnapshot(baseline(desc))
        let secondary = Account(id: UUID(), workspaceId: desc.id, name: "Secondary", iconAsset: "creditcard",
                                currency: .pln, initialBalance: .zero(.pln), sortOrder: 1, isMain: false)
        try await sender.save(secondary)
        let baseline = try await sender.pendingSharedEnvelopes()
        let envelope = try XCTUnwrap(baseline.first { $0.entity.kind == "Account" && $0.entity.id == secondary.id })
        try await receiver.receiveShared([(envelope, Data())])
        let partial = try await accounts(receiver)
        XCTAssertEqual(partial.first { $0.id == secondary.id }?.isMain, false)
        let partialOutbox = try await receiver.pendingSharedEnvelopes()
        XCTAssertTrue(partialOutbox.isEmpty, "A missing main account is incomplete delivery, not a local edit")

        try await receiver.receiveShared(baseline.map { ($0, Data()) })
        let complete = try await accounts(receiver)
        XCTAssertEqual(complete.first { $0.id == secondary.id }?.isMain, false)
        XCTAssertEqual(complete.filter(\.isMain).count, 1)
        let stored = try await receiver.sharedRecordData(key: envelope.entity.key)
        XCTAssertEqual(stored?.0, envelope)
        let completeOutbox = try await receiver.pendingSharedEnvelopes()
        XCTAssertTrue(completeOutbox.isEmpty)
    }

    func testInvalidScopedWriteRollsBackModelsAndOutbox() async throws {
        let desc = descriptor(), store = try await shared(desc)
        try await store.installSharedSnapshot(baseline(desc))
        let before = try await store.pendingSharedEnvelopes()
        var account = try await accounts(store)[0]
        account.workspaceId = UUID()
        do { try await store.save(account); XCTFail("Must reject another workspace") }
        catch WorkspaceSharingError.invalidData {}
        let after = try await store.pendingSharedEnvelopes()
        let restored = try await accounts(store)
        XCTAssertEqual(Set(before.map(\.entity.key)), Set(after.map(\.entity.key)))
        XCTAssertEqual(restored[0].workspaceId, desc.id)
    }

    func testSameImportOnTwoDevicesProducesOneOperation() async throws {
        let desc = descriptor(), a = try await shared(desc), b = try await shared(desc, device: "B")
        try await a.installSharedSnapshot(baseline(desc))
        try await sync(a, to: b)
        let row = ImportedRow(date: Date(timeIntervalSince1970: 1_800_000_000), kind: .expense,
                              money: Money(amountMinor: 200, currency: .pln), walletName: "Cash",
                              destinationWalletName: nil, categoryName: nil, comment: "Coffee", importKey: "bank:unique:1")
        let plan = ImportPlan(rows: [row], newWallets: [], newCategories: [], duplicateCount: 0, problems: [])
        _ = try await a.apply(plan: plan, workspaceId: desc.id)
        _ = try await b.apply(plan: plan, workspaceId: desc.id)
        try await sync(a, to: b)
        try await sync(b, to: a)
        let first = try await a.recent(limit: 20, accountIds: nil)
        let second = try await b.recent(limit: 20, accountIds: nil)
        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(first.map(\.id), second.map(\.id))
        let repeated = try await a.apply(plan: plan, workspaceId: desc.id)
        XCTAssertEqual(repeated.imported, 0)
    }

    func testReimportAfterDeletingImportedAccountAndCategoryConvergesOnBothDevices() async throws {
        let desc = descriptor(), a = try await shared(desc), b = try await shared(desc, device: "B")
        try await a.installSharedSnapshot(baseline(desc))
        try await sync(a, to: b)
        let row = ImportedRow(date: Date(timeIntervalSince1970: 1_800_000_000), kind: .expense,
                              money: Money(amountMinor: 200, currency: .pln), walletName: "Imported Card",
                              destinationWalletName: nil, categoryName: "Hobby Stuff", comment: "Paint", importKey: "bank:reimport:1")
        let plan = ImportPlan(rows: [row], newWallets: [], newCategories: [], duplicateCount: 0, problems: [])
        _ = try await a.apply(plan: plan, workspaceId: desc.id)
        let firstAccounts = try await accounts(a)
        let firstAccount = try XCTUnwrap(firstAccounts.first { $0.name == "Imported Card" })
        let firstCategories: [Rolyn.Category] = try await a.all(workspaceId: desc.id)
        let firstCategory = try XCTUnwrap(firstCategories.first { $0.name == "Hobby Stuff" })
        try await a.deleteAccount(id: firstAccount.id)
        try await a.deleteCategory(id: firstCategory.id)
        try await sync(a, to: b)

        let again = try await a.apply(plan: plan, workspaceId: desc.id)
        XCTAssertEqual(again.imported, 1)
        _ = try await b.apply(plan: plan, workspaceId: desc.id)
        try await sync(a, to: b)
        try await sync(b, to: a)

        for store in [a, b] {
            let matching = try await accounts(store).filter { $0.name == "Imported Card" }
            XCTAssertEqual(matching.count, 1)
            let account = try XCTUnwrap(matching.first)
            XCTAssertNotEqual(account.id, firstAccount.id)
            let categories: [Rolyn.Category] = try await store.all(workspaceId: desc.id)
            let named = categories.filter { $0.name == "Hobby Stuff" }
            XCTAssertEqual(named.count, 1)
            let category = try XCTUnwrap(named.first)
            XCTAssertNotEqual(category.id, firstCategory.id)
            let transactions = try await store.recent(limit: 20, accountIds: [account.id])
            XCTAssertEqual(transactions.map(\.categoryId), [category.id])
        }
        let idsA = try await accounts(a).map(\.id).sorted { $0.uuidString < $1.uuidString }
        let idsB = try await accounts(b).map(\.id).sorted { $0.uuidString < $1.uuidString }
        XCTAssertEqual(idsA, idsB)
    }

    func testImportingAgainAfterARecreationAddsNothingOnEitherDevice() async throws {
        let desc = descriptor(), a = try await shared(desc), b = try await shared(desc, device: "B")
        try await a.installSharedSnapshot(baseline(desc))
        try await sync(a, to: b)
        let row = ImportedRow(date: Date(timeIntervalSince1970: 1_800_000_000), kind: .expense,
                              money: Money(amountMinor: 200, currency: .pln), walletName: "Imported Card",
                              destinationWalletName: nil, categoryName: nil, comment: "Paint", importKey: "bank:recreated:1")
        let plan = ImportPlan(rows: [row], newWallets: [], newCategories: [], duplicateCount: 0, problems: [])
        _ = try await a.apply(plan: plan, workspaceId: desc.id)
        let imported = try await accounts(a)
        try await a.deleteAccount(id: XCTUnwrap(imported.first { $0.name == "Imported Card" }).id)
        let recreated = try await a.apply(plan: plan, workspaceId: desc.id)
        XCTAssertEqual(recreated.imported, 1)
        try await sync(a, to: b)

        for store in [a, b] {
            let preview = try await store.resolve(plan: plan, workspaceId: desc.id)
            XCTAssertEqual(preview.duplicateCount, 1)
            let repeated = try await store.apply(plan: preview, workspaceId: desc.id)
            XCTAssertEqual(repeated.imported, 0)
            let matching = try await accounts(store).filter { $0.name == "Imported Card" }
            XCTAssertEqual(matching.count, 1)
            let operations = try await store.recent(limit: 20, accountIds: matching.map(\.id))
            XCTAssertEqual(operations.count, 1)
        }
    }

    func testImportingAgainAfterUndoingADeletionAddsNothing() async throws {
        let desc = descriptor(), store = try await shared(desc)
        try await store.installSharedSnapshot(baseline(desc))
        let row = ImportedRow(date: Date(timeIntervalSince1970: 1_800_000_000), kind: .expense,
                              money: Money(amountMinor: 200, currency: .pln), walletName: "Imported Card",
                              destinationWalletName: nil, categoryName: nil, comment: "Paint", importKey: "bank:undone:1")
        let plan = ImportPlan(rows: [row], newWallets: [], newCategories: [], duplicateCount: 0, problems: [])
        _ = try await store.apply(plan: plan, workspaceId: desc.id)
        let imported = try await store.recent(limit: 20, accountIds: nil)
        try await store.replace(deleting: Set(imported.map(\.id)), saving: [])
        try await store.replace(deleting: [], saving: imported)

        let repeated = try await store.apply(plan: plan, workspaceId: desc.id)
        XCTAssertEqual(repeated.imported, 0)
        let operations = try await store.recent(limit: 20, accountIds: nil)
        XCTAssertEqual(operations.count, 1)
    }

    func testRemappedTaxonomyAndRulesStayInSharedWorkspace() async throws {
        let desc = descriptor(), store = try await shared(desc)
        try await store.installSharedSnapshot(baseline(desc))
        let categories: [Rolyn.Category] = try await store.all(workspaceId: desc.id)
        let result = TransactionCategorizer.Rolyn(categories: categories).categorize(transaction: TransactionCategorizationInput(rawMerchantDescription: "Lidl", kind: .expense))
        let expected = categories.first { $0.key == "subcategory.food.groceries" }
        XCTAssertEqual(result.subcategoryId, expected?.id)
        XCTAssertNotEqual(result.subcategoryId, CategorySeed.ID.groceries)
    }

    func testPersonalRecoveryIsASeparateCopy() async throws {
        let source = try personal()
        try await source.seedIfNeeded()
        let backup = try await source.sharingSnapshot(workspaceID: Workspace.defaultId)
        let desc = descriptor()
        let recovered = try WorkspaceSharingService.remap(backup, sourceID: Workspace.defaultId, descriptor: desc)
        try await source.restorePersonalSnapshot(recovered)
        let spaces: [Workspace] = try await source.all()
        XCTAssertEqual(Set(spaces.map(\.id)), [Workspace.defaultId, desc.id])
        let categories: [Rolyn.Category] = try await source.all(workspaceId: nil)
        XCTAssertEqual(categories.filter { $0.id == Rolyn.Category.uncategorizedId }.count, 1)
    }

    func testLatestArchivedRecoveryPreservesLateOwnerChangesWithoutTouchingSharedEdits() async throws {
        let source = try personal()
        try await source.seedIfNeeded()
        let original = tx(Account.defaultCashId)
        let removed = tx(Account.defaultCashId, amount: 300)
        try await source.save([original, removed])
        let privateWorkspace = Workspace(id: UUID(), name: "Private")
        try await source.save(privateWorkspace)
        let privateAccounts = try await accounts(source)
        let privateAccount = try XCTUnwrap(privateAccounts.first { $0.workspaceId == privateWorkspace.id })
        let privateTransaction = tx(privateAccount.id, amount: 900)
        try await source.save(privateTransaction)

        let desc = descriptor()
        let frozen = try await source.beginSharedMigration(desc, sourceID: Workspace.defaultId)
        try await source.finishSharedMigration(sourceID: Workspace.defaultId)
        let unchanged = try await source.archivedWorkspaceRecoverySummary(sourceID: Workspace.defaultId)
        XCTAssertFalse(unchanged.hasChanges)
        let sharedStore = try await shared(desc)
        try await sharedStore.installSharedSnapshot(
            WorkspaceSharingService.remap(frozen, sourceID: Workspace.defaultId, descriptor: desc)
        )
        let sharedAccounts = try await accounts(sharedStore)
        let sharedAccount = try XCTUnwrap(sharedAccounts.first)
        let sharedRows = try await sharedStore.recent(limit: 10, accountIds: [sharedAccount.id])
        var sharedEdit = try XCTUnwrap(sharedRows.first { $0.id == SharedIdentity.uuid("\(desc.id):\(original.id)") })
        sharedEdit.comment = "Shared member edit"
        try await sharedStore.save(sharedEdit)
        let sharedBefore = try await sharedStore.pendingSharedEnvelopes()

        var lateEdit = original
        lateEdit.comment = "Late owner edit"
        lateEdit.money = Money(amountMinor: 2500, currency: .pln)
        var lateAddition = tx(Account.defaultCashId, amount: 500)
        lateAddition.comment = "Late owner addition"
        // Private CloudKit imports records directly; they do not call the
        // guarded user-write API after the migration marker has arrived.
        try await source.mirrorArchivedTransactionsForTesting([lateEdit, lateAddition], workspaceID: Workspace.defaultId)
        let latest = try await source.sharingSnapshot(workspaceID: Workspace.defaultId)
        let archivedTransactions = try latest.filter { $0.kind == "Transaction" }.map {
            try JSONDecoder().decode(SharedTransactionValue.self, from: $0.payload)
        }
        XCTAssertEqual(Set(archivedTransactions.map(\.id)), [lateEdit.id, lateAddition.id])
        XCTAssertEqual(archivedTransactions.first { $0.id == lateEdit.id }?.comment, "Late owner edit")
        let originalBackup = try await source.migrationBackup(sourceID: Workspace.defaultId)
        XCTAssertEqual(originalBackup, frozen)
        let router = WorkspaceStoreRouter(personal: source)
        await router.register(id: desc.id, store: sharedStore)
        let visibleBefore = try await router.recent(limit: 50, accountIds: nil)
        XCTAssertFalse(visibleBefore.contains { $0.id == lateEdit.id || $0.id == lateAddition.id })

        let summary = try await source.archivedWorkspaceRecoverySummary(sourceID: Workspace.defaultId)
        XCTAssertEqual(summary.addedCount, 1)
        XCTAssertEqual(summary.updatedCount, 1)
        XCTAssertEqual(summary.deletedCount, 1)
        XCTAssertEqual(summary.totalChangedCount, 3)
        XCTAssertTrue(summary.hasChanges)
        let recoveredID = try await source.recoverLatestArchivedWorkspace(sourceID: Workspace.defaultId)
        let recoveredAccounts: [Account] = try await source.all(workspaceId: recoveredID)
        let recoveredAccount = try XCTUnwrap(recoveredAccounts.first)
        XCTAssertEqual(recoveredAccount.id, SharedIdentity.uuid("\(recoveredID):\(Account.defaultCashId)"))
        let recoveredRows = try await source.recent(limit: 20, accountIds: [recoveredAccount.id])
        XCTAssertEqual(Set(recoveredRows.map(\.id)), [
            SharedIdentity.uuid("\(recoveredID):\(lateEdit.id)"),
            SharedIdentity.uuid("\(recoveredID):\(lateAddition.id)")
        ])
        XCTAssertEqual(recoveredRows.first { $0.comment == "Late owner edit" }?.money.amountMinor, 2500)
        XCTAssertFalse(recoveredRows.contains { $0.id == SharedIdentity.uuid("\(recoveredID):\(removed.id)") })
        let recoveredWorkspaces: [Workspace] = try await source.all()
        XCTAssertTrue(recoveredWorkspaces.first { $0.id == recoveredID }?.name.hasSuffix("(Recovered latest)") == true)
        let archivedIDs = try await source.archivedWorkspaceIDs()
        XCTAssertEqual(archivedIDs, [Workspace.defaultId])
        let archiveAfter = try await source.sharingSnapshot(workspaceID: Workspace.defaultId)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: archiveAfter.map { ($0.key, $0.payload) }),
                       Dictionary(uniqueKeysWithValues: latest.map { ($0.key, $0.payload) }))
        let sharedAfter = try await sharedStore.pendingSharedEnvelopes()
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: sharedAfter.map { ($0.entity.key, $0) }),
                       Dictionary(uniqueKeysWithValues: sharedBefore.map { ($0.entity.key, $0) }))
        let sharedAfterRows = try await sharedStore.recent(limit: 10, accountIds: [sharedAccount.id])
        XCTAssertEqual(sharedAfterRows.first { $0.id == sharedEdit.id }?.comment, "Shared member edit")
        let privateAfter = try await source.recent(limit: 10, accountIds: [privateAccount.id])
        XCTAssertEqual(privateAfter, [privateTransaction])
    }

    func testLatestArchivedRecoveryRefusesCrossWorkspaceTransferWithoutChangingTheGraph() async throws {
        let source = try personal()
        try await source.seedIfNeeded()
        let other = Workspace(id: UUID(), name: "Private")
        try await source.save(other)
        let allAccounts = try await accounts(source)
        let otherAccount = try XCTUnwrap(allAccounts.first { $0.workspaceId == other.id })
        let frozen = try await source.beginSharedMigration(descriptor(), sourceID: Workspace.defaultId)
        var lateTransfer = tx(Account.defaultCashId)
        lateTransfer.kind = .transfer(toAccountId: otherAccount.id)
        try await source.mirrorArchivedTransactionsForTesting([lateTransfer], workspaceID: Workspace.defaultId)
        let before = try await source.makeBackupArchive(createdAt: Date(timeIntervalSince1970: 1_800_000_000))
        do {
            _ = try await source.archivedWorkspaceRecoverySummary(sourceID: Workspace.defaultId)
            XCTFail("A single-workspace recovery must not omit the other transfer account")
        } catch WorkspaceSharingError.crossWorkspaceTransfer {}
        do {
            _ = try await source.recoverLatestArchivedWorkspace(sourceID: Workspace.defaultId)
            XCTFail("The source graph must remain untouched until a complete copy is possible")
        } catch WorkspaceSharingError.crossWorkspaceTransfer {}
        let after = try await source.makeBackupArchive(createdAt: before.createdAt)
        XCTAssertEqual(try before.encoded(), try after.encoded())
        let backupAfter = try await source.migrationBackup(sourceID: Workspace.defaultId)
        XCTAssertEqual(backupAfter, frozen)
    }

    func testLateArchivedPartialGraphDoesNotBlockVisibleAccountAndCategoryReads() async throws {
        let source = try personal()
        try await source.seedIfNeeded()
        let parent = Category(id: UUID(), workspaceId: Workspace.defaultId,
                              name: "Archived parent", icon: "folder", colorHex: 0x123456)
        let child = Category(id: UUID(), workspaceId: Workspace.defaultId,
                             name: "Archived child", icon: "folder", colorHex: 0x123456, parentId: parent.id)
        try await source.save(parent)
        try await source.save(child)
        let visibleWorkspace = Workspace(id: UUID(), name: "Private")
        try await source.save(visibleWorkspace)
        let visibleCategory = Category(id: UUID(), workspaceId: visibleWorkspace.id,
                                       name: "Private category", icon: "folder", colorHex: 0x654321)
        try await source.save(visibleCategory)
        let desc = descriptor()
        let frozen = try await source.beginSharedMigration(desc, sourceID: Workspace.defaultId)
        try await source.finishSharedMigration(sourceID: Workspace.defaultId)
        let sharedStore = try await shared(desc)
        try await sharedStore.installSharedSnapshot(
            WorkspaceSharingService.remap(frozen, sourceID: Workspace.defaultId, descriptor: desc)
        )
        let outboxBefore = try await sharedStore.pendingSharedEnvelopes()
        let router = WorkspaceStoreRouter(personal: source)
        await router.register(id: desc.id, store: sharedStore)

        // Independent private CloudKit records can temporarily deliver no main
        // account and an orphaned child even after the source was archived.
        try await source.mirrorPartialArchivedGraphForTesting(workspaceID: Workspace.defaultId, removedParentID: parent.id)
        let archivedBefore = try await source.sharingSnapshot(workspaceID: Workspace.defaultId)
        let visibleAccounts: [Account] = try await router.all(workspaceId: nil)
        let visibleCategories: [Rolyn.Category] = try await router.all(workspaceId: nil)
        XCTAssertTrue(visibleAccounts.contains { $0.workspaceId == visibleWorkspace.id })
        XCTAssertTrue(visibleAccounts.contains { $0.workspaceId == desc.id })
        XCTAssertFalse(visibleAccounts.contains { $0.workspaceId == Workspace.defaultId })
        XCTAssertTrue(visibleCategories.contains { $0.id == visibleCategory.id })
        XCTAssertTrue(visibleCategories.contains { $0.id == SharedIdentity.uuid("\(desc.id):\(child.id)") })
        XCTAssertFalse(visibleCategories.contains { $0.id == child.id })

        let rawAccounts: [Account] = try await source.all(workspaceId: Workspace.defaultId)
        let rawCategories: [Rolyn.Category] = try await source.all(workspaceId: Workspace.defaultId)
        XCTAssertTrue(rawAccounts.allSatisfy { !$0.isMain })
        XCTAssertEqual(rawCategories.first { $0.id == child.id }?.parentId, parent.id)
        let archivedAfter = try await source.sharingSnapshot(workspaceID: Workspace.defaultId)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: archivedBefore.map { ($0.key, $0.payload) }),
                       Dictionary(uniqueKeysWithValues: archivedAfter.map { ($0.key, $0.payload) }))
        let backupAfter = try await source.migrationBackup(sourceID: Workspace.defaultId)
        XCTAssertEqual(backupAfter, frozen)
        let outboxAfter = try await sharedStore.pendingSharedEnvelopes()
        XCTAssertEqual(outboxAfter, outboxBefore)
    }

}

private extension RolynStore {
    func mirrorPartialArchivedGraphForTesting(workspaceID: UUID, removedParentID: UUID) throws {
        for record in try modelContext.fetch(FetchDescriptor<AccountRecord>()) where record.workspaceId == workspaceID {
            record.isMain = false
        }
        for record in try modelContext.fetch(FetchDescriptor<CategoryRecord>()) where record.id == removedParentID {
            modelContext.delete(record)
        }
        try modelContext.save()
    }

    /// Simulate the persistence layer receiving late owner-private CloudKit
    /// records. Normal save() intentionally rejects this archived workspace.
    func mirrorArchivedTransactionsForTesting(_ transactions: [Transaction], workspaceID: UUID) throws {
        let accountIDs = Set(try modelContext.fetch(FetchDescriptor<AccountRecord>())
            .filter { $0.workspaceId == workspaceID }.map(\.id))
        for record in try modelContext.fetch(FetchDescriptor<TransactionRecord>()) where accountIDs.contains(record.accountId) {
            modelContext.delete(record)
        }
        for transaction in transactions {
            let kind: Int
            let destination: UUID?
            switch transaction.kind {
            case .expense: kind = 0; destination = nil
            case .income: kind = 1; destination = nil
            case .transfer(let id): kind = 2; destination = id
            case .adjustment: kind = 2; destination = nil
            }
            modelContext.insert(TransactionRecord(
                id: transaction.id, amountMinor: transaction.money.amountMinor,
                currencyCode: transaction.money.currency.code, currencyExponent: transaction.money.currency.minorUnitExponent,
                kindRaw: kind, transferToAccountId: destination, date: transaction.date,
                accountId: transaction.accountId, categoryId: transaction.categoryId,
                subcategoryId: transaction.subcategoryId, merchantId: transaction.merchantId,
                originalMerchantName: transaction.originalMerchantName,
                categorizationSourceRaw: transaction.categorizationSource.rawValue,
                categorizationConfidenceRaw: transaction.categorizationConfidence.rawValue,
                comment: transaction.comment, needsReview: transaction.needsReview,
                recurringRuleId: transaction.recurringRuleId, importKey: transaction.importKey
            ))
        }
        try modelContext.save()
    }
}

final class SyncErrorDescriptionTests: XCTestCase {
    func testConflictCopyWithoutDownloadedEnvelopeIsFetchedInFull() throws {
        let id = CKRecord.ID(recordName: "Transaction:1", zoneID: CKRecordZone.ID(zoneName: "RolynShared-x", ownerName: "owner"))
        let bare = CKRecord(recordType: "RolynSharedEntityV1", recordID: id)
        XCTAssertFalse(WorkspaceSyncService.carriesEnvelope(bare))

        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("{}".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let downloaded = CKRecord(recordType: "RolynSharedEntityV1", recordID: id)
        downloaded["envelope"] = CKAsset(fileURL: file)
        XCTAssertTrue(WorkspaceSyncService.carriesEnvelope(downloaded))

        try FileManager.default.removeItem(at: file)
        XCTAssertFalse(WorkspaceSyncService.carriesEnvelope(downloaded))
    }

    func testPartialFailureNamesEachDistinctICloudCode() {
        let zone = CKRecordZone.ID(zoneName: "RolynShared-x", ownerName: CKCurrentUserDefaultName)
        let error = CKError(.partialFailure, userInfo: [CKPartialErrorsByItemIDKey: [
            CKRecord.ID(recordName: "a", zoneID: zone): CKError(.zoneNotFound),
            CKRecord.ID(recordName: "b", zoneID: zone): CKError(.zoneNotFound),
            CKRecord.ID(recordName: "c", zoneID: zone): CKError(.serverRecordChanged),
        ]])
        let text = WorkspaceSyncService.describe(error)
        XCTAssertTrue(text.hasSuffix("(iCloud code 2, 14, 26)"), text)
    }

    func testNonCloudErrorsKeepTheirOwnText() {
        XCTAssertEqual(WorkspaceSyncService.describe(WorkspaceSharingError.pendingChanges),
                       WorkspaceSharingError.pendingChanges.localizedDescription)
    }
}

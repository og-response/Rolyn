#if DEBUG
import CloudKit
import CoreData
import SwiftData
import SwiftUI

@MainActor
enum CloudSchemaPreparation {
    static var requested: Bool { ProcessInfo.processInfo.arguments.contains("--prepare-cloudkit-schema") }

    static func makeModel() throws -> NSManagedObjectModel {
        guard let model = NSManagedObjectModel.makeManagedObjectModel(for: RolynSchema.models) else {
            throw WorkspaceSharingError.invalidData
        }
        return model
    }

    static func run() async throws {
        guard DataStack.cloudServicesEnabled else { throw WorkspaceSharingError.unavailable }
        let cloud = CKContainer(identifier: DataStack.cloudKitContainerIdentifier)
        guard try await cloud.accountStatus() == .available else { throw WorkspaceSharingError.accountChanged }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("RolynSchema-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let container = NSPersistentCloudKitContainer(name: "RolynSchemaPreparation", managedObjectModel: try makeModel())
        let description = NSPersistentStoreDescription(url: directory.appendingPathComponent("schema.sqlite"))
        description.cloudKitContainerOptions = NSPersistentCloudKitContainerOptions(containerIdentifier: DataStack.cloudKitContainerIdentifier)
        description.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
        container.persistentStoreDescriptions = [description]
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            container.loadPersistentStores { _, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            }
        }
        defer {
            for store in container.persistentStoreCoordinator.persistentStores {
                try? container.persistentStoreCoordinator.remove(store)
            }
            try? FileManager.default.removeItem(at: directory)
        }
        // Apple's initializer creates and removes representative records, never
        // opening or migrating the application's real local store.
        try container.initializeCloudKitSchema()

        let database = cloud.privateCloudDatabase
        let zoneID = CKRecordZone.ID(zoneName: "RolynSchemaPreparation-" + UUID().uuidString)
        _ = try await database.save(CKRecordZone(zoneID: zoneID))
        do {
            let asset = directory.appendingPathComponent("schema.json")
            try Data("{}".utf8).write(to: asset)
            let record = CKRecord(recordType: "RolynSharedEntityV1", recordID: .init(recordName: "schema-probe", zoneID: zoneID))
            record["schemaVersion"] = 1 as CKRecordValue
            record["envelope"] = CKAsset(fileURL: asset)
            _ = try await database.save(record)
            let share = CKShare(recordZoneID: zoneID)
            share.publicPermission = .none
            share["timeZone"] = "UTC" as CKRecordValue
            share[CKShare.SystemFieldKey.title] = "Schema preparation" as CKRecordValue
            _ = try await database.save(share)
            _ = try await database.deleteRecordZone(withID: zoneID)
        } catch {
            _ = try? await database.deleteRecordZone(withID: zoneID)
            throw error
        }
    }
}

struct CloudSchemaPreparationView: View {
    @State private var message = "Preparing development CloudKit schema…"
    @State private var running = true

    var body: some View {
        VStack(spacing: 16) {
            if running { ProgressView() }
            Text(message).multilineTextAlignment(.center).textSelection(.enabled)
        }
        .padding()
        .task {
            do {
                try await CloudSchemaPreparation.run()
                message = "Development schema prepared. Review and deploy it in CloudKit Console before TestFlight."
            } catch { message = "Schema preparation failed: " + error.localizedDescription }
            running = false
            print(message)
        }
    }
}
#endif

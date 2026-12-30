import XCTest
@testable import Rolyn

final class BackupTests: XCTestCase {

    @MainActor
    func testImportScreenAcceptsTheAppsOwnBackup() async throws {
        let deps = AppDependencies(inMemory: true)
        _ = try await deps.bootstrap()
        let archive = try await deps.makeBackupArchive()
        let url = try temporaryDirectory().appendingPathComponent("Rolyn.rolynbackup")
        try archive.encoded().write(to: url)

        let model = ImportViewModel(deps: deps)
        await model.load(url: url)

        guard case .backupPreview(let loaded) = model.stage else {
            return XCTFail("The app must recognize its own backup and show a restore preview: \(model.stage)")
        }
        XCTAssertEqual(loaded, archive)
    }

    func testBackupRestoresEveryRecordIntoAnotherStore() async throws {
        let source = try await populatedStore()
        let archive = try await source.makeBackupArchive(createdAt: Date(timeIntervalSinceReferenceDate: 812_345_678.25))
        let decoded = try BackupArchive.decode(try archive.encoded())
        XCTAssertEqual(decoded, archive)
        XCTAssertEqual(archive.transactions.count, 3)
        XCTAssertFalse(archive.deletedSeedCategoryIds.isEmpty)

        let target = try await freshStore()
        try await target.save(expense(99_00, account: Account.defaultCashId, on: Date()))
        try await target.restore(from: decoded)

        let restored = try await target.makeBackupArchive(createdAt: archive.createdAt)
        XCTAssertEqual(restored, archive)
        let sourceBalances = try await source.balancesByAccount()
        let targetBalances = try await target.balancesByAccount()
        XCTAssertEqual(targetBalances, sourceBalances)
        XCTAssertEqual(sourceBalances[Account.defaultCashId], -42_50 - 100_00)
    }

    func testSubcategoryWhoseParentIsGoneStillRestores() async throws {
        let store = try await populatedStore()
        var archive = try await store.makeBackupArchive(createdAt: .distantPast)
        let orphan = try XCTUnwrap(archive.categories.firstIndex { $0.parentId != nil })
        archive.categories[orphan].parentId = UUID()

        let target = try await freshStore()
        try await target.restore(from: try BackupArchive.decode(try archive.encoded()))

        let restored = try await target.makeBackupArchive(createdAt: .distantPast)
        XCTAssertEqual(restored, archive)
    }

    func testOnlyRolynBackupsFromThisVersionOrOlderDecode() throws {
        XCTAssertThrowsError(try BackupArchive.decode(Data(#"{"format":"other","version":1}"#.utf8))) {
            XCTAssertEqual($0 as? BackupArchiveError, .notABackup)
        }
        var future = BackupArchive(createdAt: Date())
        future.version = BackupArchive.currentVersion + 1
        XCTAssertThrowsError(try BackupArchive.decode(try future.encoded())) {
            XCTAssertEqual($0 as? BackupArchiveError, .newerVersion)
        }
        let broken = Data(#"{"format":"com.ostinos.rolyn.backup","version":1,"createdAt":"soon"}"#.utf8)
        XCTAssertThrowsError(try BackupArchive.decode(broken)) {
            XCTAssertEqual($0 as? BackupArchiveError, .damaged)
        }
        let valid = try BackupArchive(createdAt: Date()).encoded()
        XCTAssertThrowsError(try BackupArchive.decode(valid.prefix(valid.count / 2)))
        XCTAssertNoThrow(try BackupArchive.decode(valid))
    }

    func testLibraryKeepsTheNewestAutomaticBackupsAndEveryManualOne() throws {
        let directory = try temporaryDirectory()
        let library = BackupLibrary(directory: directory)
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        for day in 0..<12 {
            try library.save(Data("{}".utf8), createdAt: start.addingTimeInterval(Double(day) * 86_400), automatic: true)
        }
        try library.save(Data("{}".utf8), createdAt: start.addingTimeInterval(-86_400), automatic: false)

        try library.pruneAutomatic()

        let files = try library.files()
        XCTAssertEqual(files.filter(\.isAutomatic).count, BackupLibrary.automaticKeepCount)
        XCTAssertEqual(files.filter { !$0.isAutomatic }.map(\.createdAt), [start.addingTimeInterval(-86_400)])
        XCTAssertEqual(files.first?.createdAt, start.addingTimeInterval(11 * 86_400))
        XCTAssertEqual(files.filter(\.isAutomatic).last?.createdAt, start.addingTimeInterval(2 * 86_400))
    }

    func testICloudCopiesNotYetOnThisDeviceStillList() throws {
        let directory = try temporaryDirectory()
        let date = Date(timeIntervalSince1970: 1_790_000_000)
        let name = BackupLibrary.name(for: date, automatic: true)
        FileManager.default.createFile(atPath: directory.appending(path: ".\(name).icloud").path, contents: Data())

        let files = try BackupLibrary(directory: directory).files()

        XCTAssertEqual(files.map(\.url.lastPathComponent), [name])
        XCTAssertEqual(files.first?.createdAt, date)
        XCTAssertEqual(files.first?.isAutomatic, true)
        XCTAssertNil(files.first?.byteCount)
    }

    func testSafetyCopyCannotOverwriteAnotherBackupCreatedInTheSameSecond() throws {
        let library = BackupLibrary(directory: try temporaryDirectory())
        let date = Date(timeIntervalSince1970: 1_790_000_000)
        let original = try library.save(Data("first".utf8), createdAt: date, automatic: false)
        let safety = try library.save(Data("second".utf8), createdAt: date, automatic: false)
        XCTAssertNotEqual(original.url, safety.url)
        XCTAssertEqual(try BackupLibrary.read(original.url), Data("first".utf8))
        XCTAssertEqual(try BackupLibrary.read(safety.url), Data("second".utf8))
        XCTAssertEqual(try library.files().count, 2)
    }

    private func freshStore() async throws -> RolynStore {
        let store = RolynStore(modelContainer: try DataStack.makeContainer(inMemory: true))
        try await store.seedIfNeeded()
        return store
    }

    private func populatedStore() async throws -> RolynStore {
        let store = try await freshStore()
        let card = Account(
            id: UUID(), name: "Card", iconAsset: "creditcard.fill", imageData: Data([1, 2, 3]),
            currency: .eur, initialBalance: Money(amountMinor: 500_00, currency: .eur), sortOrder: 1
        )
        try await store.save(card)
        let food = Category(id: UUID(), workspaceId: Workspace.defaultId, name: "Street food", icon: "fork.knife", colorHex: 0xFF8800)
        let tacos = Category(id: UUID(), workspaceId: Workspace.defaultId, name: "Tacos", icon: "leaf", colorHex: 0xFF8800, parentId: food.id)
        try await store.save(food)
        try await store.save(tacos)

        var lunch = expense(42_50, account: Account.defaultCashId, on: Date(timeIntervalSinceReferenceDate: 810_000_000.5))
        lunch.categoryId = food.id
        lunch.subcategoryId = tacos.id
        lunch.originalMerchantName = "TACO BAR 12"
        try await store.save(lunch)
        try await store.save(Transaction(
            id: UUID(), money: Money(amountMinor: 1_200_00, currency: .eur), kind: .income,
            date: Date(timeIntervalSinceReferenceDate: 810_100_000), accountId: card.id,
            categoryId: nil, comment: "Salary", needsReview: false, recurringRuleId: nil
        ))
        try await store.save(Transaction(
            id: UUID(), money: Money(amountMinor: 100_00, currency: .pln), kind: .transfer(toAccountId: card.id),
            date: Date(timeIntervalSinceReferenceDate: 810_200_000), accountId: Account.defaultCashId,
            categoryId: nil, comment: "", needsReview: true, recurringRuleId: nil
        ))
        try await store.save(RecurringRule(
            id: UUID(), name: "Rent", money: Money(amountMinor: 2_000_00, currency: .pln), kind: .expense,
            accountId: Account.defaultCashId, categoryId: food.id, comment: "",
            schedule: .yearly(month: 3, day: 5), nextFireDate: Date(timeIntervalSinceReferenceDate: 820_000_000)
        ))
        try await store.saveBudget(Budget(id: UUID(), categoryId: food.id, limit: Money(amountMinor: 300_00, currency: .pln)))
        try await store.saveSubscription(Subscription(
            name: "Music", amount: Money(amountMinor: 9_99, currency: .eur), cadence: .monthly,
            nextChargeDate: Date(timeIntervalSinceReferenceDate: 815_000_000), colorHex: 0x1DB954, logoData: Data([9])
        ), workspaceId: Workspace.defaultId)
        let merchant = try XCTUnwrap(MerchantSeed.definitions.first).merchant
        try await store.saveMerchantCategoryRule(
            merchantId: merchant.id, categoryId: food.id, subcategoryId: tacos.id,
            createdAt: Date(timeIntervalSinceReferenceDate: 811_000_000)
        )
        let seeded = try XCTUnwrap(CategorySeed.categories.first { !$0.isSystem && $0.parentId == nil })
        try await store.deleteCategory(id: seeded.id)
        return store
    }

    private func expense(_ amountMinor: Int, account: UUID, on date: Date) -> Transaction {
        Transaction(
            id: UUID(), money: Money(amountMinor: amountMinor, currency: .pln), kind: .expense,
            date: date, accountId: account, categoryId: Category.uncategorizedId,
            comment: "", needsReview: false, recurringRuleId: nil
        )
    }

    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }
}

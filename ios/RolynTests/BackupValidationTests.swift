import XCTest
@testable import Rolyn

final class BackupValidationTests: XCTestCase {
    func testCompleteBackupAndUTF8SignatureDecodeWithoutChangingRecords() throws {
        let archive = fixture()
        XCTAssertNoThrow(try archive.validate())
        XCTAssertEqual(try BackupArchive.decode(archive.encoded()), archive)
        let signedJSON = Data([0xEF, 0xBB, 0xBF]) + (try archive.encoded())
        XCTAssertEqual(try BackupArchive.decode(signedJSON), archive)
        XCTAssertNoThrow(try BackupArchive(createdAt: .distantPast).validate())
    }

    func testDuplicateIDsInEachEntityAreRejectedDuringDecode() throws {
        let mutations: [(inout BackupArchive) -> Void] = [
            { $0.workspaces.append($0.workspaces[0]) },
            { $0.accounts.append($0.accounts[0]) },
            { $0.categories.append($0.categories[0]) },
            { $0.transactions.append($0.transactions[0]) },
            { $0.recurringRules.append($0.recurringRules[0]) },
            { $0.budgets.append($0.budgets[0]) },
            { $0.subscriptions.append($0.subscriptions[0]) },
            { $0.merchants.append($0.merchants[0]) },
            { $0.merchantRules.append($0.merchantRules[0]) },
            { $0.deletedSeedCategoryIds.append($0.deletedSeedCategoryIds[0]) },
        ]
        for (index, mutate) in mutations.enumerated() {
            var archive = fixture()
            mutate(&archive)
            XCTAssertThrowsError(try BackupArchive.decode(archive.encoded()), "Mutation \(index)") {
                XCTAssertEqual($0 as? BackupArchiveError, .damaged)
            }
        }
    }

    func testRequiredReferencesKindsAndSchedulesAreValidated() {
        let mutations: [(inout BackupArchive) -> Void] = [
            { $0.accounts[0].workspaceId = UUID() },
            { $0.categories[0].workspaceId = UUID() },
            { $0.transactions[0].accountId = UUID() },
            { $0.version = 1; $0.transactions[0].kindRaw = 2 },
            { $0.transactions[0].kindRaw = 2; $0.transactions[0].transferToAccountId = UUID() },
            { $0.transactions[0].kindRaw = 3 },
            { $0.transactions[0].transferToAccountId = $0.accounts[0].id },
            { $0.recurringRules[0].accountId = UUID() },
            { $0.recurringRules[0].kindRaw = 2 },
            { $0.recurringRules[0].kindRaw = 2; $0.recurringRules[0].transferToAccountId = UUID() },
            { $0.recurringRules[0].scheduleKindRaw = 2 },
            { $0.recurringRules[0].monthlyDay = 0 },
            { $0.recurringRules[0].monthlyDay = 32 },
            { $0.recurringRules[0].scheduleKindRaw = 1; $0.recurringRules[0].scheduleMonth = 13 },
            { $0.budgets[0].workspaceId = UUID() },
            { $0.subscriptions[0].workspaceId = UUID() },
            { $0.subscriptions[0].cadence = "weekly" },
            { $0.categories[0].kindRaw = 3 },
            { $0.transactions[0].categorizationSourceRaw = "unknown" },
            { $0.transactions[0].categorizationConfidenceRaw = 3 },
            { $0.merchantRules[0].merchantId = UUID() },
            { $0.merchantRules[0].sourceRaw = "unknown" },
        ]
        assertDamaged(mutations)
    }

    func testUnrepresentableMoneyCurrencyDatesAndColorsAreRejected() {
        let mutations: [(inout BackupArchive) -> Void] = [
            { $0.createdAt = Date(timeIntervalSinceReferenceDate: .infinity) },
            { $0.transactions[0].date = Date(timeIntervalSinceReferenceDate: .nan) },
            { $0.recurringRules[0].nextFireDate = Date(timeIntervalSinceReferenceDate: -.infinity) },
            { $0.subscriptions[0].nextChargeDate = Date(timeIntervalSinceReferenceDate: .infinity) },
            { $0.merchantRules[0].createdAt = Date(timeIntervalSinceReferenceDate: .infinity) },
            { $0.accounts[0].initialBalanceMinor = .min },
            { $0.transactions[0].amountMinor = .min },
            { $0.recurringRules[0].amountMinor = .min },
            { $0.budgets[0].limitMinor = .min },
            { $0.subscriptions[0].amountMinor = .min },
            { $0.accounts[0].currencyExponent = -1 },
            { $0.transactions[0].currencyExponent = .max },
            { $0.recurringRules[0].currencyExponent = 4 },
            { $0.budgets[0].currencyCode = "" },
            { $0.subscriptions[0].currencyCode = "EURO" },
            { $0.accounts[0].currencyCode = "123" },
            { $0.workspaces[0].colorHex = -1 },
            { $0.accounts[0].iconColorHex = .max },
            { $0.categories[0].colorHex = -1 },
            { $0.subscriptions[0].colorHex = .max },
            { $0.version = 0 },
            { $0.version = -1 },
        ]
        assertDamaged(mutations)
    }

    func testLegacyCurrencyAndOptionalDeletedCategoryReferencesRemainRestorable() throws {
        var archive = fixture()
        archive.accounts[0].currencyCode = "KWD"
        archive.accounts[0].currencyExponent = 3
        archive.categories[0].parentId = UUID()
        archive.transactions[0].categoryId = UUID()
        archive.transactions[0].subcategoryId = UUID()
        archive.recurringRules[0].categoryId = UUID()
        archive.merchantRules[0].categoryId = UUID()
        archive.merchantRules[0].subcategoryId = UUID()
        XCTAssertEqual(try BackupArchive.decode(archive.encoded()), archive)
    }

    func testDirectRestoreRejectsDamageBeforeReplacingExistingStore() async throws {
        let store = RolynStore(modelContainer: try DataStack.makeContainer(inMemory: true))
        try await store.seedIfNeeded()
        let createdAt = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let before = try await store.makeBackupArchive(createdAt: createdAt)
        var damaged = fixture()
        damaged.transactions[0].accountId = UUID()

        do {
            try await store.restore(from: damaged)
            XCTFail("A malformed in-memory archive must be rejected, too")
        } catch {
            XCTAssertEqual(error as? BackupArchiveError, .damaged)
        }
        let after = try await store.makeBackupArchive(createdAt: createdAt)
        XCTAssertEqual(after, before)
    }

    func testRestoreRollsBackWhenRebuildingImportedSummariesOverflows() async throws {
        let store = RolynStore(modelContainer: try DataStack.makeContainer(inMemory: true))
        try await store.seedIfNeeded()
        let createdAt = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let before = try await store.makeBackupArchive(createdAt: createdAt)
        var archive = fixture()
        archive.transactions[0].amountMinor = .max
        var additional = archive.transactions[0]
        additional.id = UUID()
        additional.amountMinor = 1
        archive.transactions.append(additional)
        XCTAssertNoThrow(try archive.validate())

        do {
            try await store.restore(from: archive)
            XCTFail("Overflow during restoration must roll back the replacement")
        } catch {
            XCTAssertEqual(error as? StoreError, .numericOverflow)
        }
        let after = try await store.makeBackupArchive(createdAt: createdAt)
        XCTAssertEqual(after, before)
    }

    func testDeletingAccountAlsoRemovesItsSourceAndIncomingTransferRecurringRules() async throws {
        let store = RolynStore(modelContainer: try DataStack.makeContainer(inMemory: true))
        try await store.seedIfNeeded()
        let card = Account(
            id: UUID(), name: "Card", iconAsset: "creditcard.fill", currency: .pln,
            initialBalance: .zero(.pln), sortOrder: 1
        )
        try await store.save(card)
        let sourceRule = RecurringRule(
            id: UUID(), name: "Card rent", money: Money(amountMinor: 10_00, currency: .pln),
            kind: .expense, accountId: card.id, categoryId: nil, comment: "",
            schedule: .monthly(day: 1), nextFireDate: .distantFuture
        )
        let incomingRule = RecurringRule(
            id: UUID(), name: "Card top-up", money: Money(amountMinor: 10_00, currency: .pln),
            kind: .transfer(toAccountId: card.id), accountId: Account.defaultCashId,
            categoryId: nil, comment: "", schedule: .monthly(day: 1), nextFireDate: .distantFuture
        )
        try await store.save(sourceRule)
        try await store.save(incomingRule)

        try await store.deleteAccount(id: card.id)

        let archive = try await store.makeBackupArchive(createdAt: .distantPast)
        XCTAssertFalse(archive.recurringRules.contains { $0.id == sourceRule.id || $0.id == incomingRule.id })
        XCTAssertEqual(try BackupArchive.decode(archive.encoded()), archive)
    }

    private func assertDamaged(
        _ mutations: [(inout BackupArchive) -> Void],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        for (index, mutate) in mutations.enumerated() {
            var archive = fixture()
            mutate(&archive)
            XCTAssertThrowsError(try archive.validate(), "Mutation \(index)", file: file, line: line) {
                XCTAssertEqual($0 as? BackupArchiveError, .damaged, file: file, line: line)
            }
        }
    }

    private func fixture() -> BackupArchive {
        let workspace = UUID()
        let account = UUID()
        let category = UUID()
        let merchant = UUID()
        let recurring = UUID()
        let date = Date(timeIntervalSinceReferenceDate: 800_000_000)
        return BackupArchive(
            createdAt: date,
            workspaces: [.init(id: workspace, name: "Personal", icon: "person", colorHex: 0xFF8800, sortOrder: 0)],
            accounts: [.init(
                id: account, workspaceId: workspace, name: "Cash", iconAsset: "banknote.fill",
                iconColorHex: 0xFF8800, imageData: nil, currencyCode: "PLN", currencyExponent: 2,
                initialBalanceMinor: 500_00, sortOrder: 0, includeInBalance: true, isMain: true
            )],
            categories: [.init(
                id: category, workspaceId: workspace, key: "custom.food", name: "Food", icon: "fork.knife",
                colorHex: 0xFF8800, parentId: nil, sortOrder: 0, isSystem: false, kindRaw: 0, imageData: nil
            )],
            transactions: [.init(
                id: UUID(), amountMinor: 10_00, currencyCode: "PLN", currencyExponent: 2,
                kindRaw: 0, transferToAccountId: nil, date: date, accountId: account,
                categoryId: category, subcategoryId: nil, merchantId: merchant, originalMerchantName: nil,
                categorizationSourceRaw: "fallback", categorizationConfidenceRaw: 0,
                comment: "Lunch", needsReview: false, recurringRuleId: recurring, importKey: nil
            )],
            recurringRules: [.init(
                id: recurring, name: "Rent", amountMinor: 100_00, currencyCode: "PLN", currencyExponent: 2,
                kindRaw: 0, transferToAccountId: nil, accountId: account, categoryId: category,
                comment: "", monthlyDay: 31, nextFireDate: date, scheduleKindRaw: 0, scheduleMonth: 1
            )],
            budgets: [.init(
                id: UUID(), workspaceId: workspace, categoryId: category, limitMinor: 100_00,
                currencyCode: "PLN", currencyExponent: 2
            )],
            subscriptions: [.init(
                id: UUID(), workspaceId: workspace, name: "Music", amountMinor: 9_99,
                currencyCode: "EUR", currencyExponent: 2, cadence: "monthly",
                nextChargeDate: date, colorHex: 0xFF8800, imageData: nil
            )],
            merchants: [.init(id: merchant, canonicalName: "Cafe", aliases: [])],
            merchantRules: [.init(
                id: UUID(), merchantId: merchant, categoryId: category, subcategoryId: nil,
                sourceRaw: "userMerchantRule", createdAt: date
            )],
            deletedSeedCategoryIds: [UUID()]
        )
    }
}

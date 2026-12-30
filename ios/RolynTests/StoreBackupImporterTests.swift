import XCTest
import SwiftData
import SQLite3
@testable import Rolyn

final class StoreBackupImporterTests: XCTestCase {

    func testDuplicateAccountIdentifiersAreReportedAsDamagedBackup() throws {
        let url = try makeFixture()
        defer { try? FileManager.default.removeItem(at: url) }
        try execute(
            "INSERT INTO ZWALLETENTITY SELECT 2, ZISSOFTDELETED, ZSORTORDER, ZINCLUDEINBALANCE, ZINITIALBALANCE, ZICON, ZCOLOR, 'Second wallet', ZCURRENCYID, ZID FROM ZWALLETENTITY WHERE Z_PK = 1;",
            at: url
        )

        XCTAssertThrowsError(try StoreBackupImporter.parse(at: url)) { error in
            guard case StoreBackupImporter.BackupError.corrupt(let reason) = error else {
                return XCTFail("Expected damaged-backup error, got \(error)")
            }
            XCTAssertTrue(reason.contains("duplicate account"))
        }
    }

    func testDuplicateCategoryIdentifiersAreReportedAsDamagedBackup() throws {
        let url = try makeFixture()
        defer { try? FileManager.default.removeItem(at: url) }
        try execute(
            "INSERT INTO ZCATEGORYENTITY SELECT 2, ZISSOFTDELETED, ZSORTORDER, 'Second category', ZICON, ZCOLOR, ZPARENTID, ZTYPE, ZID FROM ZCATEGORYENTITY WHERE Z_PK = 1;",
            at: url
        )

        XCTAssertThrowsError(try StoreBackupImporter.parse(at: url)) { error in
            guard case StoreBackupImporter.BackupError.corrupt(let reason) = error else {
                return XCTFail("Expected damaged-backup error, got \(error)")
            }
            XCTAssertTrue(reason.contains("duplicate category"))
        }
    }

    func testDuplicateOperationIdentifiersAreReportedAsDamagedBackup() throws {
        let url = try makeFixture()
        defer { try? FileManager.default.removeItem(at: url) }
        try execute(
            "INSERT INTO ZOPERATIONENTITY SELECT 3, ZISSOFTDELETED, ZOCCURREDON, ZTYPE, ZAMOUNT, 'Second operation', ZWALLETID, ZDESTINATIONWALLETID, ZCATEGORYID, ZCURRENCYID, ZID FROM ZOPERATIONENTITY WHERE Z_PK = 1;",
            at: url
        )

        XCTAssertThrowsError(try StoreBackupImporter.parse(at: url)) { error in
            guard case StoreBackupImporter.BackupError.corrupt(let reason) = error else {
                return XCTFail("Expected damaged-backup error, got \(error)")
            }
            XCTAssertTrue(reason.contains("duplicate operation"))
        }
    }

    func testRecurringCurrencyMismatchIsReportedWithoutImportingTheRule() throws {
        let url = try makeFixture()
        defer { try? FileManager.default.removeItem(at: url) }
        try execute(
            """
            INSERT INTO ZCURRENCYENTITY VALUES
                (2, 0, 2, 'USD', X'88888888888888888888888888888888');
            UPDATE ZRECURRINGTEMPLATEENTITY SET ZCURRENCYID = X'88888888888888888888888888888888';
            """,
            at: url
        )

        let parsed = try StoreBackupImporter.parse(at: url)
        XCTAssertTrue(parsed.recurringRules.isEmpty)
        XCTAssertEqual(parsed.problems.count, 1)
        XCTAssertTrue(parsed.problems[0].reason.contains("currency"))
    }

    func testRejectsBackupBeforeOpenWhenFileOrPageLimitIsExceeded() throws {
        let url = try makeFixture()
        defer { try? FileManager.default.removeItem(at: url) }

        XCTAssertThrowsError(try StoreBackupImporter.parse(
            at: url,
            limits: .init(maxFileBytes: 1)
        )) { error in
            XCTAssertEqual(
                error as? ImportResourceError,
                .fileTooLarge(kind: "backup", maximumBytes: 1)
            )
        }

        XCTAssertThrowsError(try StoreBackupImporter.parse(
            at: url,
            limits: .init(maxPageCount: 1)
        )) { error in
            XCTAssertEqual(
                error as? ImportResourceError,
                .limitExceeded("The backup database has too many pages.")
            )
        }
    }

    func testRejectsTooManySQLiteRowsWithSmallSyntheticFixture() throws {
        let url = try makeFixture()
        defer { try? FileManager.default.removeItem(at: url) }
        try execute(
            """
            INSERT INTO ZCATEGORYENTITY VALUES
                (2, 0, 1, 'Travel', 'airplane', '#123456', NULL, 'expense',
                 X'77777777777777777777777777777777');
            """,
            at: url
        )

        XCTAssertThrowsError(try StoreBackupImporter.parse(
            at: url,
            limits: .init(maxRowsPerQuery: 1)
        )) { error in
            XCTAssertEqual(
                error as? ImportResourceError,
                .limitExceeded("The backup contains too many database rows.")
            )
        }
    }

    func testRejectsOversizedSQLiteBlobBeforeCopyingIt() throws {
        let url = try makeFixture()
        defer { try? FileManager.default.removeItem(at: url) }
        try execute(
            "UPDATE ZCATEGORYICONENTITY SET ZIMAGEDATA = zeroblob(1025);",
            at: url
        )

        XCTAssertThrowsError(try StoreBackupImporter.parse(
            at: url,
            limits: .init(maxBlobBytes: 1_024)
        )) { error in
            XCTAssertEqual(
                error as? ImportResourceError,
                .limitExceeded("A binary value in the backup is too large.")
            )
        }
    }

    func testRejectsOversizedSQLiteTextBeforeCreatingString() throws {
        let url = try makeFixture()
        defer { try? FileManager.default.removeItem(at: url) }
        try execute(
            "UPDATE ZWALLETENTITY SET ZNAME = printf('%01025d', 0);",
            at: url
        )

        XCTAssertThrowsError(try StoreBackupImporter.parse(
            at: url,
            limits: .init(maxTextBytes: 1_024)
        )) { error in
            XCTAssertEqual(
                error as? ImportResourceError,
                .limitExceeded("A text value in the backup is too large.")
            )
        }
    }

    func testParsesAndAppliesNativeStoreBackup() async throws {
        let url = try makeFixture()
        defer { try? FileManager.default.removeItem(at: url) }

        let plan = try StoreBackupImporter.parse(at: url)
        XCTAssertEqual(plan.wallets.count, 1)
        XCTAssertEqual(plan.categories.count, 1)
        XCTAssertEqual(plan.rows.count, 1, "soft-deleted operations are excluded")
        XCTAssertEqual(plan.recurringRules.count, 1)
        XCTAssertEqual(plan.wallets[0].initialBalance.amountMinor, 10_000)
        XCTAssertEqual(plan.rows[0].money.amountMinor, 1_234)
        XCTAssertEqual(plan.categories[0].imageData?.prefix(4), Data([0x89, 0x50, 0x4E, 0x47]))

        let container = try DataStack.makeContainer(inMemory: true)
        let store = RolynStore(modelContainer: container)
        try await store.seedIfNeeded()

        let resolved = try await store.resolve(plan: plan)
        XCTAssertTrue(resolved.hasChanges)
        let result = try await store.apply(plan: resolved)
        XCTAssertEqual(result.imported, 1)
        XCTAssertEqual(result.createdWallets, 1)
        XCTAssertEqual(result.createdCategories, 1)
        XCTAssertEqual(result.createdRecurringRules, 1)

        let accounts: [Account] = try await store.all()
        XCTAssertEqual(accounts.count, 1, "empty seeded Cash is replaced by restored accounts")
        XCTAssertEqual(accounts[0].name, "Wallet")
        let balances = try await store.balancesByAccount()
        XCTAssertEqual(balances[accounts[0].id], 8_766)

        let afterImport = try await store.resolve(plan: plan)
        XCTAssertFalse(afterImport.hasChanges)
        XCTAssertEqual(afterImport.duplicateCount, 1)
        XCTAssertEqual(afterImport.newRecurringRules, 0)
    }

    private func makeFixture() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Rolyn-store-\(UUID().uuidString).store")
        var database: OpaquePointer?
        guard sqlite3_open(url.path, &database) == SQLITE_OK, let database else {
            throw FixtureError.sqlite("Couldn't create fixture")
        }
        defer { sqlite3_close(database) }

        try execute(
            """
            CREATE TABLE ZCURRENCYENTITY (
                Z_PK INTEGER PRIMARY KEY, ZISSOFTDELETED INTEGER, ZPRECISION INTEGER,
                ZCODE TEXT, ZID BLOB
            );
            CREATE TABLE ZWALLETENTITY (
                Z_PK INTEGER PRIMARY KEY, ZISSOFTDELETED INTEGER, ZSORTORDER INTEGER,
                ZINCLUDEINBALANCE INTEGER, ZINITIALBALANCE DECIMAL, ZICON TEXT,
                ZCOLOR TEXT, ZNAME TEXT, ZCURRENCYID BLOB, ZID BLOB
            );
            CREATE TABLE ZCATEGORYENTITY (
                Z_PK INTEGER PRIMARY KEY, ZISSOFTDELETED INTEGER, ZSORTORDER INTEGER,
                ZNAME TEXT, ZICON TEXT, ZCOLOR TEXT, ZPARENTID BLOB, ZTYPE TEXT, ZID BLOB
            );
            CREATE TABLE ZCATEGORYICONENTITY (
                Z_PK INTEGER PRIMARY KEY, ZIDENTIFIEDBY TEXT, ZIMAGEDATA BLOB
            );
            CREATE TABLE ZOPERATIONENTITY (
                Z_PK INTEGER PRIMARY KEY, ZISSOFTDELETED INTEGER, ZOCCURREDON REAL,
                ZTYPE TEXT, ZAMOUNT DECIMAL, ZCOMMENT TEXT, ZWALLETID BLOB,
                ZDESTINATIONWALLETID BLOB, ZCATEGORYID BLOB, ZCURRENCYID BLOB, ZID BLOB
            );
            CREATE TABLE ZRECURRINGTEMPLATEENTITY (
                Z_PK INTEGER PRIMARY KEY, ZISSOFTDELETED INTEGER, ZISACTIVE INTEGER,
                ZNAME TEXT, ZAMOUNT DECIMAL, ZTYPE TEXT, ZDAYOFMONTH INTEGER,
                ZNEXTOCCURRENCEDATE REAL, ZSTARTDATE REAL, ZCREATEDAT REAL,
                ZCOMMENT TEXT, ZWALLETID BLOB, ZCATEGORYID BLOB, ZCURRENCYID BLOB,
                ZFREQUENCY TEXT, ZFREQUENCYINTERVAL INTEGER, ZID BLOB
            );

            INSERT INTO ZCURRENCYENTITY VALUES
                (1, 0, 2, 'PLN', X'11111111111111111111111111111111');
            INSERT INTO ZWALLETENTITY VALUES
                (1, 0, 0, 1, 100, 'banknote.fill', '#123456', 'Wallet',
                 X'11111111111111111111111111111111',
                 X'22222222222222222222222222222222');
            INSERT INTO ZCATEGORYENTITY VALUES
                (1, 0, 0, 'Food', 'photo:AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA:1.0:0.0:0.0',
                 '#ABCDEF', NULL, 'expense', X'33333333333333333333333333333333');
            INSERT INTO ZCATEGORYICONENTITY VALUES
                (1, 'AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA', X'0189504E470D0A1A0A');
            INSERT INTO ZOPERATIONENTITY VALUES
                (1, 0, 1000, 'expense', 12.34, 'Lunch',
                 X'22222222222222222222222222222222', NULL,
                 X'33333333333333333333333333333333',
                 X'11111111111111111111111111111111',
                 X'44444444444444444444444444444444');
            INSERT INTO ZOPERATIONENTITY VALUES
                (2, 1, 1001, 'expense', 99, 'Deleted',
                 X'22222222222222222222222222222222', NULL,
                 X'33333333333333333333333333333333',
                 X'11111111111111111111111111111111',
                 X'66666666666666666666666666666666');
            INSERT INTO ZRECURRINGTEMPLATEENTITY VALUES
                (1, 0, 1, 'Rent', 50, 'expense', 10, 2000, NULL, 1000, '',
                 X'22222222222222222222222222222222',
                 X'33333333333333333333333333333333',
                 X'11111111111111111111111111111111',
                 'monthly', 1, X'55555555555555555555555555555555');
            """,
            in: database
        )
        return url
    }

    private func execute(_ sql: String, in database: OpaquePointer) throws {
        var errorPointer: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(database, sql, nil, nil, &errorPointer) == SQLITE_OK else {
            let message = errorPointer.map { String(cString: $0) } ?? "Unknown SQLite error"
            sqlite3_free(errorPointer)
            throw FixtureError.sqlite(message)
        }
    }

    private func execute(_ sql: String, at url: URL) throws {
        var database: OpaquePointer?
        guard sqlite3_open(url.path, &database) == SQLITE_OK, let database else {
            throw FixtureError.sqlite("Couldn't mutate fixture")
        }
        defer { sqlite3_close(database) }
        try execute(sql, in: database)
    }

    private enum FixtureError: Error {
        case sqlite(String)
    }
}

import XCTest
import UniformTypeIdentifiers
@testable import Rolyn

final class ImportDocumentTests: XCTestCase {
    func testBackupIsRecognizedByContentsEvenWhenRenamed() throws {
        let archive = BackupArchive(createdAt: Date(timeIntervalSince1970: 1_700_000_000))
        for name in ["copy.json", "copy.csv", "copy.xlsx", "copy.pdf", "copy", "copy.ROLYNBACKUP"] {
            guard case .backup(let decoded) = try ImportDocument.parse(data: archive.encoded(), fileName: name) else {
                return XCTFail("Didn't recognize backup renamed to \(name)")
            }
            XCTAssertEqual(decoded, archive)
        }
    }

    func testDelimitedTablesAndJSONUseTheSameRowSemantics() throws {
        let fixtures = [
            ("statement.csv", "Date,Amount,Currency,Comment\n2026-06-18,-12.34,EUR,Coffee\n"),
            ("statement.tsv", "Date\tAmount\tCurrency\tComment\n2026-06-18\t-12.34\tEUR\tCoffee\n"),
            ("statement.txt", "Date;Amount;Currency;Comment\n2026-06-18;-12,34;EUR;Coffee\n"),
            ("statement.json", #"[{"date":"2026-06-18","amount":-12.34,"currency":"EUR","comment":"Coffee"}]"#),
            ("renamed.xlsx", "Date,Amount,Currency,Comment\n2026-06-18,-12.34,EUR,Coffee\n"),
            ("renamed.json", "Date,Amount,Currency,Comment\n2026-06-18,-12.34,EUR,Coffee\n"),
        ]
        for (name, text) in fixtures {
            guard case .transactions(let plan) = try ImportDocument.parse(data: Data(text.utf8), fileName: name) else {
                return XCTFail("Expected statement: \(name)")
            }
            XCTAssertTrue(plan.problems.isEmpty, "\(name): \(plan.problems)")
            XCTAssertEqual(plan.rows.count, 1)
            XCTAssertEqual(plan.rows.first?.money, Money(amountMinor: 1234, currency: .eur))
            XCTAssertEqual(plan.rows.first?.kind, .expense)
            XCTAssertEqual(plan.rows.first?.comment, "Coffee")
        }
    }

    func testUnsupportedBinaryAndBrokenBackupReturnUsefulErrors() throws {
        for (name, data) in [
            ("statement.pdf", Data("%PDF-1.7".utf8)),
            ("statement.xls", Data([0xD0, 0xCF, 0x11, 0xE0])),
            ("backup.rolynbackup", Data("broken".utf8)),
            ("archive.zip", Data("not a ZIP archive".utf8)),
            ("export.rolynexport", Data("Rolyn_ENC_V9".utf8)),
        ] {
            XCTAssertThrowsError(try ImportDocument.parse(data: data, fileName: name)) { error in
                XCTAssertFalse(error.localizedDescription.isEmpty)
            }
        }
    }

    @MainActor
    func testFilePickerAllowsTheAppsOwnBackup() {
        XCTAssertTrue(ImportView.allowedContentTypes.contains {
            BackupLibrary.contentType.conforms(to: $0)
        })
    }

    @MainActor
    func testEncryptedBackupUsesBackupPreviewAfterUnlock() async throws {
        let deps = AppDependencies(inMemory: true)
        _ = try await deps.bootstrap()
        let archive = try await deps.makeBackupArchive()
        let encrypted = try EncryptedExportService.encrypt(data: archive.encoded(), password: "test password")
        let model = ImportViewModel(deps: deps)
        await model.load(url: try temporaryFile(encrypted, name: "saved.rolynexport"))
        guard case .locked = model.stage else { return XCTFail("Password must be requested") }
        await model.unlock(password: "wrong")
        guard case .locked = model.stage else { return XCTFail("A wrong password must allow retry") }
        XCTAssertNotNil(model.passwordError)
        await model.unlock(password: "test password")
        guard case .backupPreview(let decoded) = model.stage else { return XCTFail("Unlocked backup must be recognized") }
        XCTAssertEqual(decoded, archive)
        XCTAssertNil(model.passwordError)
    }

    @MainActor
    func testCorrectPasswordWithBadPayloadReportsFileError() async throws {
        let deps = AppDependencies(inMemory: true)
        _ = try await deps.bootstrap()
        let encrypted = try EncryptedExportService.encrypt(data: Data("invalid file".utf8), password: "test")
        let model = ImportViewModel(deps: deps)
        await model.load(url: try temporaryFile(encrypted, name: "saved.rolynexport"))
        await model.unlock(password: "test")
        guard case .failed = model.stage else { return XCTFail("Payload error must not ask for the password again") }
        XCTAssertNil(model.passwordError)
    }

    @MainActor
    func testDamagedCryptoHeaderDoesNotRequestEndlessPasswordRetries() async throws {
        let deps = AppDependencies(inMemory: true)
        _ = try await deps.bootstrap()
        var encrypted = try EncryptedExportService.encrypt(data: Data("payload".utf8), password: "test")
        encrypted.replaceSubrange(12..<16, with: [0, 0, 0, 1])
        let model = ImportViewModel(deps: deps)
        await model.load(url: try temporaryFile(encrypted, name: "saved.rolynexport"))
        await model.unlock(password: "test")
        guard case .failed = model.stage else { return XCTFail("A corrupt crypto header cannot be fixed by another password") }
    }

    @MainActor
    func testExplicitEncodingIsUsedByTheImportScreen() async throws {
        let deps = AppDependencies(inMemory: true)
        _ = try await deps.bootstrap()
        let model = ImportViewModel(deps: deps)
        model.textEncoding = .windowsCP1251
        let csv = "Дата;Сумма;Комментарий\n18.06.2026;-12,34;Кофе\n"
        let data = try XCTUnwrap(csv.data(using: .windowsCP1251))
        await model.load(url: try temporaryFile(data, name: "statement.csv"))
        guard case .preview(let plan) = model.stage else { return XCTFail("Expected parsed statement: \(model.stage)") }
        XCTAssertEqual(plan.rows.first?.comment, "Кофе")
        XCTAssertEqual(model.textEncoding, .windowsCP1251)
    }

    @MainActor
    func testBackupPreviewDoesNotChangeDataAndRestoreSavesSafetyCopy() async throws {
        let deps = AppDependencies(inMemory: true)
        _ = try await deps.bootstrap()
        let accounts = try await deps.accounts.all()
        let account = try XCTUnwrap(accounts.first)
        let original = transaction(accountId: account.id, amount: 999)
        try await deps.transactions.save(original)
        var before = try await deps.makeBackupArchive()

        let source = RolynStore(modelContainer: try DataStack.makeContainer(inMemory: true))
        try await source.seedIfNeeded()
        let replacement = transaction(accountId: Account.defaultCashId, amount: 1234)
        try await source.save(replacement)
        let archive = try await source.makeBackupArchive(createdAt: .distantPast)
        let directory = try temporaryDirectory()
        let library = BackupLibrary(directory: directory.appendingPathComponent("safety"))
        let model = ImportViewModel(deps: deps, safetyLibrary: library)
        await model.load(url: try temporaryFile(archive.encoded(), name: "saved.rolynbackup"))
        guard case .backupPreview = model.stage else { return XCTFail("Expected preview") }
        let previewTransactions = try await deps.transactions.page(limit: 10, offset: 0)
        XCTAssertEqual(previewTransactions, [original])

        await model.confirmRestore()

        guard case .restored = model.stage else { return XCTFail("Expected completed restore: \(model.stage)") }
        let restoredTransactions = try await deps.transactions.page(limit: 10, offset: 0)
        XCTAssertEqual(restoredTransactions, [replacement])
        let safetyFile = try XCTUnwrap(library.files().first)
        let safety = try BackupArchive.decode(BackupLibrary.read(safetyFile.url))
        before.createdAt = safety.createdAt
        XCTAssertEqual(safety, before)
    }

    @MainActor
    func testFailureToSaveSafetyCopyKeepsCurrentData() async throws {
        let deps = AppDependencies(inMemory: true)
        _ = try await deps.bootstrap()
        let original = transaction(accountId: Account.defaultCashId, amount: 999)
        try await deps.transactions.save(original)
        let archive = BackupArchive(createdAt: .distantPast)
        let occupied = try temporaryFile(Data("occupied".utf8), name: "file")
        let model = ImportViewModel(deps: deps, safetyLibrary: BackupLibrary(directory: occupied))
        await model.load(url: try temporaryFile(archive.encoded(), name: "empty.rolynbackup"))
        await model.confirmRestore()
        guard case .failed = model.stage else { return XCTFail("Saving a safety copy must succeed before replacement") }
        let unchangedTransactions = try await deps.transactions.page(limit: 10, offset: 0)
        XCTAssertEqual(unchangedTransactions, [original])
    }

    @MainActor
    func testStatementFormatsAndEncryptedExportImportThroughTheScreenWithoutDuplicates() async throws {
        let csv = "Date,Amount,Currency,Comment\n2026-06-18,-12.34,PLN,Coffee\n"
        let ofx = "<OFX><BANKMSGSRSV1><STMTTRNRS><STMTRS><CURDEF>PLN<BANKACCTFROM><BANKID>123<ACCTID>Card</BANKACCTFROM><BANKTRANLIST><STMTTRN><TRNTYPE>DEBIT<DTPOSTED>20260618<TRNAMT>-12.34<FITID>payment-1<NAME>Coffee</STMTTRN></BANKTRANLIST></STMTRS></STMTTRNRS></BANKMSGSRSV1></OFX>"
        let json = #"[{"id":"payment-1","date":"2026-06-18","amount":-12.34,"currency":"PLN","comment":"Coffee"}]"#
        let qif = "!Type:Bank\nD18/06/2026\nT-12.34\nPCoffee\n^\n"
        let encrypted = try EncryptedExportService.encrypt(data: Data(csv.utf8), password: "test")
        for (name, data) in [
            ("statement.csv", Data(csv.utf8)), ("statement.qfx", Data(ofx.utf8)),
            ("statement.json", Data(json.utf8)), ("statement.qif", Data(qif.utf8)),
            ("statement.rolynexport", encrypted),
        ] {
            let deps = AppDependencies(inMemory: true)
            _ = try await deps.bootstrap()
            let model = ImportViewModel(deps: deps)
            let url = try temporaryFile(data, name: name)
            for attempt in 0..<2 {
                await model.load(url: url)
                if case .locked = model.stage { await model.unlock(password: "test") }
                guard case .preview(let plan) = model.stage else { return XCTFail("\(name): expected preview, got \(model.stage)") }
                XCTAssertEqual(plan.rows.count, 1, name)
                XCTAssertEqual(plan.duplicateCount, attempt, name)
                await model.confirm()
                guard case .done(let result) = model.stage else { return XCTFail("\(name): expected import completion") }
                XCTAssertEqual(result.imported, attempt == 0 ? 1 : 0, name)
                let transactions = try await deps.transactions.page(limit: 10, offset: 0)
                XCTAssertEqual(transactions.count, 1, name)
                XCTAssertEqual(transactions.first?.money.amountMinor, 1234, name)
            }
        }
    }

    private func transaction(accountId: UUID, amount: Int) -> Transaction {
        Transaction(id: UUID(), money: Money(amountMinor: amount, currency: .pln), kind: .expense,
                    date: Date(timeIntervalSince1970: 1_700_000_000), accountId: accountId,
                    categoryId: Category.uncategorizedId, comment: "", needsReview: false, recurringRuleId: nil)
    }

    private func temporaryFile(_ data: Data, name: String) throws -> URL {
        let url = try temporaryDirectory().appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }
}

import XCTest
import PDFKit
@testable import Rolyn

final class TransactionExportDetailsTests: XCTestCase {
    private let root = Rolyn.Category(id: UUID(), name: "Shopping", icon: "bag", colorHex: 0)

    private func transaction(category: Rolyn.Category, index: Int = 0, comment: String = "") -> Transaction {
        Transaction(
            id: UUID(), money: Money(amountMinor: 15999, currency: .pln), kind: .expense,
            date: Date(timeIntervalSince1970: 1_700_000_000 + Double(index)), accountId: UUID(),
            categoryId: root.id, subcategoryId: category.id,
            originalMerchantName: "MANGO WARSZAWA CENTRUM", comment: comment,
            needsReview: false, recurringRuleId: nil
        )
    }

    func testCustomCSVIncludesHierarchyAndStoredIDs() {
        let child = Rolyn.Category(id: UUID(), name: "Mango", icon: "bag", colorHex: 0, parentId: root.id)
        let tx = transaction(category: child)
        let export = TransactionExporter.makeCSV(transactions: [tx], accounts: [], categories: [root, child], custom: true)
        XCTAssertTrue(export.csv.contains("Merchant,Parent category,Subcategory,Account ID,Category ID,Subcategory ID"))
        XCTAssertTrue(export.csv.contains("MANGO WARSZAWA CENTRUM,Shopping,Mango"))
        XCTAssertTrue(export.csv.contains(root.id.uuidString))
        XCTAssertTrue(export.csv.contains(child.id.uuidString))
        XCTAssertTrue(export.csv.contains("159.99,PLN"))
        XCTAssertEqual(export.operationCount, 1)
    }

    func testLegacyChildInCategoryFieldStillExportsCorrectPath() {
        let child = Rolyn.Category(id: UUID(), name: "Mango", icon: "bag", colorHex: 0, parentId: root.id)
        var tx = transaction(category: child)
        tx.categoryId = child.id
        tx.subcategoryId = nil
        let path = TransactionExporter.categoryPath(for: tx, categories: [root.id: root, child.id: child])
        XCTAssertEqual(path.parent, "Shopping")
        XCTAssertEqual(path.child, "Mango")
    }

    func testCatalogIncludesUnusedCategoriesAndEscapesNames() {
        let child = Rolyn.Category(id: UUID(), name: "=SUM(1,2)", icon: "bag", colorHex: 0, parentId: root.id)
        let csv = TransactionExporter.categoryCatalogCSV(categories: [root, child], transactions: [])
        XCTAssertTrue(csv.contains(child.id.uuidString))
        XCTAssertTrue(csv.contains("\"'=SUM(1,2)\""))
        XCTAssertTrue(csv.contains("Shopping,expense,,0,bag"))
    }

    @MainActor
    func testPreparedExportsProduceShareableFilesAndCleanUp() async throws {
        let deps = AppDependencies(inMemory: true)
        _ = try await deps.bootstrap()
        let accounts = try await deps.accounts.all()
        let account = try XCTUnwrap(accounts.first)
        let child = Rolyn.Category(id: UUID(), name: "Mango", icon: "bag", colorHex: 0, parentId: root.id)
        try await deps.categories.save(root)
        try await deps.categories.save(child)
        var tx = transaction(category: child)
        tx.accountId = account.id
        try await deps.transactions.save(tx)
        for format in [ExportViewModel.ExportFormat.csv, .pdf] {
            let model = ExportViewModel(deps: deps)
            model.selectedFormat = format
            model.custom = true
            let prepared = await model.prepare()
            XCTAssertTrue(prepared)
            XCTAssertEqual(model.shareURLs.count, 2)
            let primary = try XCTUnwrap(model.shareURLs.first)
            let data = try Data(contentsOf: primary)
            if format == .pdf { XCTAssertNotNil(PDFDocument(data: data)) }
            else { XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("Shopping,Mango")) }
            let catalog = try Data(contentsOf: model.shareURLs[1])
            XCTAssertTrue(String(decoding: catalog, as: UTF8.self).contains(child.id.uuidString))
            model.didExport()
            model.clearTemporaryFiles()
            XCTAssertFalse(FileManager.default.fileExists(atPath: primary.path))
            XCTAssertTrue(model.shareURLs.isEmpty)
        }
    }

    @MainActor
    func testPDFPaginatesWithoutDroppingUnicodeOrLongComments() throws {
        let child = Rolyn.Category(id: UUID(), name: "Żabka / Манго", icon: "bag", colorHex: 0, parentId: root.id)
        let transactions = (0..<35).map { transaction(category: child, index: $0, comment: "Row \($0) " + String(repeating: "Long comment with commas, quotes \" and newlines.\n", count: $0 == 0 ? 150 : 1) + " END-\($0)") }
        let data = try TransactionPDFExporter.makePDF(transactions: transactions, accounts: [], categories: [root, child], custom: true)
        let pdf = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertGreaterThan(pdf.pageCount, 2)
        let text = try XCTUnwrap(pdf.string)
        XCTAssertTrue(text.contains("Żabka / Манго"))
        XCTAssertTrue(text.contains("Category: Shopping"))
        XCTAssertTrue(text.contains("Subcategory:"))
        for index in 0..<35 { XCTAssertTrue(text.contains("END-\(index)"), "Missing end of operation \(index)") }
        XCTAssertTrue(text.contains("Category catalog"))
        for index in 0..<pdf.pageCount {
            XCTAssertTrue(pdf.page(at: index)?.string?.contains("Page \(index + 1)") == true)
            XCTAssertTrue(pdf.page(at: index)?.string?.contains("Rolyn — Detailed export") == true)
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Rolyn-export-layout-test.pdf")
        try data.write(to: url)
        print("EXPORT_PDF_FIXTURE: \(url.path)")
    }
}

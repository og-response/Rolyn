import XCTest
@testable import Rolyn

final class OperationTitleTests: XCTestCase {
    func testOlderBankImportsShowShortMerchantNames() {
        let names = [
            ("Żabka ZAKUP PRZY UŻYCIU KARTY 123", "Żabka"),
            ("ORANGE ZAKUP PRZY UŻYCIU KARTY", "Orange"),
            ("Media Expert ZAKUP PRZY UZYCIU KARTY", "Media Expert"),
            ("Mediamarkt HTTPS://MEDIAMARKT.PL/ORDER", "Media Markt"),
            ("Glovo DATA TRANSAKCJI: 2026-11-14", "Glovo"),
            ("Kwiaciarnia Luna ZAKUP PRZY UŻYCIU KARTY", "Kwiaciarnia Luna"),
        ]
        for (raw, title) in names {
            let transaction = expense(comment: raw, importKey: "bank-row")
            XCTAssertEqual(transaction.displayTitle(), title, raw)
            XCTAssertEqual(transaction.comment, raw)
        }
    }

    func testManualNameHasPriorityOverTheBankName() {
        let raw = "Żabka ZAKUP PRZY UŻYCIU KARTY"
        let transaction = expense(comment: "Kawa po pracy", raw: raw, importKey: "bank-row")
        XCTAssertEqual(transaction.displayTitle(merchantName: "Żabka"), "Kawa po pracy")
        XCTAssertEqual(transaction.originalMerchantName, raw)
    }

    func testManuallyEnteredLinksAndReferencesArePreserved() {
        let note = "Invoice #A12 https://example.com/invoice"
        XCTAssertEqual(expense(comment: note).displayTitle(), note)
    }

    func testBlankCommentUsesTheKnownMerchantOrOriginalName() {
        let transaction = expense(comment: "", raw: "Glovo DATA TRANSAKCJI: 2026-11-14")
        XCTAssertEqual(transaction.displayTitle(), "Glovo")
        XCTAssertEqual(transaction.displayTitle(merchantName: "Glovo"), "Glovo")
        XCTAssertNil(expense(comment: "   ").displayTitle())
    }

    func testLegacyTagIconsRenderAsCategorySymbols() {
        var category = Category(id: UUID(), name: "Alkohol", icon: "tag.fill", colorHex: 0)
        XCTAssertEqual(category.operationIcon, "wineglass")
        XCTAssertEqual(category.icon, "tag.fill")
        category.icon = "mug.fill"
        XCTAssertEqual(category.operationIcon, "mug.fill")
    }

    private func expense(comment: String, raw: String? = nil, importKey: String? = nil) -> Transaction {
        Transaction(
            id: UUID(), money: Money(amountMinor: 1_000, currency: .pln), kind: .expense,
            date: .now, accountId: UUID(), categoryId: nil, originalMerchantName: raw,
            comment: comment, needsReview: false, recurringRuleId: nil, importKey: importKey
        )
    }
}

import XCTest
import SwiftData
@testable import Rolyn

final class TransactionCategorizerTests: XCTestCase {
    private func makeStore() throws -> RolynStore {
        RolynStore(modelContainer: try DataStack.makeContainer(inMemory: true))
    }

    private func categorize(
        _ merchant: String?,
        rules: [MerchantCategoryRule] = [],
        override: (UUID, UUID?)? = nil
    ) -> CategorizationResult {
        TransactionCategorizer.Rolyn(userRules: rules).categorize(
            transaction: TransactionCategorizationInput(
                rawMerchantDescription: merchant,
                kind: .expense,
                transactionOverrideCategoryId: override?.0,
                transactionOverrideSubcategoryId: override?.1
            )
        )
    }

    func testNormalizerRemovesSafeBankNoiseWithoutLosingMerchantName() {
        let normalizer = MerchantNormalizer()
        XCTAssertEqual(normalizer.normalize("  ZARA POLSKA SP ZOO 0001  "), "zara polska")
        XCTAssertEqual(normalizer.normalize("UBER ***TRIP"), "uber trip")
        XCTAssertEqual(normalizer.normalize("ŻABKA   KRAKÓW"), "zabka krakow")
    }

    func testZaraPolskaResolvesToClothing() {
        let result = categorize("ZARA POLSKA SP ZOO 0001")
        XCTAssertEqual(result.merchant?.canonicalName, "Zara")
        XCTAssertEqual(result.categoryId, CategorySeed.ID.shopping)
        XCTAssertEqual(result.subcategoryId, CategorySeed.ID.clothing)
        XCTAssertEqual(result.source, .merchantDatabase)
        XCTAssertEqual(result.confidence, .high)
    }

    func testZaraHomeWinsOverMoreGeneralZaraAlias() {
        let result = categorize("ZARA HOME WARSZAWA")
        XCTAssertEqual(result.merchant?.canonicalName, "Zara Home")
        XCTAssertEqual(result.categoryId, CategorySeed.ID.shopping)
        XCTAssertEqual(result.subcategoryId, CategorySeed.ID.shoppingHome)
    }

    func testUberTripResolvesToTaxi() {
        let result = categorize("UBER *TRIP")
        XCTAssertEqual(result.merchant?.canonicalName, "Uber")
        XCTAssertEqual(result.categoryId, CategorySeed.ID.transport)
        XCTAssertEqual(result.subcategoryId, CategorySeed.ID.taxi)
    }

    func testStarbucksStoreNumberResolvesToCoffee() {
        let result = categorize("STARBUCKS 1234")
        XCTAssertEqual(result.merchant?.canonicalName, "Starbucks")
        XCTAssertEqual(result.categoryId, CategorySeed.ID.food)
        XCTAssertEqual(result.subcategoryId, CategorySeed.ID.coffee)
    }

    func testGlovoResolvesToKnownMerchantAndDelivery() {
        let result = categorize("GLOVO APP 45821")
        XCTAssertEqual(result.merchant?.id, MerchantSeed.ID.glovo)
        XCTAssertEqual(result.merchant?.canonicalName, "Glovo")
        XCTAssertEqual(result.categoryId, CategorySeed.ID.food)
        XCTAssertEqual(result.subcategoryId, CategorySeed.ID.delivery)
        XCTAssertEqual(result.source, .merchantDatabase)
        XCTAssertEqual(result.confidence, .high)
    }

    func testUserMerchantRuleOverridesBuiltInMerchantCategory() {
        let rule = MerchantCategoryRule(
            id: UUID(),
            merchantId: MerchantSeed.ID.zara,
            categoryId: CategorySeed.ID.other,
            subcategoryId: nil,
            source: .userMerchantRule,
            createdAt: Date()
        )
        let result = categorize("ZARA POLSKA 0121", rules: [rule])
        XCTAssertEqual(result.categoryId, CategorySeed.ID.other)
        XCTAssertNil(result.subcategoryId)
        XCTAssertEqual(result.source, .userMerchantRule)
    }

    func testTransactionOverrideDoesNotChangeOtherZaraTransactions() {
        let categorizer = TransactionCategorizer.Rolyn()
        let overridden = categorizer.categorize(transaction: TransactionCategorizationInput(
            rawMerchantDescription: "ZARA POLSKA 0121",
            kind: .expense,
            transactionOverrideCategoryId: CategorySeed.ID.other
        ))
        let nextTransaction = categorizer.categorize(transaction: TransactionCategorizationInput(
            rawMerchantDescription: "ZARA WARSZAWA 0001",
            kind: .expense
        ))

        XCTAssertEqual(overridden.categoryId, CategorySeed.ID.other)
        XCTAssertEqual(overridden.source, .userTransactionOverride)
        XCTAssertEqual(nextTransaction.categoryId, CategorySeed.ID.shopping)
        XCTAssertEqual(nextTransaction.subcategoryId, CategorySeed.ID.clothing)
        XCTAssertEqual(nextTransaction.source, .merchantDatabase)
    }

    func testMissingMerchantFallsBackToOther() {
        let result = categorize(nil)
        XCTAssertNil(result.merchant)
        XCTAssertEqual(result.categoryId, CategorySeed.ID.other)
        XCTAssertEqual(result.source, .fallback)
        XCTAssertEqual(result.confidence, .low)
    }

    func testTransferIsNotClassifiedAsExpense() {
        let result = TransactionCategorizer.Rolyn().categorize(
            transaction: TransactionCategorizationInput(
                rawMerchantDescription: "ZARA",
                kind: .transfer(toAccountId: UUID())
            )
        )
        XCTAssertEqual(result.categoryId, CategorySeed.ID.transfers)
        XCTAssertEqual(result.subcategoryId, CategorySeed.ID.betweenMyAccounts)
    }

    func testReimportPreservesOneTransactionOverrideAndLeavesOtherZaraAutomatic() async throws {
        let store = try makeStore()
        try await store.seedIfNeeded()
        let rows = ["first", "second"].enumerated().map { index, key in
            ImportedRow(
                date: Date(timeIntervalSince1970: 1_780_000_000 + Double(index)),
                kind: .expense,
                money: Money(amountMinor: 24_900, currency: .pln),
                walletName: "Primary Account",
                categoryName: "Zara",
                suggestedCategoryParentName: "Fashion",
                comment: index == 0 ? "ZARA POLSKA SP ZOO 0001" : "ZARA WARSZAWA 0002",
                importKey: key,
                deduplicationIgnoresWallet: true
            )
        }
        let plan = ImportPlan(
            rows: rows, newWallets: ["Primary Account"], newCategories: [], duplicateCount: 0, problems: []
        )
        _ = try await store.apply(plan: plan)
        var transactions = try await store.recent(limit: 10)
        XCTAssertEqual(transactions.count, 2)
        XCTAssertTrue(transactions.allSatisfy { $0.subcategoryId == CategorySeed.ID.clothing })

        var overridden = try XCTUnwrap(transactions.first { $0.importKey == "first" })
        overridden.categoryId = CategorySeed.ID.other
        overridden.subcategoryId = nil
        overridden.categorizationSource = .userTransactionOverride
        overridden.categorizationConfidence = .high
        try await store.save(overridden)

        _ = try await store.apply(plan: plan)
        transactions = try await store.recent(limit: 10)
        let first = try XCTUnwrap(transactions.first { $0.importKey == "first" })
        let second = try XCTUnwrap(transactions.first { $0.importKey == "second" })
        XCTAssertEqual(first.categoryId, CategorySeed.ID.other)
        XCTAssertNil(first.subcategoryId)
        XCTAssertEqual(first.categorizationSource, .userTransactionOverride)
        XCTAssertEqual(second.categoryId, CategorySeed.ID.shopping)
        XCTAssertEqual(second.subcategoryId, CategorySeed.ID.clothing)
    }

    func testMerchantRulePersistsAndCanBeRemoved() async throws {
        let store = try makeStore()
        try await store.seedIfNeeded()
        try await store.saveMerchantCategoryRule(
            merchantId: MerchantSeed.ID.zara,
            categoryId: CategorySeed.ID.other,
            subcategoryId: nil,
            createdAt: Date(timeIntervalSince1970: 1_780_000_000)
        )

        let saved = try await store.allMerchantCategoryRules()
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved[0].merchantId, MerchantSeed.ID.zara)
        XCTAssertEqual(saved[0].categoryId, CategorySeed.ID.other)

        try await store.deleteMerchantCategoryRule(merchantId: MerchantSeed.ID.zara)
        let afterDelete = try await store.allMerchantCategoryRules()
        XCTAssertTrue(afterDelete.isEmpty)
    }
}

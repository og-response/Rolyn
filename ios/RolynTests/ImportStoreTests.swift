import XCTest
import SwiftData
@testable import Rolyn

final class ImportStoreTests: XCTestCase {

    private func makeStore() throws -> RolynStore {
        let container = try DataStack.makeContainer(inMemory: true)
        return RolynStore(modelContainer: container)
    }

    private let header = "Date,Type,Amount,Currency,Wallet,Category,Comment,Tags,Author,Destination wallet,Destination amount,Created at"

    private func plan(_ lines: String...) throws -> ImportPlan {
        try TransactionImporter.parse(csv: ([header] + lines).joined(separator: "\n"))
    }

    private func nativeWallet(id: UUID = UUID(), name: String = "Wallet", order: Int = 0) -> ImportedWallet {
        ImportedWallet(
            id: id, name: name, iconAsset: "creditcard.fill", iconColorHex: 0x123456,
            currency: .pln, initialBalance: .zero(.pln), sortOrder: order, includeInBalance: true
        )
    }

    private func nativeRow(wallet: ImportedWallet, categoryId: UUID? = nil, categoryName: String? = nil) -> ImportedRow {
        let id = UUID()
        return ImportedRow(
            sourceId: id, date: Date(timeIntervalSince1970: 1_780_000_000), kind: .expense,
            money: Money(amountMinor: 100, currency: wallet.currency), walletName: wallet.name,
            walletId: wallet.id, destinationWalletName: nil, categoryName: categoryName,
            categoryId: categoryId, comment: "Native fixture", importKey: "store:\(id)"
        )
    }

    private func nativePlan(
        wallets: [ImportedWallet], rows: [ImportedRow], categories: [ImportedCategory] = []
    ) -> ImportPlan {
        ImportPlan(
            rows: rows, wallets: wallets, categories: categories,
            newWallets: wallets.map(\.name), newCategories: categories.map(\.name),
            duplicateCount: 0, problems: []
        )
    }

    func testSafeRestoreKeepsCurrentStoreWhenSavingItsBackupFails() async throws {
        let store = try makeStore()
        try await store.seedIfNeeded()
        _ = try await store.apply(plan: try plan(
            "2026-06-18,expense,10,PLN,Card,,Current operation,,fixture-user,,,2026-06-18 10:00"
        ))
        let date = Date(timeIntervalSince1970: 1_780_000_000)
        let before = try await store.makeBackupArchive(createdAt: date)

        do {
            try await store.restoreSafely(from: BackupArchive(createdAt: date), createdAt: date) { snapshot in
                XCTAssertEqual(snapshot, before)
                throw CocoaError(.fileWriteOutOfSpace)
            }
            XCTFail("A safety-backup write failure must stop replacement")
        } catch let error as CocoaError {
            XCTAssertEqual(error.code, .fileWriteOutOfSpace)
        }
        let after = try await store.makeBackupArchive(createdAt: date)
        XCTAssertEqual(after, before)
    }

    func testSafeRestoreRejectsDamagedCurrentSnapshotBeforeSavingOrReplacingIt() async throws {
        let store = try makeStore()
        try await store.seedIfNeeded()
        try await store.save(Transaction(
            id: UUID(), money: Money(amountMinor: 100, currency: .pln), kind: .expense,
            date: Date(timeIntervalSince1970: 1_780_000_000), accountId: UUID(),
            categoryId: nil, comment: "Orphaned legacy operation", needsReview: false, recurringRuleId: nil
        ))
        let date = Date(timeIntervalSince1970: 1_780_000_000)
        let before = try await store.makeBackupArchive(createdAt: date)

        do {
            try await store.restoreSafely(from: BackupArchive(createdAt: date), createdAt: date) { _ in
                XCTFail("An invalid current snapshot must not be saved as the safety copy")
            }
            XCTFail("Replacement must stop when the current snapshot is damaged")
        } catch {
            XCTAssertEqual(error as? BackupArchiveError, .damaged)
        }
        let after = try await store.makeBackupArchive(createdAt: date)
        XCTAssertEqual(after, before)
    }

    func testNativeImportKeepsAccountIDsWhenNamesAreIdentical() async throws {
        let store = try makeStore()
        try await store.seedIfNeeded()
        let first = nativeWallet(order: 0)
        let second = nativeWallet(order: 1)
        var transfer = nativeRow(wallet: first)
        transfer.kind = .transfer(toAccountId: second.id)
        transfer.destinationWalletId = second.id
        transfer.destinationWalletName = second.name
        let rows = [nativeRow(wallet: first), nativeRow(wallet: second), transfer]
        let parsed = nativePlan(wallets: [first, second], rows: rows)

        let resolved = try await store.resolve(plan: parsed)
        XCTAssertEqual(resolved.rows.map(\.walletId), rows.map(\.walletId))
        let result = try await store.apply(plan: resolved)
        XCTAssertEqual(result.imported, 3)

        let stored = try await store.recent(limit: 10)
        for row in rows {
            let transaction = try XCTUnwrap(stored.first { $0.id == row.sourceId })
            XCTAssertEqual(transaction.accountId, row.walletId)
        }
        let restoredTransfer = try XCTUnwrap(stored.first { $0.id == transfer.sourceId })
        XCTAssertEqual(restoredTransfer.kind, .transfer(toAccountId: second.id))
        let balances = try await store.balancesByAccount()
        XCTAssertEqual(balances[first.id], -200)
        XCTAssertEqual(balances[second.id], 0)
    }

    func testNativeImportKeepsCategoryIDsAndTheirTreeWhenNamesMatchSeeds() async throws {
        let store = try makeStore()
        try await store.seedIfNeeded()
        let wallet = nativeWallet()
        let name = try XCTUnwrap(CategorySeed.categories.first { $0.id == CategorySeed.ID.food }).name
        let root = ImportedCategory(
            id: UUID(), name: name, icon: "tag.fill", colorHex: 0x123456,
            parentId: nil, kind: .expense, imageData: nil
        )
        let child = ImportedCategory(
            id: UUID(), name: "Imported child", icon: "tag.fill", colorHex: 0x123456,
            parentId: root.id, kind: .expense, imageData: nil
        )
        let rows = [
            nativeRow(wallet: wallet, categoryId: root.id, categoryName: root.name),
            nativeRow(wallet: wallet, categoryId: child.id, categoryName: child.name),
        ]
        let resolved = try await store.resolve(plan: nativePlan(
            wallets: [wallet], rows: rows, categories: [root, child]
        ))
        XCTAssertEqual(resolved.rows.map(\.categoryId), [root.id, child.id])
        _ = try await store.apply(plan: resolved)

        let stored = try await store.recent(limit: 10)
        let rootTransaction = try XCTUnwrap(stored.first { $0.id == rows[0].sourceId })
        XCTAssertEqual(rootTransaction.categoryId, root.id)
        let childTransaction = try XCTUnwrap(stored.first { $0.id == rows[1].sourceId })
        XCTAssertEqual(childTransaction.categoryId, root.id)
        XCTAssertEqual(childTransaction.subcategoryId, child.id)
    }

    func testNativeReimportIntoAnotherWorkspaceUsesStableRemappedIDs() async throws {
        let store = try makeStore()
        try await store.seedIfNeeded()
        let businessId = UUID()
        try await store.save(Workspace(id: businessId, name: "Business", icon: "briefcase.fill", sortOrder: 1))
        let wallet = nativeWallet()
        let category = ImportedCategory(
            id: UUID(), name: "Native category", icon: "tag.fill", colorHex: 0x123456,
            parentId: nil, kind: .expense, imageData: nil
        )
        let row = nativeRow(wallet: wallet, categoryId: category.id, categoryName: category.name)
        var parsed = nativePlan(wallets: [wallet], rows: [row], categories: [category])
        parsed.recurringRules = [ImportedRecurringRule(
            id: UUID(), name: "Native recurring", money: Money(amountMinor: 100, currency: .pln),
            kind: .expense, walletId: wallet.id, categoryId: category.id, comment: "",
            monthlyDay: 10, nextFireDate: row.date
        )]
        parsed.newRecurringRules = 1
        _ = try await store.apply(plan: try await store.resolve(plan: parsed))

        let preview = try await store.resolve(plan: parsed, workspaceId: businessId)
        let repeatedPreview = try await store.resolve(plan: parsed, workspaceId: businessId)
        XCTAssertEqual(preview.wallets.map(\.id), repeatedPreview.wallets.map(\.id))
        XCTAssertEqual(preview.categories.map(\.id), repeatedPreview.categories.map(\.id))
        XCTAssertEqual(preview.rows.map(\.sourceId), repeatedPreview.rows.map(\.sourceId))
        XCTAssertEqual(preview.recurringRules.map(\.id), repeatedPreview.recurringRules.map(\.id))
        let first = try await store.apply(plan: preview, workspaceId: businessId)
        XCTAssertEqual(first.imported, 1)

        let again = try await store.resolve(plan: parsed, workspaceId: businessId)
        XCTAssertFalse(again.hasChanges)
        XCTAssertEqual(again.duplicateCount, 1)
        let second = try await store.apply(plan: again, workspaceId: businessId)
        XCTAssertEqual(second.imported, 0)
        XCTAssertEqual(second.createdWallets, 0)
        XCTAssertEqual(second.createdCategories, 0)
        XCTAssertEqual(second.createdRecurringRules, 0)
        let accounts: [Account] = try await store.all(workspaceId: businessId)
        XCTAssertEqual(accounts.count, 1)
    }

    func testImportRejectsCurrencyPrecisionMismatchInPreviewAndDirectApply() async throws {
        let store = try makeStore()
        try await store.seedIfNeeded()
        let wallet = nativeWallet(name: "Card")
        try await store.save(Account(
            id: wallet.id, name: wallet.name, iconAsset: "creditcard.fill", currency: .pln,
            initialBalance: .zero(.pln), sortOrder: 1
        ))
        var row = nativeRow(wallet: wallet)
        row.money = Money(amountMinor: 10, currency: Currency(code: "PLN", minorUnitExponent: 0))
        let parsed = nativePlan(wallets: [], rows: [row])

        let resolved = try await store.resolve(plan: parsed)
        XCTAssertTrue(resolved.rows.isEmpty)
        XCTAssertEqual(resolved.problems.count, 1)
        let result = try await store.apply(plan: parsed)
        XCTAssertEqual(result.imported, 0)
        XCTAssertEqual(result.notImported, 1)
        let stored = try await store.recent(limit: 10)
        XCTAssertTrue(stored.isEmpty)
        let balances = try await store.balancesByAccount()
        XCTAssertEqual(balances[wallet.id], 0)
    }

    func testImportRejectsRecurringRuleCurrencyMismatchBeforeSavingIt() async throws {
        let store = try makeStore()
        try await store.seedIfNeeded()
        let wallet = nativeWallet(name: "Card")
        try await store.save(Account(
            id: wallet.id, name: wallet.name, iconAsset: "creditcard.fill", currency: .pln,
            initialBalance: .zero(.pln), sortOrder: 1
        ))
        var parsed = nativePlan(wallets: [], rows: [])
        parsed.recurringRules = [ImportedRecurringRule(
            id: UUID(), name: "Wrong currency", money: Money(amountMinor: 100, currency: .usd),
            kind: .expense, walletId: wallet.id, categoryId: nil, comment: "",
            monthlyDay: 10, nextFireDate: Date(timeIntervalSince1970: 1_780_000_000)
        )]
        parsed.newRecurringRules = 1

        let resolved = try await store.resolve(plan: parsed)
        XCTAssertTrue(resolved.recurringRules.isEmpty)
        XCTAssertEqual(resolved.problems.count, 1)
        XCTAssertFalse(resolved.hasChanges)
        let result = try await store.apply(plan: parsed)
        XCTAssertEqual(result.createdRecurringRules, 0)
        XCTAssertEqual(result.notImported, 1)
        let rules: [RecurringRule] = try await store.all()
        XCTAssertTrue(rules.isEmpty)
    }

    func testDirectApplyDoesNotCreateAccountForRejectedTransfer() async throws {
        let store = try makeStore()
        try await store.seedIfNeeded()
        let destination = Account(
            id: UUID(), name: "Dollar card", iconAsset: "creditcard.fill", currency: .usd,
            initialBalance: .zero(.usd), sortOrder: 1
        )
        try await store.save(destination)
        let before: [Account] = try await store.all()
        let parsed = try plan(
            "2026-06-18,transfer,10,PLN,New source,,Rejected transfer,,fixture-user,Dollar card,10,2026-06-18 10:00"
        )

        let result = try await store.apply(plan: parsed)
        XCTAssertEqual(result.imported, 0)
        XCTAssertEqual(result.createdWallets, 0)
        XCTAssertEqual(result.notImported, 1)
        let after: [Account] = try await store.all()
        XCTAssertEqual(Set(after.map(\.id)), Set(before.map(\.id)))
    }

    func testNativeDuplicateCategoryAssignmentUsesIDInsteadOfName() async throws {
        let store = try makeStore()
        try await store.seedIfNeeded()
        let wallet = nativeWallet()
        let seedName = try XCTUnwrap(CategorySeed.categories.first { $0.id == CategorySeed.ID.food }).name
        let category = ImportedCategory(
            id: UUID(), name: seedName, icon: "tag.fill", colorHex: 0x123456,
            parentId: nil, kind: .expense, imageData: nil
        )
        let original = nativeRow(wallet: wallet)
        _ = try await store.apply(plan: nativePlan(wallets: [wallet], rows: [original], categories: [category]))
        var categorized = original
        categorized.categoryId = category.id
        categorized.categoryName = nil
        let parsed = nativePlan(wallets: [wallet], rows: [categorized], categories: [category])

        let resolved = try await store.resolve(plan: parsed)
        XCTAssertEqual(resolved.categoryAssignmentCount, 1)
        let result = try await store.apply(plan: resolved)
        XCTAssertEqual(result.imported, 0)
        XCTAssertEqual(result.categorizedOperations, 1)
        let rows = try await store.recent(limit: 10)
        XCTAssertEqual(rows.first?.categoryId, category.id)
    }

    func testImportCreatesWalletsCategoriesAndTransactions() async throws {
        let store = try makeStore()
        try await store.seedIfNeeded()

        let result = try await store.apply(plan: try plan(
            "2026-06-18,income,5000,PLN,Primary Account,Salary,,,fixture-user,,,2026-06-28 16:40",
            "2026-06-18,expense,18.50,PLN,Primary Account,Zabka,,,fixture-user,,,2026-06-28 16:40",
            "2026-07-15,income,9400,PLN,Zloty cash,Salary,,,fixture-user,,,2026-07-15 13:23"
        ))

        XCTAssertEqual(result.imported, 3)
        XCTAssertEqual(result.createdWallets, 2, "Primary Account and Zloty cash")
        XCTAssertEqual(result.createdCategories, 1, "Salary is already seeded; only Zabka is created")

        let accounts: [Account] = try await store.all()
        XCTAssertEqual(Set(accounts.map(\.name)), ["Primary Account", "Zloty cash"],
                       "the untouched seeded Cash gives way to the imported accounts")
        XCTAssertEqual(accounts.filter(\.isMain).map(\.name), ["Primary Account"])

        let transactions = try await store.recent(limit: 10)
        XCTAssertEqual(transactions.count, 3)
    }

    func testReimportSkipsDuplicates() async throws {
        let store = try makeStore()
        try await store.seedIfNeeded()
        let lines = [
            "2026-06-18,expense,18.50,PLN,Primary Account,Zabka,,,fixture-user,,,2026-06-28 16:40",
            "2026-06-19,expense,42.10,PLN,Primary Account,Biedronka,,,fixture-user,,,2026-06-28 16:40",
        ]
        let csv = ([header] + lines).joined(separator: "\n")

        let first = try await store.apply(plan: try TransactionImporter.parse(csv: csv))
        XCTAssertEqual(first.imported, 2)

        let second = try await store.apply(plan: try TransactionImporter.parse(csv: csv))
        XCTAssertEqual(second.imported, 0, "re-importing the same file adds nothing")
        XCTAssertEqual(second.skippedDuplicates, 2)

        let transactions = try await store.recent(limit: 20)
        XCTAssertEqual(transactions.count, 2, "no duplicates in the database")
    }

    func testReimportReconcilesPreviouslyWrongAccountBalance() async throws {
        let store = try makeStore()
        let primaryAccount = Account(
            id: UUID(), name: "Primary Account", iconAsset: "creditcard.fill", currency: .pln,
            initialBalance: Money(amountMinor: 1_234_500, currency: .pln), sortOrder: 0
        )
        try await store.save(primaryAccount)

        let csv = """
        #Currency;
        PLN;
        #Opening balance;1 000,00 PLN;
        #Posting date;#Operation description;#Title;#Amount;#Balance after operation;
        2026-04-01;PURCHASE;Shop;-100,00;900,00;
        2026-04-02;RETURN;Refund;50,00;950,00;
        ;;;#Closing balance;950,00 PLN;
        """
        let parsed = try TransactionImporter.parse(
            csv: csv,
            defaults: ImportDefaults(walletName: "Primary Account", currency: .pln)
        )

        try await store.apply(plan: parsed)
        let wrongBalances = try await store.balancesByAccount()
        XCTAssertEqual(wrongBalances[primaryAccount.id], 1_229_500)

        let resolved = try await store.resolve(plan: parsed)
        XCTAssertEqual(resolved.duplicateCount, 2)
        XCTAssertEqual(resolved.statementBalanceAccountName, "Primary Account")
        XCTAssertTrue(resolved.hasChanges, "balance reconciliation is available even with no new transactions")

        let result = try await store.apply(plan: resolved)
        XCTAssertEqual(result.imported, 0)
        XCTAssertEqual(result.skippedDuplicates, 2)
        XCTAssertTrue(result.reconciledAccountBalance)
        let correctedBalances = try await store.balancesByAccount()
        XCTAssertEqual(correctedBalances[primaryAccount.id], 95_000)
    }

    func testReimportRepairsLegacyMalformedQuotedMerchantWithoutAddingDuplicate() async throws {
        let store = try makeStore()
        let primaryAccount = Account(
            id: UUID(), name: "Primary Account", iconAsset: "creditcard.fill", currency: .pln,
            initialBalance: Money(amountMinor: 0, currency: .pln), sortOrder: 0
        )
        try await store.save(primaryAccount)

        let legacyId = UUID()
        try await store.save(Transaction(
            id: legacyId,
            money: Money(amountMinor: 200_000, currency: .pln),
            kind: .income,
            date: try XCTUnwrap(TransactionImporter.parseDate("2026-01-15")),
            accountId: primaryAccount.id,
            categoryId: Category.uncategorizedId,
            comment: "Supermarket \"Example\";\"CARD PAYMENT",
            needsReview: false,
            recurringRuleId: nil,
            importKey: "2026-01-15||2 000,00|Primary Account||Supermarket \"Example\";\"CARD PAYMENT|"
        ))

        let csv = """
        #Currency;
        PLN;
        #Opening balance;2 012,50 PLN;
        #Posting date;#Operation date;#Operation description;#Title;#Counterparty;#Counterparty account;#Amount;#Balance after operation;
        2026-01-15;2026-01-15;OWN TRANSFER;"Supermarket "Example"";"CARD PAYMENT  ";'';-12,50;2 000,00;
        ;;;;;;#Closing balance;2 000,00 PLN;
        """
        let parsed = try TransactionImporter.parse(
            csv: csv,
            defaults: ImportDefaults(walletName: "Primary Account", currency: .pln)
        )
        let resolved = try await store.resolve(plan: parsed)
        XCTAssertEqual(resolved.duplicateCount, 0)
        XCTAssertEqual(resolved.statementBalanceAccountName, "Primary Account")

        let result = try await store.apply(plan: resolved)
        XCTAssertEqual(result.imported, 1)
        XCTAssertTrue(result.reconciledAccountBalance)

        let transactions = try await store.recent(limit: 10)
        XCTAssertEqual(transactions.count, 1, "a corrupted record is repaired, not duplicated")
        let repaired = try XCTUnwrap(transactions.first)
        XCTAssertEqual(repaired.id, legacyId)
        XCTAssertEqual(repaired.money.amountMinor, 1_250)
        XCTAssertEqual(repaired.kind, .expense)
        XCTAssertEqual(repaired.comment, "Supermarket \"Example\"")

        let balances = try await store.balancesByAccount()
        XCTAssertEqual(balances[primaryAccount.id], 200_000)

        let day = try XCTUnwrap(TransactionImporter.parseDate("2026-01-15"))
        let summaries = try await store.summaries(
            in: Calendar.current.startOfDay(for: day)...day.addingTimeInterval(86_400)
        )
        XCTAssertEqual(summaries.count, 1)
        XCTAssertEqual(summaries[0].incomeMinor, 0)
        XCTAssertEqual(summaries[0].expenseMinor, 1_250)
    }

    func testReimportAfterChangingSelectedAccountKeepsOriginalStatementAccount() async throws {
        let store = try makeStore()
        try await store.seedIfNeeded()
        let csv = """
        #Currency;
        PLN;
        #Opening balance;1 000,00 PLN;
        #Posting date;#Amount;
        2026-04-01;-100,00;
        ;;#Closing balance;900,00 PLN;
        """

        let primaryAccountPlan = try TransactionImporter.parse(
            csv: csv,
            defaults: ImportDefaults(walletName: "Primary Account", currency: .pln)
        )
        try await store.apply(plan: try await store.resolve(plan: primaryAccountPlan))

        let cashPlan = try TransactionImporter.parse(
            csv: csv,
            defaults: ImportDefaults(walletName: "Cash", currency: .pln)
        )
        let resolved = try await store.resolve(plan: cashPlan)
        XCTAssertEqual(resolved.duplicateCount, 1)
        XCTAssertEqual(resolved.rows.first?.walletName, "Primary Account")
        XCTAssertTrue(resolved.newWallets.isEmpty)

        let result = try await store.apply(plan: resolved)
        XCTAssertEqual(result.imported, 0)
        XCTAssertEqual(result.skippedDuplicates, 1)
        let transactions = try await store.recent(limit: 10)
        XCTAssertEqual(transactions.count, 1)
    }

    func testStatementReconcilesClosingBalanceWhileKeepingManualOperations() async throws {
        let store = try makeStore()
        let primaryAccount = Account(
            id: UUID(), name: "Primary Account", iconAsset: "creditcard.fill", currency: .pln,
            initialBalance: Money(amountMinor: 10_000, currency: .pln), sortOrder: 0
        )
        try await store.save(primaryAccount)
        try await store.save(Transaction(
            id: UUID(), money: Money(amountMinor: 500, currency: .pln), kind: .expense,
            date: TransactionImporter.parseDate("2026-03-01")!, accountId: primaryAccount.id,
            categoryId: Category.uncategorizedId, comment: "Manual", needsReview: false,
            recurringRuleId: nil
        ))

        let csv = """
        #Currency;
        PLN;
        #Opening balance;1 000,00 PLN;
        #Posting date;#Amount;
        2026-04-01;-100,00;
        ;;#Closing balance;900,00 PLN;
        """
        let parsed = try TransactionImporter.parse(
            csv: csv,
            defaults: ImportDefaults(walletName: "Primary Account", currency: .pln)
        )
        let resolved = try await store.resolve(plan: parsed)
        XCTAssertEqual(resolved.statementBalanceAccountName, "Primary Account")

        let result = try await store.apply(plan: resolved)
        XCTAssertTrue(result.reconciledAccountBalance)
        let balances = try await store.balancesByAccount()
        XCTAssertEqual(balances[primaryAccount.id], 90_000)
        let transactions = try await store.recent(limit: 10)
        XCTAssertEqual(transactions.count, 2)
    }

    func testImportUpdatesDailySummaries() async throws {
        let store = try makeStore()
        try await store.seedIfNeeded()

        try await store.apply(plan: try plan(
            "2026-06-18,expense,18.50,PLN,Primary Account,Zabka,,,fixture-user,,,2026-06-28 16:40",
            "2026-06-18,expense,42.10,PLN,Primary Account,Biedronka,,,fixture-user,,,2026-06-28 16:41",
            "2026-06-18,income,100,PLN,Primary Account,Salary,,,fixture-user,,,2026-06-28 16:42"
        ))

        let day = TransactionImporter.parseDate("2026-06-18")!
        let range = Calendar.current.startOfDay(for: day)...day.addingTimeInterval(86_400)
        let summaries = try await store.summaries(in: range)
        XCTAssertEqual(summaries.count, 1)
        XCTAssertEqual(summaries[0].expenseMinor, 6_060, "18.50 + 42.10")
        XCTAssertEqual(summaries[0].incomeMinor, 10_000)
    }

    func testImportReusesExistingAccountByNameCaseInsensitively() async throws {
        let store = try makeStore()
        let existing = Account(
            id: UUID(), name: "Primary Account", iconAsset: "creditcard.fill", currency: .pln,
            initialBalance: Money(amountMinor: 0, currency: .pln), sortOrder: 0
        )
        try await store.save(existing)

        let result = try await store.apply(plan: try plan(
            "2026-06-18,expense,10,PLN,primary account,Zabka,,,fixture-user,,,2026-06-28 16:40"
        ))
        XCTAssertEqual(result.createdWallets, 0, "account-name casing does not create a new account")

        let transactions = try await store.recent(limit: 5)
        XCTAssertEqual(transactions[0].accountId, existing.id)
    }

    func testEmptyCategoryUsesStableKeywordTaxonomy() async throws {
        let store = try makeStore()
        try await store.seedIfNeeded()

        try await store.apply(plan: try plan(
            "2026-07-18,expense,42,PLN,Primary Account,,Pizza,,fixture-user,,,2026-07-18 12:06"
        ))
        let transactions = try await store.recent(limit: 5)
        XCTAssertEqual(transactions[0].categoryId, CategorySeed.ID.food)
        XCTAssertEqual(transactions[0].subcategoryId, CategorySeed.ID.restaurants)
        XCTAssertEqual(transactions[0].categorizationSource, .keyword)
    }

    func testReimportCategorizesExistingUncategorizedOperationWithoutDuplicatingIt() async throws {
        let store = try makeStore()
        try await store.seedIfNeeded()
        let categorizedPlan = try plan(
            "2026-07-18,expense,42,PLN,Primary Account,,MCDONALDS 100 /WARSZAWA,,fixture-user,,,2026-07-18 12:06"
        )

        var legacyPlan = categorizedPlan
        legacyPlan.rows = legacyPlan.rows.map { row in
            var updated = row
            updated.categoryName = nil
            updated.suggestedCategoryParentName = nil
            return updated
        }
        legacyPlan.newCategories = []
        try await store.apply(plan: legacyPlan)

        let resolved = try await store.resolve(plan: categorizedPlan)
        XCTAssertEqual(resolved.duplicateCount, 1)
        XCTAssertEqual(resolved.categoryAssignmentCount, 1)
        XCTAssertTrue(resolved.hasChanges)

        let result = try await store.apply(plan: resolved)
        XCTAssertEqual(result.imported, 0)
        XCTAssertEqual(result.skippedDuplicates, 1)
        XCTAssertEqual(result.categorizedOperations, 1)

        let transactions = try await store.recent(limit: 10)
        XCTAssertEqual(transactions.count, 1)
        XCTAssertEqual(transactions[0].merchantId, MerchantSeed.ID.mcdonalds)
        XCTAssertEqual(transactions[0].categoryId, CategorySeed.ID.food)
        XCTAssertEqual(transactions[0].subcategoryId, CategorySeed.ID.restaurants)
        XCTAssertEqual(transactions[0].categorizationSource, .merchantDatabase)
    }

    func testResolveReportsWhatWillBeCreated() async throws {
        let store = try makeStore()
        try await store.seedIfNeeded()

        let parsed = try plan(
            "2026-06-18,expense,10,PLN,Cash,Zabka,,,fixture-user,,,2026-06-28 16:40",
            "2026-06-19,expense,20,PLN,Primary Account,Zabka,,,fixture-user,,,2026-06-28 16:41"
        )
        let resolved = try await store.resolve(plan: parsed)
        XCTAssertEqual(resolved.newWallets, ["Primary Account"], "Cash already exists")
        XCTAssertEqual(resolved.newCategories, ["Zabka"])
        XCTAssertEqual(resolved.duplicateCount, 0)

        try await store.apply(plan: resolved)
        let afterImport = try await store.resolve(plan: parsed)
        XCTAssertEqual(afterImport.duplicateCount, 2, "after import both rows are duplicates")
        XCTAssertTrue(afterImport.newWallets.isEmpty)
    }

    func testIdenticalRowsImportTwiceAndReimportAddsNothing() async throws {
        let store = try makeStore()
        try await store.seedIfNeeded()
        let csv = "Date,Amount,Comment\n2026-06-18,-4.50,Coffee\n2026-06-18,-4.50,Coffee\n"

        let first = try await store.apply(
            plan: try await store.resolve(plan: try TransactionImporter.parse(csv: csv))
        )
        XCTAssertEqual(first.imported, 2, "two coffees on one day are two payments")

        let again = try await store.resolve(plan: try TransactionImporter.parse(csv: csv))
        XCTAssertEqual(again.duplicateCount, 2)
        XCTAssertFalse(again.hasChanges)
    }

    func testReimportingOwnExportChangesNothing() async throws {
        let store = try makeStore()
        try await store.seedIfNeeded()
        try await store.save(Transaction(
            id: UUID(), money: Money(amountMinor: 15_000, currency: .pln), kind: .income,
            date: Date(timeIntervalSince1970: 1_780_000_000), accountId: Account.defaultCashId,
            categoryId: Category.uncategorizedId, comment: "Top up", needsReview: false, recurringRuleId: nil
        ))
        let accounts: [Account] = try await store.all()
        let categories: [Rolyn.Category] = try await store.all(workspaceId: nil)
        let export = TransactionExporter.makeCSV(
            transactions: try await store.recent(limit: 10), accounts: accounts, categories: categories
        )

        let resolved = try await store.resolve(plan: try TransactionImporter.parse(csv: export.csv))
        XCTAssertEqual(resolved.duplicateCount, 1)
        XCTAssertEqual(resolved.categoryAssignmentCount, 0, "Uncategorized in the file is not a category to apply")
        XCTAssertFalse(resolved.hasChanges)
    }

    func testRowsInAnotherCurrencyThanTheirAccountAreReportedNotMixed() async throws {
        let store = try makeStore()
        try await store.seedIfNeeded()
        try await store.save(Transaction(
            id: UUID(), money: Money(amountMinor: 1_000, currency: .pln), kind: .expense,
            date: Date(timeIntervalSince1970: 1_780_000_000), accountId: Account.defaultCashId,
            categoryId: Category.uncategorizedId, comment: "", needsReview: false, recurringRuleId: nil
        ))

        let resolved = try await store.resolve(plan: try plan(
            "2026-06-18,expense,10,USD,Cash,,Coffee,,fixture-user,,,2026-06-18 10:00",
            "2026-06-19,expense,20,PLN,Cash,,Lunch,,fixture-user,,,2026-06-19 10:00"
        ))
        XCTAssertEqual(resolved.rows.map(\.comment), ["Lunch"])
        XCTAssertEqual(resolved.problems.map(\.reason), ["USD doesn't match “Cash”, which is in PLN"])

        let result = try await store.apply(plan: resolved)
        XCTAssertEqual(result.imported, 1)
        let balances = try await store.balancesByAccount()
        XCTAssertEqual(balances[Account.defaultCashId], -3_000)
    }

    func testRolynExportComesBackWithItsCategoryTreeAndMerchant() async throws {
        let source = try makeStore()
        try await source.seedIfNeeded()
        var lunch = Transaction(
            id: UUID(), money: Money(amountMinor: 4_250, currency: .pln), kind: .expense,
            date: Date(timeIntervalSince1970: 1_780_000_000), accountId: Account.defaultCashId,
            categoryId: CategorySeed.ID.food, comment: "-5% promo", needsReview: false, recurringRuleId: nil
        )
        lunch.subcategoryId = CategorySeed.ID.groceries
        lunch.originalMerchantName = "LIDL SP Z O O"
        try await source.save(lunch)
        let accounts: [Account] = try await source.all()
        let categories: [Rolyn.Category] = try await source.all(workspaceId: nil)
        let export = TransactionExporter.makeCSV(
            transactions: try await source.recent(limit: 10), accounts: accounts, categories: categories
        )

        let target = try makeStore()
        try await target.seedIfNeeded()
        let result = try await target.apply(
            plan: try await target.resolve(plan: try TransactionImporter.parse(csv: export.csv))
        )
        XCTAssertEqual(result.imported, 1)
        let restoredRows = try await target.recent(limit: 10)
        let restored = try XCTUnwrap(restoredRows.first)
        XCTAssertEqual(restored.id, lunch.id)
        XCTAssertEqual(restored.categoryId, CategorySeed.ID.food)
        XCTAssertEqual(restored.subcategoryId, CategorySeed.ID.groceries)
        XCTAssertEqual(restored.originalMerchantName, "LIDL SP Z O O")
        XCTAssertEqual(restored.comment, "-5% promo", "the export's formula guard comes off again")
    }

    func testTransferMovesMoneyBetweenAccounts() async throws {
        let store = try makeStore()
        try await store.seedIfNeeded()

        try await store.apply(plan: try plan(
            "2026-07-01,income,1000,PLN,Primary Account,Salary,,,fixture-user,,,2026-07-01 09:00",
            "2026-07-01,transfer,300,PLN,Primary Account,,,,fixture-user,Wallet,300,2026-07-01 10:00"
        ))

        let accounts: [Account] = try await store.all()
        let primaryAccount = try XCTUnwrap(accounts.first { $0.name == "Primary Account" })
        let wallet = try XCTUnwrap(accounts.first { $0.name == "Wallet" })
        let balances = try await store.balancesByAccount()
        XCTAssertEqual(balances[primaryAccount.id], 70_000, "1000 income minus 300 transfer")
        XCTAssertEqual(balances[wallet.id], 30_000)
    }

    func testReimportingRolynExportSkipsExistingOperationByID() async throws {
        let store = try makeStore()
        try await store.seedIfNeeded()
        let accounts: [Account] = try await store.all()
        let categories: [Rolyn.Category] = try await store.all()
        let account = try XCTUnwrap(accounts.first)
        let transaction = Transaction(
            id: UUID(),
            money: Money(amountMinor: 4_250, currency: account.currency),
            kind: .expense,
            date: Date(timeIntervalSince1970: 1_700_000_000),
            accountId: account.id,
            categoryId: Category.uncategorizedId,
            comment: "Existing",
            needsReview: true,
            recurringRuleId: nil
        )
        try await store.save(transaction)

        let export = TransactionExporter.makeCSV(
            transactions: [transaction],
            accounts: accounts,
            categories: categories
        )
        let plan = try TransactionImporter.parse(csv: export.csv)
        let resolved = try await store.resolve(plan: plan)
        XCTAssertEqual(resolved.duplicateCount, 1)

        let result = try await store.apply(plan: resolved)
        XCTAssertEqual(result.imported, 0)
        XCTAssertEqual(result.skippedDuplicates, 1)
        let stored = try await store.recent(limit: 10)
        XCTAssertEqual(stored.count, 1)
    }

    func testImportDeduplicationAndCreatedEntitiesAreScopedToWorkspace() async throws {
        let store = try makeStore()
        try await store.seedIfNeeded()
        let businessId = UUID()
        try await store.save(Workspace(
            id: businessId, name: "Business", icon: "briefcase.fill", sortOrder: 1
        ))
        let parsed = try plan(
            "2026-07-01,expense,25,PLN,Shared card,Workspace cafe,,,fixture-user,,,2026-07-01 10:00"
        )

        let personalResult = try await store.apply(
            plan: parsed, workspaceId: Workspace.defaultId
        )
        XCTAssertEqual(personalResult.imported, 1)

        let businessPreview = try await store.resolve(
            plan: parsed, workspaceId: businessId
        )
        XCTAssertEqual(businessPreview.duplicateCount, 0)
        XCTAssertEqual(businessPreview.newWallets, ["Shared card"])
        XCTAssertEqual(businessPreview.newCategories, ["Workspace cafe"])

        let businessResult = try await store.apply(
            plan: businessPreview, workspaceId: businessId
        )
        XCTAssertEqual(businessResult.imported, 1)
        XCTAssertEqual(businessResult.createdWallets, 1)
        XCTAssertEqual(businessResult.createdCategories, 1)

        let personalAccounts: [Account] = try await store.all(
            workspaceId: Workspace.defaultId
        )
        let businessAccounts: [Account] = try await store.all(workspaceId: businessId)
        let personalCard = try XCTUnwrap(personalAccounts.first { $0.name == "Shared card" })
        let businessCard = try XCTUnwrap(businessAccounts.first { $0.name == "Shared card" })
        XCTAssertNotEqual(personalCard.id, businessCard.id)
        let personalTransactions = try await store.recent(
            limit: 10, accountIds: [personalCard.id]
        )
        let businessTransactions = try await store.recent(
            limit: 10, accountIds: [businessCard.id]
        )
        XCTAssertEqual(personalTransactions.count, 1)
        XCTAssertEqual(businessTransactions.count, 1)

        let categories: [Rolyn.Category] = try await store.all(workspaceId: nil)
        XCTAssertEqual(
            Set(categories.filter { $0.name == "Workspace cafe" }.compactMap(\.workspaceId)),
            [Workspace.defaultId, businessId]
        )
    }

    private func tapExpense(
        in store: RolynStore, wallet: String = "Cash", amountMinor: Int = 990, on date: Date,
        originalMerchant: String? = "ZABKA Z1234", comment: String = "ZABKA Z1234", importKey: String? = nil,
        categoryId: UUID = CategorySeed.ID.food
    ) async throws -> Transaction {
        let accounts = try await (store as AccountStore).all(workspaceId: nil)
        let account = try XCTUnwrap(accounts.first { $0.name == wallet })
        let transaction = Transaction(
            id: UUID(), money: Money(amountMinor: amountMinor, currency: .pln), kind: .expense, date: date,
            accountId: account.id, categoryId: categoryId, originalMerchantName: originalMerchant,
            comment: comment, needsReview: false, recurringRuleId: nil, importKey: importKey
        )
        try await store.save(transaction)
        return transaction
    }

    private func statementRow(_ merchant: String, amount: String = "9.90", wallet: String = "Cash",
                              date: String = "2026-06-18") throws -> ImportPlan {
        try plan("\(date),expense,\(amount),PLN,\(wallet),Food,\(merchant),,fixture-user,,,2026-06-28 16:40")
    }

    func testCapturedTapExpenseIsMatchedNotImportedTwiceAndKeepsItsRecord() async throws {
        let store = try makeStore()
        try await store.seedIfNeeded()
        let parsed = try statementRow("ZABKA Warszawa")
        let date = try XCTUnwrap(parsed.rows.first?.date)
        let captured = try await tapExpense(in: store, on: date)

        let preview = try await store.resolve(plan: parsed)
        XCTAssertEqual(preview.duplicateCount, 1)
        XCTAssertFalse(preview.hasChanges, "the captured payment is already in the ledger")

        let result = try await store.apply(plan: preview)
        XCTAssertEqual(result.imported, 0)
        XCTAssertEqual(result.skippedDuplicates, 1)

        let transactions = try await store.recent(limit: 20)
        XCTAssertEqual(transactions.count, 1, "no second expense for the statement row")
        let kept = try XCTUnwrap(transactions.first)
        XCTAssertEqual(kept.id, captured.id)
        XCTAssertEqual(kept.categoryId, CategorySeed.ID.food, "the captured category is kept")
        XCTAssertEqual(kept.comment, "ZABKA Z1234")
        XCTAssertEqual(kept.date, captured.date)
        XCTAssertNotNil(kept.importKey, "the matched record receives the row's import key")

        let again = try await store.apply(plan: try await store.resolve(plan: parsed))
        XCTAssertEqual(again.imported, 0)
        XCTAssertEqual(again.skippedDuplicates, 1)
        let afterAgain = try await store.recent(limit: 20)
        XCTAssertEqual(afterAgain.count, 1)
    }

    func testCapturedExpenseMatchesOnlyWithinTheRulesOfTheSpec() async throws {
        struct Case {
            let name: String
            let wallet: String
            let amountMinor: Int
            let capturedDay: Int
            let originalMerchant: String?
            let importKey: String?
            let rowMerchant: String
            let rowWallet: String
            let shouldMatch: Bool
        }
        let cases = [
            Case(name: "same payment", wallet: "Cash", amountMinor: 990, capturedDay: 0,
                 originalMerchant: "ZABKA Z1234", importKey: nil, rowMerchant: "ZABKA Warszawa", rowWallet: "Cash", shouldMatch: true),
            Case(name: "three days apart", wallet: "Cash", amountMinor: 990, capturedDay: 3,
                 originalMerchant: "ZABKA Z1234", importKey: nil, rowMerchant: "Zabka", rowWallet: "Cash", shouldMatch: true),
            Case(name: "four days apart", wallet: "Cash", amountMinor: 990, capturedDay: 4,
                 originalMerchant: "ZABKA Z1234", importKey: nil, rowMerchant: "Zabka", rowWallet: "Cash", shouldMatch: false),
            Case(name: "other amount", wallet: "Cash", amountMinor: 1391, capturedDay: 0,
                 originalMerchant: "ZABKA Z1234", importKey: nil, rowMerchant: "Zabka", rowWallet: "Cash", shouldMatch: false),
            Case(name: "other account", wallet: "Cash", amountMinor: 990, capturedDay: 0,
                 originalMerchant: "ZABKA Z1234", importKey: nil, rowMerchant: "Zabka", rowWallet: "Primary Account", shouldMatch: false),
            Case(name: "other merchant", wallet: "Cash", amountMinor: 990, capturedDay: 0,
                 originalMerchant: "ZABKA Z1234", importKey: nil, rowMerchant: "Biedronka", rowWallet: "Cash", shouldMatch: false),
            Case(name: "hand-entered record", wallet: "Cash", amountMinor: 990, capturedDay: 0,
                 originalMerchant: nil, importKey: nil, rowMerchant: "Zabka", rowWallet: "Cash", shouldMatch: false),
            Case(name: "record already imported", wallet: "Cash", amountMinor: 990, capturedDay: 0,
                 originalMerchant: "ZABKA Z1234", importKey: "other-import", rowMerchant: "Zabka", rowWallet: "Cash", shouldMatch: false),
        ]
        for testCase in cases {
            let store = try makeStore()
            try await store.seedIfNeeded()
            let parsed = try statementRow(testCase.rowMerchant, wallet: testCase.rowWallet)
            let date = try XCTUnwrap(parsed.rows.first?.date)
            let capturedDate = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: testCase.capturedDay, to: date))
            _ = try await tapExpense(
                in: store, wallet: "Cash", amountMinor: testCase.amountMinor, on: capturedDate,
                originalMerchant: testCase.originalMerchant, comment: "ZABKA Z1234", importKey: testCase.importKey
            )
            let result = try await store.apply(plan: try await store.resolve(plan: parsed))
            if testCase.shouldMatch {
                XCTAssertEqual(result.skippedDuplicates, 1, testCase.name)
                XCTAssertEqual(result.imported, 0, testCase.name)
            } else {
                XCTAssertEqual(result.imported, 1, testCase.name)
                XCTAssertEqual(result.skippedDuplicates, 0, testCase.name)
            }
        }
    }

    func testNearestCapturedRecordWinsAndOneRecordMatchesOneRow() async throws {
        let store = try makeStore()
        try await store.seedIfNeeded()
        let parsed = try statementRow("Zabka Warszawa")
        let date = try XCTUnwrap(parsed.rows.first?.date)
        let earlier = try await tapExpense(
            in: store, on: try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -2, to: date)),
            originalMerchant: "ZABKA Earlier", comment: "ZABKA Earlier"
        )
        let nearer = try await tapExpense(
            in: store, on: try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: date)),
            originalMerchant: "ZABKA Nearer", comment: "ZABKA Nearer"
        )

        let result = try await store.apply(plan: try await store.resolve(plan: parsed))
        XCTAssertEqual(result.skippedDuplicates, 1)
        XCTAssertEqual(result.imported, 0)

        let transactions = try await store.recent(limit: 20)
        let matched = try XCTUnwrap(transactions.first { $0.importKey != nil })
        XCTAssertEqual(matched.id, nearer.id, "the nearest captured record wins")
        XCTAssertNil(transactions.first { $0.id == earlier.id }?.importKey)
    }

    func testTwoIdenticalRowsWithOneCapturedRecordImportExactlyOne() async throws {
        let store = try makeStore()
        try await store.seedIfNeeded()
        let line = "2026-06-18,expense,9.90,PLN,Cash,Food,ZABKA Warszawa,,fixture-user,,,2026-06-28 16:40"
        let parsed = try plan(line, line)
        let date = try XCTUnwrap(parsed.rows.first?.date)
        _ = try await tapExpense(in: store, on: date)

        let preview = try await store.resolve(plan: parsed)
        XCTAssertEqual(preview.duplicateCount, 1)

        let result = try await store.apply(plan: preview)
        XCTAssertEqual(result.imported, 1)
        XCTAssertEqual(result.skippedDuplicates, 1)
        let transactions = try await store.recent(limit: 20)
        XCTAssertEqual(transactions.count, 2)
    }
}

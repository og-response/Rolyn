import XCTest
import SwiftData
@testable import Rolyn

final class SyntheticExportImportTests: XCTestCase {

    private static func generateSyntheticCSV() -> String {
        var lines = [
            "Date,Type,Amount,Currency,Wallet,Category,Comment,Tags,Author,Destination wallet,Destination amount,Created at"
        ]
        // 6 income operations
        lines.append("2026-06-01,income,10000,PLN,Primary Account,Salary,,,fixture-user,,,2026-06-01 10:00")
        lines.append("2026-06-15,income,2000,PLN,Primary Account,Freelance,,,fixture-user,,,2026-06-15 10:00")
        lines.append("2026-07-01,income,10000,PLN,Primary Account,Salary,,,fixture-user,,,2026-07-01 10:00")
        lines.append("2026-07-15,income,2000,PLN,Primary Account,Freelance,,,fixture-user,,,2026-07-15 10:00")
        lines.append("2026-07-18,income,500,PLN,Zloty cash,Cashback,,,fixture-user,,,2026-07-18 11:00")
        lines.append("2026-07-20,income,9500,PLN,Zloty cash,Salary,,,fixture-user,,,2026-07-20 12:00")

        // 1 adjustment operation
        lines.append("2026-07-19,adjustment,-800,PLN,Zloty cash,,,,fixture-user,,,2026-07-19 18:16")

        // 4 transfer operations
        lines.append("2026-06-10,transfer,1000,PLN,Primary Account,,,,fixture-user,Zloty cash,1000,2026-06-10 12:00")
        lines.append("2026-06-20,transfer,500,PLN,Primary Account,,,,fixture-user,Savings Account,500,2026-06-20 14:00")
        lines.append("2026-07-05,transfer,2000,PLN,Primary Account,,,,fixture-user,Zloty cash,2000,2026-07-05 09:00")
        lines.append("2026-07-10,transfer,1000,PLN,Primary Account,,,,fixture-user,Savings Account,1000,2026-07-10 16:00")

        // 145 expense operations across various categories
        let merchants = ["Zabka", "Biedronka", "Lidl", "Uber", "Spotify", "Netflix", "Rossmann", "Starbucks", "IKEA"]
        for i in 1...145 {
            let day = (i % 28) + 1
            let month = (i % 2) == 0 ? "06" : "07"
            let dayStr = day < 10 ? "0\(day)" : "\(day)"
            let merchant = merchants[i % merchants.count]
            let amount = String(format: "%.2f", Double((i * 13) % 150 + 5) + 0.99)
            let wallet = (i % 3 == 0) ? "Zloty cash" : (i % 3 == 1 ? "Primary Account" : "Savings Account")
            lines.append("2026-\(month)-\(dayStr),expense,\(amount),PLN,\(wallet),\(merchant),,,fixture-user,,,2026-\(month)-\(dayStr) 15:30")
        }

        return lines.joined(separator: "\n")
    }

    private func makeStore() throws -> RolynStore {
        let container = try DataStack.makeContainer(inMemory: true)
        return RolynStore(modelContainer: container)
    }

    func testParsesEveryRowOfSyntheticExport() throws {
        let csv = Self.generateSyntheticCSV()
        let plan = try TransactionImporter.parse(csv: csv)

        XCTAssertEqual(plan.rows.count, 156, "156 transactions in the synthetic file")
        XCTAssertTrue(plan.problems.isEmpty, "no row should drop out: \(plan.problems)")
        XCTAssertEqual(plan.currencies, ["PLN"])
    }

    func testDetectsWalletsAndCategoriesFromExport() throws {
        let csv = Self.generateSyntheticCSV()
        let plan = try TransactionImporter.parse(csv: csv)

        XCTAssertEqual(Set(plan.newWallets), ["Primary Account", "Zloty cash", "Savings Account"])
        XCTAssertTrue(plan.newCategories.contains("Uber"))
        XCTAssertTrue(plan.newCategories.contains("Zabka"))
        XCTAssertTrue(plan.newCategories.contains("Salary"))
        XCTAssertFalse(plan.newCategories.contains(""), "an empty category must not enter the list")
    }

    func testAdjustmentRowBecomesExpense() throws {
        let csv = Self.generateSyntheticCSV()
        let plan = try TransactionImporter.parse(csv: csv)
        let adjustments = plan.rows.filter { $0.walletName == "Zloty cash" && $0.money.amountMinor == 80_000 }
        XCTAssertEqual(adjustments.count, 1)
        XCTAssertEqual(adjustments[0].kind, .expense, "a negative adjustment is an expense")
    }

    func testImportsExportIntoStore() async throws {
        let store = try makeStore()
        try await store.seedIfNeeded()

        let csv = Self.generateSyntheticCSV()
        let plan = try TransactionImporter.parse(csv: csv)
        let resolved = try await store.resolve(plan: plan)
        let result = try await store.apply(plan: resolved)

        XCTAssertEqual(result.imported, 156)
        XCTAssertEqual(result.skippedDuplicates, 0)
        XCTAssertEqual(result.createdWallets, 3)

        let transactions = try await store.page(limit: 500, offset: 0)
        XCTAssertEqual(transactions.count, 156)

        let incomes = transactions.filter { if case .income = $0.kind { return true } else { return false } }
        XCTAssertEqual(incomes.count, 6)
    }

    func testReimportingExportChangesNothing() async throws {
        let store = try makeStore()
        try await store.seedIfNeeded()
        let csv = Self.generateSyntheticCSV()

        let plan = try await store.resolve(plan: try TransactionImporter.parse(csv: csv))
        _ = try await store.apply(plan: plan)
        let second = try await store.apply(plan: plan)

        XCTAssertEqual(second.imported, 0)
        XCTAssertEqual(second.skippedDuplicates, 156)
        XCTAssertEqual(second.createdWallets, 0)

        let transactions = try await store.page(limit: 500, offset: 0)
        XCTAssertEqual(transactions.count, 156, "no duplicates")
    }

    func testBalancesAfterImport() async throws {
        let store = try makeStore()
        try await store.seedIfNeeded()
        let csv = Self.generateSyntheticCSV()
        let plan = try await store.resolve(plan: try TransactionImporter.parse(csv: csv))
        _ = try await store.apply(plan: plan)

        let accounts: [Account] = try await store.all()
        let balances = try await store.balancesByAccount()

        let transactions = try await store.page(limit: 500, offset: 0)
        // A transfer moves money between two accounts, so it has two legs:
        // -amount on the source and +amount on the destination. Summing only
        // `tx.accountId` misses the incoming leg and undercounts the total.
        let expected = transactions.reduce(0) { total, tx in
            total + accounts.reduce(0) { $0 + SummaryAggregator.balanceEffect(of: tx, on: $1.id) }
        }
        let actual = accounts.reduce(0) { $0 + (balances[$1.id] ?? 0) }
        XCTAssertEqual(actual, expected, "balances match the transactions")
    }
}

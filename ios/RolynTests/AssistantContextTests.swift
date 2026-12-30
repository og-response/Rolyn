import XCTest
@testable import Rolyn

final class AssistantContextTests: XCTestCase {
    private let workspace = Workspace(id: Workspace.defaultId, name: "Personal")
    private let otherWorkspace = Workspace(id: UUID(), name: "Other workspace")

    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = .gmt
        return value
    }

    private func date(_ month: Int, _ day: Int = 1) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: 12))!
    }

    private func range(_ month: Int) -> ClosedRange<Date> {
        let start = calendar.startOfDay(for: date(month))
        return start...calendar.date(byAdding: .second, value: -1, to: calendar.date(byAdding: .month, value: 1, to: start)!)!
    }

    private func account(_ name: String, currency: Currency = .pln, workspaceID: UUID? = nil, included: Bool = true) -> Account {
        Account(id: UUID(), workspaceId: workspaceID ?? workspace.id, name: name, iconAsset: "banknote",
                currency: currency, initialBalance: Money(amountMinor: 10_000, currency: currency),
                sortOrder: 0, includeInBalance: included)
    }

    private func tx(_ amount: Int, account: Account, kind: TransactionKind = .expense, month: Int = 11,
                    category: Rolyn.Category? = nil, subcategory: Rolyn.Category? = nil, merchant: String? = nil) -> Transaction {
        Transaction(id: UUID(), money: Money(amountMinor: amount, currency: account.currency), kind: kind,
                    date: date(month, 10), accountId: account.id, categoryId: category?.id,
                    subcategoryId: subcategory?.id, originalMerchantName: merchant,
                    comment: "PRIVATE LEDGER COMMENT", needsReview: false, recurringRuleId: nil)
    }

    private func input(accounts: [Account], transactions: [Transaction] = [], selected: UUID? = nil) -> AssistantContext.Input {
        .init(workspace: workspace, selectedAccountID: selected, accounts: accounts, transactions: transactions,
              cycles: [range(9), range(10), range(11)], now: date(11, 17), calendar: calendar)
    }

    private func object(_ text: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    private func amount(_ object: Any?) -> String? { (object as? [String: String])?["amount"] }

    func testSelectedAccountCannotReadAnotherAccountOrWorkspace() throws {
        let selected = account("Chosen")
        let sameWorkspace = account("Unselected")
        let foreign = account("Foreign", workspaceID: otherWorkspace.id)
        let context = AssistantContext.build(input(accounts: [selected, sameWorkspace, foreign], transactions: [
            tx(100, account: selected, merchant: "Allowed merchant"),
            tx(9_999, account: sameWorkspace, merchant: "UNSELECTED MERCHANT"),
            tx(8_888, account: foreign, merchant: "FOREIGN MERCHANT"),
        ], selected: selected.id))

        let balances = try object(context.balancesJSON())
        let rows = try XCTUnwrap(balances["accounts"] as? [[String: Any]])
        XCTAssertEqual(rows.map { $0["name"] as? String }, ["Chosen"])
        let spending = context.spendingJSON()
        XCTAssertTrue(spending.contains("Allowed merchant"))
        XCTAssertFalse(spending.contains("UNSELECTED MERCHANT"))
        XCTAssertFalse(spending.contains("FOREIGN MERCHANT"))
        XCTAssertFalse(spending.contains("PRIVATE LEDGER COMMENT"))
        XCTAssertFalse(spending.contains(selected.id.uuidString))
    }

    func testBalancesSeparateCurrenciesAndRespectHiddenAccounts() throws {
        let visible = account("Visible")
        let hidden = account("Hidden", included: false)
        let euros = account("Euro", currency: .eur)
        var data = input(accounts: [visible, hidden, euros])
        data.balances = [visible.id: -5_000, hidden.id: 90_000, euros.id: 3_000]
        let balances = try object(AssistantContext.build(data).balancesJSON())
        let totals = try XCTUnwrap(balances["totalsByCurrency"] as? [[String: String]])
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: totals.map { ($0["currency"]!, $0["amount"]!) }), ["PLN": "-50", "EUR": "30"])

        data.selectedAccountID = hidden.id
        let selected = try object(AssistantContext.build(data).balancesJSON())
        let selectedTotals = try XCTUnwrap(selected["totalsByCurrency"] as? [[String: String]])
        XCTAssertEqual(selectedTotals.first?["amount"], "900")
        XCTAssertEqual((selected["accounts"] as? [[String: Any]])?.first?["includedInTotal"] as? Bool, true)
    }

    func testSpendingUsesReportSemanticsForTransfersSignedExpensesAndRefunds() throws {
        let pln = account("PLN")
        let eur = account("EUR", currency: .eur)
        let transactions = [
            tx(-12_345, account: pln),
            tx(-3_000, account: pln, kind: .income), // Refunds recorded as income stay income.
            tx(70_000, account: pln, kind: .transfer(toAccountId: UUID())),
            tx(4_567, account: eur),
            tx(2_000, account: pln, month: 8), // Outside all three cycles.
        ]
        let output = try object(AssistantContext.build(input(accounts: [pln, eur], transactions: transactions)).spendingJSON())
        let reports = try XCTUnwrap(output["reportsByCurrency"] as? [[String: Any]])
        let zloty = try XCTUnwrap(reports.first { $0["currency"] as? String == "PLN" })
        let euro = try XCTUnwrap(reports.first { $0["currency"] as? String == "EUR" })
        let cycle = try XCTUnwrap((zloty["cycles"] as? [[String: Any]])?.last)
        XCTAssertEqual(amount(cycle["spending"]), "123.45")
        XCTAssertEqual(amount(cycle["income"]), "30")
        XCTAssertEqual(amount(cycle["net"]), "-93.45")
        XCTAssertEqual(cycle["operations"] as? Int, 2)
        XCTAssertEqual(amount((euro["cycles"] as? [[String: Any]])?.last?["spending"]), "45.67")
    }

    func testBudgetsUseCurrentCycleParentCategoryAndExplicitScope() throws {
        let own = account("Selected")
        let excluded = account("Excluded")
        let parent = Rolyn.Category(id: UUID(), name: "Food", icon: "cart", colorHex: 0)
        let child = Rolyn.Category(id: UUID(), name: "Lunch", icon: "fork.knife", colorHex: 0, parentId: parent.id)
        var data = input(accounts: [own, excluded], transactions: [
            tx(2_000, account: own, category: parent, subcategory: child),
            tx(9_000, account: own, month: 10, category: parent),
            tx(8_000, account: excluded, category: parent),
        ], selected: own.id)
        data.categories = [parent, child, parent] // Deduplicate before BudgetEngine's category index.
        data.budgets = [
            Budget(id: UUID(), workspaceId: workspace.id, categoryId: parent.id, limit: Money(amountMinor: 5_000, currency: .pln)),
            Budget(id: UUID(), workspaceId: otherWorkspace.id, categoryId: parent.id, limit: Money(amountMinor: 99_000, currency: .pln)),
        ]
        let output = try object(AssistantContext.build(data).budgetsJSON())
        let rows = try XCTUnwrap(output["budgets"] as? [[String: Any]])
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(amount(rows[0]["workspaceLimit"]), "50")
        XCTAssertEqual(amount(rows[0]["spendingInSelectedAccounts"]), "20")
        XCTAssertEqual(amount(rows[0]["remainingAgainstSelectedSpending"]), "30")
    }

    func testLoanScenarioMatchesCalculatorWithoutChangingSavedLoan() throws {
        let savings = account("Savings")
        let loan = Loan(balance: Money(amountMinor: 120_000, currency: .pln), annualRate: 12,
                        payment: Money(amountMinor: 10_000, currency: .pln), savingsAccountId: savings.id)
        var data = input(accounts: [savings])
        data.loan = loan
        data.balances[savings.id] = 50_000
        let context = AssistantContext.build(data)
        let result = try object(context.loanJSON(extraMonthly: "20", lumpSum: "100", effect: "shortenTerm"))
        let exact = try LoanAdvisor.outlook(for: loan, extraMonthly: 2_000, lumpSum: 10_000, from: data.now, calendar: calendar)
        let scenario = try XCTUnwrap(result["scenario"] as? [String: Any])
        XCTAssertEqual(scenario["months"] as? Int, exact.months)
        XCTAssertEqual(amount(scenario["interest"]), NSDecimalNumber(decimal: Decimal(exact.totalInterest) / 100).stringValue)
        XCTAssertEqual(amount(result["savingsAboveThreePayments"]), "200")
        let unchanged = try object(context.loanJSON())
        XCTAssertEqual(amount(unchanged["extraMonthly"]), "0")
        XCTAssertThrowsError(try context.loanJSON(extraMonthly: "-1"))
        XCTAssertThrowsError(try context.loanJSON(lumpSum: "1201"))
        XCTAssertThrowsError(try context.loanJSON(extraMonthly: "1e100"))
        XCTAssertThrowsError(try context.loanJSON(effect: "makePayment"))
    }

    func testGlobalLoanAndForeignSavingsAreUnavailableInUnlinkedWorkspace() throws {
        let own = account("Personal savings")
        let shared = account("Shared", workspaceID: otherWorkspace.id)
        var data = input(accounts: [shared, own])
        data.workspace = otherWorkspace
        data.loan = Loan(balance: Money(amountMinor: 100_000, currency: .pln), annualRate: 5,
                         payment: Money(amountMinor: 10_000, currency: .pln), savingsAccountId: own.id)
        let output = try object(AssistantContext.build(data).loanJSON())
        XCTAssertEqual(output["available"] as? Bool, false)
        XCTAssertNil(output["balance"])

        data.loan?.savingsAccountId = shared.id
        data.balances[shared.id] = 20_000
        let linked = try object(AssistantContext.build(data).loanJSON())
        XCTAssertEqual(linked["available"] as? Bool, true)
        XCTAssertEqual(amount(linked["linkedSavingsBalance"]), "200")
    }

    func testCurrentSpendingAndBudgetsExcludeFutureOperationsAndOldHistory() throws {
        let own = account("Cash")
        let food = Rolyn.Category(id: UUID(), name: "Food", icon: "cart", colorHex: 0)
        var future = tx(90_000, account: own, category: food, merchant: "FUTURE MERCHANT")
        future.date = date(11, 25)
        var data = input(accounts: [own], transactions: [
            tx(1_000, account: own, category: food), future,
            tx(80_000, account: own, month: 8, category: food, merchant: "OLD MERCHANT"),
        ])
        data.categories = [food]
        data.budgets = [Budget(id: UUID(), workspaceId: workspace.id, categoryId: food.id,
                               limit: Money(amountMinor: 20_000, currency: .pln))]
        let context = AssistantContext.build(data)
        let output = try object(context.spendingJSON())
        let report = try XCTUnwrap((output["reportsByCurrency"] as? [[String: Any]])?.first)
        let current = try XCTUnwrap((report["cycles"] as? [[String: Any]])?.last)
        XCTAssertEqual(amount(current["spending"]), "10")
        XCTAssertEqual(current["complete"] as? Bool, false)
        XCTAssertEqual(current["recordedThrough"] as? String, ISO8601DateFormatter().string(from: data.now))
        XCTAssertFalse(context.spendingJSON().contains("FUTURE MERCHANT"))
        XCTAssertFalse(context.spendingJSON().contains("OLD MERCHANT"))
        let budget = try XCTUnwrap((try object(context.budgetsJSON())["budgets"] as? [[String: Any]])?.first)
        XCTAssertEqual(amount(budget["spendingInSelectedAccounts"]), "10")
    }

    func testIncompletePayoffIsNotPresentedAsFinalAndNegativeSavingsCannotOverflow() throws {
        let savings = account("Savings")
        var data = input(accounts: [savings])
        data.loan = Loan(balance: Money(amountMinor: 1_000_000, currency: .pln), annualRate: 12,
                         payment: Money(amountMinor: 10_001, currency: .pln), savingsAccountId: savings.id)
        data.balances[savings.id] = Int.min
        let result = try object(AssistantContext.build(data).loanJSON())
        let base = try XCTUnwrap(result["base"] as? [String: Any])
        XCTAssertEqual(base["fullyRepaid"] as? Bool, false)
        XCTAssertTrue(base["payoffDate"] is NSNull)
        XCTAssertEqual(result["comparisonComplete"] as? Bool, false)
        XCTAssertTrue(result["interestSaved"] is NSNull)
        XCTAssertTrue(result["monthsSaved"] is NSNull)
        XCTAssertEqual((result["tips"] as? [[String: Any]])?.count, 0)
        XCTAssertEqual(amount(result["savingsAboveThreePayments"]), "0")

        data.loan?.balance.amountMinor = Int.max
        XCTAssertThrowsError(try AssistantContext.build(data).loanJSON())
        data.loan?.balance.amountMinor = 1_000_000
        data.loan?.annualRate = .nan
        XCTAssertThrowsError(try AssistantContext.build(data).loanJSON())
    }

    func testSubscriptionTotalsNeverMixCurrencies() throws {
        let own = account("Cash")
        var data = input(accounts: [own])
        data.subscriptions = [
            Subscription(name: "Monthly", amount: Money(amountMinor: 1_000, currency: .pln), cadence: .monthly, nextChargeDate: date(11, 20), colorHex: 0),
            Subscription(name: "Yearly", amount: Money(amountMinor: 12_000, currency: .eur), cadence: .yearly, nextChargeDate: date(11, 20), colorHex: 0),
        ]
        let output = try object(AssistantContext.build(data).subscriptionsJSON())
        let totals = try XCTUnwrap(output["monthlyTotalsByCurrency"] as? [[String: String]])
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: totals.map { ($0["currency"]!, $0["amount"]!) }), ["PLN": "10", "EUR": "10"])
    }

    func testToolsReturnOnlyTheRequestedSnapshotAndLoanCalculation() async throws {
        #if canImport(FoundationModels)
        if #available(iOS 27, macOS 27, *) {
            let own = account("Cash")
            var data = input(accounts: [own], transactions: [tx(250, account: own)])
            data.loan = Loan(balance: Money(amountMinor: 100_000, currency: .pln), annualRate: 5,
                             payment: Money(amountMinor: 10_000, currency: .pln))
            let context = AssistantContext.build(data)
            var windows: [OlynRequest.HistoryWindow?] = []
            let load: AssistantTools.Loader = { windows.append($0); return context }
            let balanceResult = try await AssistantTools.Balances(load: load).call(arguments: .init())
            XCTAssertEqual(balanceResult, context.balancesJSON())
            XCTAssertFalse(balanceResult.contains("topMerchants"))
            let loanResult = try await AssistantTools.LoanScenario(load: load).call(arguments: .init(extraMonthly: "20", lumpSum: "0", effect: "saved"))
            XCTAssertEqual(loanResult, try context.loanJSON(extraMonthly: "20"))
            _ = try await AssistantTools.Spending(load: load).call(arguments: .init(months: 3))
            _ = try await AssistantTools.Spending(load: load).call(arguments: .init(months: -1))
            XCTAssertEqual(windows, [nil, nil, .recentMonths(3), .all])
            let toolCount = await MainActor.run { AssistantTools.make(load: load).count }
            XCTAssertEqual(toolCount, 8)
            let all = try await AssistantTools.FindOperations(load: load).call(arguments: .init(query: "", months: 0))
            XCTAssertTrue(all.contains(#""matchCount":1"#), all)
            XCTAssertTrue(context.operationsJSON(matching: "no-such-shop").contains(#""matchCount":0"#))
        }
        #endif
    }

    func testChartsUseLedgerValuesOnly() throws {
        let own = account("Cash")
        let food = Rolyn.Category(id: UUID(), name: "Food", icon: "fork.knife", colorHex: 0)
        let coffee = Rolyn.Category(id: UUID(), name: "Coffee", icon: "cup.and.saucer", colorHex: 0)
        var data = input(accounts: [own], transactions: [
            tx(1_000, account: own, month: 9, category: food, subcategory: coffee),
            tx(3_000, account: own, month: 11, category: food, subcategory: coffee),
            tx(50_000, account: own, kind: .income, month: 11),
        ])
        data.categories = [food, coffee]
        let context = AssistantContext.build(data)

        let cycles = try XCTUnwrap(context.chart(.cycles, title: "Cycles", language: .english))
        XCTAssertEqual(cycles.points.filter { $0.series == "Spending" }.map(\.minor), [1_000, 0, 3_000])
        XCTAssertEqual(cycles.points.filter { $0.series == "Income" }.map(\.minor), [0, 0, 50_000])

        let categories = try XCTUnwrap(context.chart(.categories, title: "Where", language: .english))
        XCTAssertEqual(categories.points.map(\.minor), [4_000])
        XCTAssertEqual(categories.style, .ranking)

        let item = try XCTUnwrap(context.chart(.item, title: "Coffee", query: "coffee", language: .english))
        XCTAssertEqual(item.points.map(\.minor).reduce(0, +), 4_000)
        XCTAssertNil(context.chart(.item, title: "None", query: "uber", language: .english))
    }
}

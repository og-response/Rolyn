import XCTest
import SwiftData
@testable import Rolyn

@MainActor
final class AddTransactionSerialEntryTests: XCTestCase {

    private func makeDeps() async throws -> AppDependencies {
        let deps = AppDependencies(inMemory: true)
        try await deps.bootstrap()
        return deps
    }

    private func makeLoadedViewModel() async throws -> AddTransactionViewModel {
        let deps = try await makeDeps()
        let viewModel = AddTransactionViewModel(deps: deps)
        await viewModel.load()
        return viewModel
    }

    private func account(
        _ name: String,
        currency: Currency = .pln,
        initialMinor: Int = 0,
        order: Int
    ) -> Account {
        Account(
            id: UUID(), name: name, iconAsset: "creditcard.fill", currency: currency,
            initialBalance: Money(amountMinor: initialMinor, currency: currency), sortOrder: order
        )
    }

    func testUncategorizedExpenseCanBeSaved() async throws {
        let deps = try await makeDeps()
        let viewModel = AddTransactionViewModel(deps: deps)
        await viewModel.load()

        XCTAssertTrue(
            viewModel.visibleCategories.contains { $0.id == Category.uncategorizedId },
            "Uncategorized must be a real choice on the add screen"
        )
        XCTAssertEqual(viewModel.visibleCategories.first?.id, Category.uncategorizedId)
        XCTAssertEqual(viewModel.selectedCategoryId, Category.uncategorizedId)

        viewModel.engine.inputDigit(4)
        viewModel.engine.inputDigit(2)
        XCTAssertTrue(viewModel.canSave)

        let transaction = try XCTUnwrap(viewModel.makeTransaction())
        XCTAssertEqual(transaction.categoryId, Category.uncategorizedId)
        XCTAssertNil(transaction.subcategoryId)

        try await deps.transactions.save(transaction)
        let stored = try await deps.transactions.recent(limit: 1, accountIds: nil)
        XCTAssertEqual(stored.first?.id, transaction.id)
        XCTAssertEqual(stored.first?.categoryId, Category.uncategorizedId)
    }

    func testRepeatChosenForAnExpenseIsNotKeptForATransfer() async throws {
        let deps = try await makeDeps()
        try await deps.accounts.save(account("Card", order: 1))
        let viewModel = AddTransactionViewModel(deps: deps)
        await viewModel.load()
        viewModel.recurrence = .monthly
        viewModel.kind = .transfer
        viewModel.engine.inputDigit(5)
        let transfer = try XCTUnwrap(viewModel.makeTransaction())
        await viewModel.saveRecurringRuleIfNeeded(for: transfer)
        let afterTransfer = try await deps.recurringRules.all()
        XCTAssertTrue(afterTransfer.isEmpty)

        viewModel.kind = .expense
        let expense = try XCTUnwrap(viewModel.makeTransaction())
        await viewModel.saveRecurringRuleIfNeeded(for: expense)
        let afterExpense = try await deps.recurringRules.all()
        XCTAssertEqual(afterExpense.map(\.kind), [.expense])
    }

    func testSerialEntryIsOffByDefault() async throws {
        let viewModel = try await makeLoadedViewModel()
        XCTAssertFalse(viewModel.keepOpenAfterSave)
        XCTAssertEqual(viewModel.savedCount, 0)
    }

    func testPrepareForNextEntryClearsAmountAndComment() async throws {
        let viewModel = try await makeLoadedViewModel()
        viewModel.engine.inputDigit(1)
        viewModel.engine.inputDigit(2)
        viewModel.comment = "Coffee"
        XCTAssertTrue(viewModel.canSave)

        viewModel.prepareForNextEntry()

        XCTAssertEqual(viewModel.comment, "")
        XCTAssertFalse(viewModel.canSave, "nothing to save until new input")
        XCTAssertNil(viewModel.makeTransaction())
        XCTAssertEqual(viewModel.savedCount, 1)
    }

    func testPrepareForNextEntryKeepsContext() async throws {
        let viewModel = try await makeLoadedViewModel()
        let category = Rolyn.Category(
            id: UUID(), name: "Lunch", icon: "fork.knife", colorHex: 0xFF8800,
            parentId: nil, isSystem: false, kind: .both
        )
        try await viewModel.createCategory(category)

        viewModel.kind = .income
        let date = Date(timeIntervalSince1970: 1_753_000_000)
        viewModel.date = date
        let accountId = viewModel.selectedAccountId
        viewModel.engine.inputDigit(5)

        viewModel.prepareForNextEntry()

        XCTAssertEqual(viewModel.kind, .income)
        XCTAssertEqual(viewModel.date, date)
        XCTAssertEqual(viewModel.selectedAccountId, accountId)
        XCTAssertEqual(viewModel.selectedCategoryId, category.id)
    }

    func testChangingEntryKindHidesIncompatibleCategories() async throws {
        let viewModel = try await makeLoadedViewModel()
        let expense = Rolyn.Category(
            id: UUID(), name: "Food", icon: "fork.knife", colorHex: 0xFFC432,
            parentId: nil, isSystem: false, kind: .expense
        )
        let income = Rolyn.Category(
            id: UUID(), name: "Paycheck", icon: "banknote.fill", colorHex: 0x2FA84C,
            parentId: nil, isSystem: false, kind: .income
        )
        try await viewModel.createCategory(expense)
        try await viewModel.createCategory(income)
        viewModel.selectedCategoryId = expense.id

        viewModel.kind = .income

        XCTAssertEqual(viewModel.selectedCategoryId, Category.uncategorizedId)
        XCTAssertTrue(viewModel.categoriesForCurrentKind.contains(where: { $0.id == income.id }))
        XCTAssertFalse(viewModel.categoriesForCurrentKind.contains(where: { $0.id == expense.id }))
    }

    func testSelectingRootDoesNotReorderCategoryCarousel() async throws {
        let viewModel = try await makeLoadedViewModel()
        let first = Rolyn.Category(
            id: UUID(), name: "First", icon: "1.circle.fill", colorHex: 0xFF8800,
            sortOrder: 800, kind: .expense
        )
        let second = Rolyn.Category(
            id: UUID(), name: "Second", icon: "2.circle.fill", colorHex: 0x00AACC,
            sortOrder: 900, kind: .expense
        )
        try await viewModel.createCategory(second)
        try await viewModel.createCategory(first)
        let orderBeforeSelection = viewModel.visibleCategories.map(\.id)

        viewModel.selectRootCategory(second)

        XCTAssertEqual(viewModel.visibleCategories.map(\.id), orderBeforeSelection)
        XCTAssertLessThan(
            try XCTUnwrap(orderBeforeSelection.firstIndex(of: first.id)),
            try XCTUnwrap(orderBeforeSelection.firstIndex(of: second.id))
        )
    }

    func testScrollingOntoParentSelectsItWithoutOpeningChildren() async throws {
        let viewModel = try await makeLoadedViewModel()
        let root = Rolyn.Category(
            id: UUID(), name: "Groceries", icon: "cart.fill",
            colorHex: 0xFFB830, sortOrder: 800, kind: .expense
        )
        let child = Rolyn.Category(
            id: UUID(), name: "Market", icon: "basket.fill",
            colorHex: 0x49C7A5, parentId: root.id, sortOrder: 0, kind: .expense
        )
        try await viewModel.createCategory(root)
        try await viewModel.createCategory(child)
        viewModel.leaveSubcategoryContext()

        viewModel.focusRootCategory(root)
        XCTAssertEqual(viewModel.selectedCategoryId, root.id)
        XCTAssertFalse(
            viewModel.isShowingSubcategoryContext,
            "scrolling must not open subcategories"
        )

        viewModel.selectRootCategory(root)
        XCTAssertTrue(viewModel.isShowingSubcategoryContext)
        XCTAssertEqual(viewModel.selectedRootSubcategories.map(\.id), [child.id])
    }

    func testAPendingSumShowsItsResultOnEveryKind() async throws {
        let viewModel = try await makeLoadedViewModel()
        let currency = try XCTUnwrap(viewModel.selectedAccount?.currency)
        viewModel.editAmount { $0.inputDigit(5) }
        viewModel.editAmount { $0.apply(.add) }
        viewModel.editAmount { $0.inputDigit(9) }

        for kind in [AddTransactionViewModel.EntryKind.expense, .income, .transfer] {
            viewModel.kind = kind
            XCTAssertEqual(viewModel.amountText, Formatters.money(minor: 1_400, currency: currency))
            XCTAssertNotNil(viewModel.expressionText)
        }
        viewModel.kind = .expense
        XCTAssertEqual(viewModel.savingText, Formatters.money(minor: 1_400, currency: currency))
    }

    func testTheFormIsFilledBeforeItLoadsWhenHomeAlreadyReadTheData() async throws {
        let deps = AppDependencies(inMemory: true)
        try await deps.bootstrap()
        let data = try await deps.transactionEntryData()

        let viewModel = AddTransactionViewModel(deps: deps)

        XCTAssertEqual(viewModel.accounts, data.accounts)
        XCTAssertGreaterThan(viewModel.visibleCategories.count, 1)
        XCTAssertNotNil(viewModel.selectedAccount)
    }

    func testSubcategoryKeepsParentContextAndTransactionHierarchy() async throws {
        let viewModel = try await makeLoadedViewModel()
        let root = Rolyn.Category(
            id: UUID(), name: "Delivery", icon: "takeoutbag.and.cup.and.straw.fill",
            colorHex: 0xFFB830, sortOrder: 800, kind: .expense
        )
        let child = Rolyn.Category(
            id: UUID(), name: "Glovo", icon: "bicycle",
            colorHex: 0x49C7A5, parentId: root.id, sortOrder: 0, kind: .expense
        )
        try await viewModel.createCategory(root)
        try await viewModel.createCategory(child)

        XCTAssertEqual(viewModel.selectedRootCategory?.id, root.id)
        XCTAssertEqual(viewModel.selectedSubcategory?.id, child.id)
        XCTAssertTrue(viewModel.isShowingSubcategoryContext)
        XCTAssertEqual(viewModel.selectedRootSubcategories.map(\.id), [child.id])

        viewModel.beginCreatingCategory(under: root.id)
        let draft = viewModel.makeCategoryDraft(parentId: viewModel.categoryDraftParentId)
        XCTAssertEqual(draft.parentId, root.id)
        XCTAssertEqual(draft.kind, root.kind)
        viewModel.finishCreatingCategory()

        viewModel.engine.inputDigit(5)
        let transaction = try XCTUnwrap(viewModel.makeTransaction())
        XCTAssertEqual(transaction.categoryId, root.id)
        XCTAssertEqual(transaction.subcategoryId, child.id)

        viewModel.leaveSubcategoryContext()
        XCTAssertEqual(viewModel.selectedCategoryId, root.id)
        XCTAssertFalse(viewModel.isShowingSubcategoryContext)

        viewModel.focusRootCategory(root)
        XCTAssertEqual(viewModel.selectedCategoryId, root.id)
        XCTAssertFalse(viewModel.isShowingSubcategoryContext)

        viewModel.selectRootCategory(root)
        XCTAssertTrue(viewModel.isShowingSubcategoryContext)
        XCTAssertEqual(viewModel.categoryContextRoot?.id, root.id)
        XCTAssertEqual(viewModel.selectedRootSubcategories.map(\.id), [child.id])

        viewModel.selectRootWithinSubcategoryContext(root)
        XCTAssertEqual(viewModel.selectedCategoryId, root.id)
        XCTAssertTrue(viewModel.isShowingSubcategoryContext)
    }

    func testSerialEntriesProduceDistinctTransactions() async throws {
        let viewModel = try await makeLoadedViewModel()
        viewModel.engine.inputDigit(7)
        let first = viewModel.makeTransaction()

        viewModel.prepareForNextEntry()
        viewModel.engine.inputDigit(9)
        let second = viewModel.makeTransaction()

        XCTAssertNotNil(first)
        XCTAssertNotNil(second)
        XCTAssertNotEqual(first?.id, second?.id)
        XCTAssertEqual(first?.money.amountMinor, 700)
        XCTAssertEqual(second?.money.amountMinor, 900)
        XCTAssertEqual(viewModel.savedCount, 1)
    }

    func testTransferCreatesOneTransactionAndUpdatesBothBalances() async throws {
        let deps = try await makeDeps()
        let existingAccounts: [Account] = try await deps.accounts.all()
        let cash = try XCTUnwrap(existingAccounts.first)
        let bank = account("Bank", initialMinor: 20_000, order: 1)
        try await deps.accounts.save(bank)

        let viewModel = AddTransactionViewModel(deps: deps)
        await viewModel.load()
        viewModel.selectedAccountId = cash.id
        viewModel.kind = .transfer
        viewModel.selectedDestinationAccountId = bank.id
        viewModel.engine.inputDigit(2)
        viewModel.engine.inputDigit(5)

        XCTAssertTrue(viewModel.canSave)
        let transaction = try XCTUnwrap(viewModel.makeTransaction())
        guard case .transfer(let destinationId) = transaction.kind else {
            return XCTFail("Expected transfer transaction")
        }
        XCTAssertEqual(transaction.accountId, cash.id)
        XCTAssertEqual(destinationId, bank.id)
        XCTAssertNil(transaction.categoryId)
        XCTAssertEqual(transaction.money.amountMinor, 2_500)

        try await deps.transactions.save(transaction)
        let balances = try await deps.transactions.balancesByAccount()
        XCTAssertEqual(balances[cash.id], -2_500)
        XCTAssertEqual(balances[bank.id], 22_500)

        let summaries = try await deps.transactions.summaries(
            in: Calendar.current.startOfDay(for: transaction.date)...transaction.date
        )
        XCTAssertEqual(summaries.first { $0.accountId == cash.id }?.transferMinor, -2_500)
        XCTAssertEqual(summaries.first { $0.accountId == bank.id }?.transferMinor, 2_500)
        XCTAssertTrue(summaries.allSatisfy { $0.incomeMinor == 0 && $0.expenseMinor == 0 })
    }

    func testTransferAccountsCanBeSwapped() async throws {
        let deps = try await makeDeps()
        let existingAccounts: [Account] = try await deps.accounts.all()
        let cash = try XCTUnwrap(existingAccounts.first)
        let bank = account("Bank", order: 1)
        try await deps.accounts.save(bank)

        let viewModel = AddTransactionViewModel(deps: deps)
        await viewModel.load()
        viewModel.selectedAccountId = cash.id
        viewModel.kind = .transfer
        viewModel.selectedDestinationAccountId = bank.id

        viewModel.swapTransferAccounts()

        XCTAssertEqual(viewModel.selectedAccountId, bank.id)
        XCTAssertEqual(viewModel.selectedDestinationAccountId, cash.id)
    }

    func testTransferNeedsASecondAccount() async throws {
        let viewModel = try await makeLoadedViewModel()
        viewModel.kind = .transfer
        viewModel.engine.inputDigit(1)

        XCTAssertTrue(viewModel.destinationAccounts.isEmpty)
        XCTAssertNil(viewModel.selectedDestinationAccountId)
        XCTAssertFalse(viewModel.canSave)
        XCTAssertNil(viewModel.makeTransaction())
        XCTAssertEqual(viewModel.transferUnavailableMessage, "Add another account to make a transfer")
    }
}

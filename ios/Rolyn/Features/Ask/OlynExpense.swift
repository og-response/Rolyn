import Foundation

struct OlynExpenseReceipt: Equatable, Sendable {
    let id: UUID
    let title: String
    let money: Money
    let accountName: String
    let categoryName: String?
    let categoryIcon: String
    let categoryColor: UInt32
    var isIncome = false
}

enum OlynExpenseError: LocalizedError {
    case noAccount(String), selectedAccountCurrency(String), chooseAccount(String), scopeChanged

    var errorDescription: String? {
        switch self {
        case let .noAccount(code): "Add a \(code) account to this workspace first."
        case let .selectedAccountCurrency(code): "Choose a \(code) account on Home to save this expense."
        case let .chooseAccount(code): "Choose which \(code) account to use on Home, then try again."
        case .scopeChanged: "The active workspace or account changed. Check the selection and try again."
        }
    }

    var isMissingCurrency: Bool {
        switch self {
        case .noAccount, .selectedAccountCurrency: true
        case .chooseAccount, .scopeChanged: false
        }
    }
}

extension AppDependencies {
    @MainActor
    func expenseCurrency(settings: AppSettings, destination: WalletRoutingDestination?) async -> Currency? {
        try? await expenseScope(settings: settings, destination: destination).anchorAccount?.currency
    }

    @MainActor
    func recordOlynExpense(
        _ expense: OlynRequest.Expense, id: UUID, settings: AppSettings,
        destination: WalletRoutingDestination? = nil,
        categorizesMerchant: Bool = false,
        stillInScope: @MainActor () -> Bool
    ) async throws -> OlynExpenseReceipt {
        let scope = try await expenseScope(settings: settings, destination: destination)
        guard stillInScope() else { throw OlynExpenseError.scopeChanged }
        let currency = expense.currencyGiven ? expense.money.currency
            : (scope.selectedAccount ?? scope.accounts.first(where: \.isMain) ?? scope.accounts.first)?.currency ?? expense.money.currency
        let money = expense.currencyGiven ? expense.money
            : Money(amountMinor: Money(validating: expense.money.decimalValue, currency: currency)?.amountMinor ?? expense.money.amountMinor,
                    currency: currency)
        let matching = scope.accounts.filter { $0.currency == currency }
        let account: Account
        if let selected = scope.selectedAccount, selected.currency == currency {
            account = selected
        } else if scope.selectedAccount != nil, destination == nil {
            throw OlynExpenseError.selectedAccountCurrency(currency.code)
        } else if let main = matching.first(where: \.isMain) {
            account = main
        } else {
            guard let only = matching.first else { throw OlynExpenseError.noAccount(currency.code) }
            guard matching.count == 1 else { throw OlynExpenseError.chooseAccount(currency.code) }
            account = only
        }

        let choices = try await categories.all(workspaceId: scope.workspace.id)
        let category: Category?
        if expense.isIncome {
            category = Self.incomeCategory(for: expense.title, isSalary: expense.isSalary, in: choices)
        } else if categorizesMerchant, let known = await merchantCategory(
            for: expense, money: money, account: account, accounts: scope.accounts, categories: choices
        ) {
            category = known
        } else {
            category = Self.olynCategory(for: expense.title, in: choices)
        }
        let parent = category.flatMap { child in child.parentId.flatMap { id in choices.first { $0.id == id } } }

        let current = try await expenseScope(settings: settings, destination: destination)
        guard stillInScope(), current.workspace.id == scope.workspace.id,
              current.selectedAccountId == scope.selectedAccountId,
              current.accounts.contains(where: { $0.id == account.id && $0.currency == currency })
        else { throw OlynExpenseError.scopeChanged }
        try Task.checkCancellation()

        let transaction = Transaction(
            id: id, money: money, kind: expense.isIncome ? .income : .expense,
            date: Calendar.current.date(byAdding: .day, value: -expense.daysAgo, to: clock.now) ?? clock.now,
            accountId: account.id, categoryId: parent?.id ?? category?.id,
            subcategoryId: parent == nil ? nil : category?.id,
            originalMerchantName: categorizesMerchant && expense.title != BankCapture.unnamedTitle ? expense.title : nil,
            categorizationSource: category == nil ? .fallback : .keyword,
            categorizationConfidence: category == nil ? .low : .medium,
            comment: expense.title, needsReview: false, recurringRuleId: nil
        )
        try await transactions.save(transaction)
        return OlynExpenseReceipt(
            id: id, title: expense.title, money: money, accountName: account.name,
            categoryName: category?.name, categoryIcon: category?.icon ?? (expense.isIncome ? "banknote" : "doc.text"),
            categoryColor: category?.colorHex ?? 0x467D80, isIncome: expense.isIncome
        )
    }

    private func expenseScope(settings: AppSettings, destination: WalletRoutingDestination?) async throws -> WorkspaceScope {
        guard let destination else { return try await activeScope(settings: settings) }
        try await bootstrap()
        let allWorkspaces = try await workspaces.all()
        let allAccounts = try await accounts.all(workspaceId: nil)
        let routing = migratedApplePayRouting(
            ApplePayRoutingSnapshot(preferences: ApplePayRoutingPreferences(walletDestination: destination), cardRule: nil),
            accounts: allAccounts
        )
        guard let target = routing.preferences.walletDestination,
              let workspace = allWorkspaces.first(where: { $0.id == target.workspaceId })
        else { return try await activeScope(settings: settings) }
        let accounts = allAccounts.filter { $0.workspaceId == workspace.id }
        return WorkspaceScope(
            workspace: workspace,
            allWorkspaces: allWorkspaces,
            accounts: accounts,
            selectedAccountId: target.accountId.flatMap { id in accounts.contains { $0.id == id } ? id : nil }
        )
    }

    private func merchantCategory(
        for expense: OlynRequest.Expense, money: Money, account: Account,
        accounts: [Account], categories choices: [Category]
    ) async -> Category? {
        let merchant = expense.title == BankCapture.unnamedTitle ? "" : expense.title
        let rules = (try? await merchants.allMerchantCategoryRules(workspaceId: account.workspaceId)) ?? []
        let history = await ApplePayLogger.history(from: transactions, accounts: accounts, workspaceId: account.workspaceId)
        guard let draft = ApplePayEntry.makeDraft(
            amount: money.decimalValue, merchant: merchant, account: account, categories: choices,
            rules: rules, now: clock.now, history: history
        ) else { return nil }
        let leaf = draft.transaction.subcategoryId ?? draft.transaction.categoryId
        guard leaf != Category.uncategorizedId else { return nil }
        return choices.first { $0.id == leaf }
    }

    private static func incomeCategory(for title: String, isSalary: Bool, in choices: [Category]) -> Category? {
        let incomes = choices.filter { !$0.isSystem && $0.kind == .income }
        let name = title.lowercased()
        if let exact = incomes.first(where: { $0.name.lowercased() == name }) { return exact }
        let salary = ["зп", "з/п", "зарплата", "salary", "wypłata", "pensja", "wynagrodzenie", "зарплатня", "paycheck"]
        if isSalary || salary.contains(where: name.contains) {
            return incomes.first { $0.key.contains("salary") || ["salary", "зарплата", "wynagrodzenie", "pensja"].contains($0.name.lowercased()) }
        }
        return nil
    }

    private static func olynCategory(for title: String, in choices: [Category]) -> Category? {
        let name = title.lowercased()
        let expenses = choices.filter { !$0.isSystem && $0.kind != .income }
        let exactMatches = expenses.filter { $0.name.lowercased() == name }
        if exactMatches.count == 1 { return exactMatches.first }
        if ["кофе", "кава", "kawa", "coffee"].contains(name) {
            return expenses.first { $0.key == "subcategory.food.coffee" }
        }
        return nil
    }
}

extension OlynLanguage {
    func errorReply(for error: Error) -> String {
        if let expense = error as? OlynExpenseError {
            switch expense {
            case .noAccount(let code):
                return text("Add a \(code) account to this workspace first.", "Сначала добавь счёт в \(code) в это пространство.",
                            "Najpierw dodaj konto w \(code) do tego obszaru.", "Спочатку додай рахунок у \(code) до цього простору.")
            case .selectedAccountCurrency(let code), .chooseAccount(let code):
                return text("Choose a \(code) account on Home, then try again.", "Выбери счёт в \(code) на главном экране и повтори.",
                            "Wybierz konto w \(code) na ekranie głównym i spróbuj ponownie.", "Вибери рахунок у \(code) на головному екрані й повтори.")
            case .scopeChanged:
                return text("The active workspace or account changed.", "Активное пространство или счёт изменились.",
                            "Aktywny obszar lub konto uległy zmianie.", "Активний простір або рахунок змінилися.")
            }
        }
        if let context = error as? AssistantContext.ContextError {
            if self == .english, let message = context.errorDescription { return message }
            return text("Check the amount and saved loan terms in Settings → Loans.",
                        "Проверь сумму и условия кредита в Settings → Loans.",
                        "Sprawdź kwotę i warunki kredytu w Settings → Loans.",
                        "Перевір суму й умови кредиту в Settings → Loans.")
        }
        return text("Could not complete this request. Try again.", "Не удалось выполнить запрос. Попробуй ещё раз.",
                    "Nie udało się wykonać polecenia. Spróbuj ponownie.", "Не вдалося виконати запит. Спробуй ще раз.")
    }
}

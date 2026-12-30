import Foundation

protocol TransactionStore: Sendable {
    func save(_ tx: Transaction) async throws
    /// Persists a group of transactions as one logical operation.
    /// Implementations must not leave a partially saved group on failure.
    func save(_ transactions: [Transaction]) async throws
    func delete(id: UUID) async throws
    func transactions(ids: Set<UUID>) async throws -> [Transaction]
    @discardableResult
    func replace(deleting ids: Set<UUID>, saving transactions: [Transaction]) async throws -> [UUID: UUID]
    func recent(limit: Int, accountIds: [UUID]?) async throws -> [Transaction]
    func page(limit: Int, offset: Int, accountIds: [UUID]?) async throws -> [Transaction]
    func inRange(_ range: ClosedRange<Date>, accountIds: [UUID]?) async throws -> [Transaction]
    func reviewSummary(accountIds: [UUID]?) async throws -> ReviewSummary
    /// The transactions still flagged for review, newest first — what the Home
    /// review banner drills into.
    func reviewTransactions(accountIds: [UUID]?) async throws -> [Transaction]
    func summaries(in range: ClosedRange<Date>, accountIds: [UUID]?) async throws -> [DailySummary]
    /// `nil` walks every account in the database — import, backup and erase
    /// need that. A screen knows its workspace and should pass its ids: the
    /// fold is proportional to the rows it reads.
    func balancesByAccount(accountIds: [UUID]?) async throws -> [UUID: Int]
    /// Oldest and newest transaction dates in scope, or nil when there are none.
    /// `nil` accountIds walks every account, matching the other queries here.
    func dateBounds(accountIds: [UUID]?) async throws -> ClosedRange<Date>?
}

extension TransactionStore {
    func recent(limit: Int) async throws -> [Transaction] {
        try await recent(limit: limit, accountIds: nil)
    }

    func recent(limit: Int, accountId: UUID) async throws -> [Transaction] {
        try await recent(limit: limit, accountIds: [accountId])
    }

    func page(limit: Int, offset: Int) async throws -> [Transaction] {
        try await page(limit: limit, offset: offset, accountIds: nil)
    }

    func page(limit: Int, offset: Int, accountId: UUID) async throws -> [Transaction] {
        try await page(limit: limit, offset: offset, accountIds: [accountId])
    }

    func inRange(_ range: ClosedRange<Date>) async throws -> [Transaction] {
        try await inRange(range, accountIds: nil)
    }

    func inRange(_ range: ClosedRange<Date>, accountId: UUID) async throws -> [Transaction] {
        try await inRange(range, accountIds: [accountId])
    }

    func reviewSummary() async throws -> ReviewSummary {
        try await reviewSummary(accountIds: nil)
    }

    func reviewSummary(accountId: UUID) async throws -> ReviewSummary {
        try await reviewSummary(accountIds: [accountId])
    }

    func summaries(in range: ClosedRange<Date>) async throws -> [DailySummary] {
        try await summaries(in: range, accountIds: nil)
    }

    func summaries(in range: ClosedRange<Date>, accountId: UUID) async throws -> [DailySummary] {
        try await summaries(in: range, accountIds: [accountId])
    }

    func balancesByAccount() async throws -> [UUID: Int] {
        try await balancesByAccount(accountIds: nil)
    }

    func dateBounds() async throws -> ClosedRange<Date>? {
        try await dateBounds(accountIds: nil)
    }

    func dateBounds(accountId: UUID) async throws -> ClosedRange<Date>? {
        try await dateBounds(accountIds: [accountId])
    }
}

protocol WorkspaceStore: Sendable {
    func all() async throws -> [Workspace]
    func save(_ workspace: Workspace) async throws
    /// `StoreError.lastWorkspace`.
    func deleteWorkspace(id: UUID) async throws
}

protocol AccountStore: Sendable {
    func all(workspaceId: UUID?) async throws -> [Account]
    func save(_ account: Account) async throws
    func reorder(ids: [UUID]) async throws
    func setMainAccount(id: UUID) async throws
    func deleteAccount(id: UUID) async throws
    func transactionCount(accountId: UUID) async throws -> Int
}

extension AccountStore {
    func all() async throws -> [Account] { try await all(workspaceId: nil) }
}

protocol CategoryStore: Sendable {
    func all(workspaceId: UUID?) async throws -> [Category]
    func save(_ category: Category) async throws
    func saveGroup(_ group: CategoryGroup, members: Set<UUID>, workspaceId: UUID) async throws
    func deleteCategory(id: UUID) async throws
    func transactionCount(categoryId: UUID) async throws -> Int
}

extension CategoryStore {
    func all() async throws -> [Category] { try await all(workspaceId: nil) }
}

enum StoreError: Error, Equatable {
    case systemCategory
    case notReady
    /// A persisted aggregate cannot represent the exact result. Reject the
    /// write instead of trapping or silently storing a saturated balance.
    case numericOverflow
    /// Category nesting is intentionally limited to Category → Subcategory.
    case categoryDepth
    case lastWorkspace
}

protocol RecurringRuleStore: Sendable {
    func all() async throws -> [RecurringRule]
    func save(_ rule: RecurringRule) async throws
    func due(asOf date: Date) async throws -> [RecurringRule]
}

/// Budget persistence is shared by Home, Statistics and both budget screens.
/// Keeping this port in Domain prevents those features from depending on the
/// concrete SwiftData actor merely to read or mutate budgets.
protocol BudgetStore: Sendable {
    func budgets(workspaceId: UUID?) async throws -> [Budget]
    func saveBudget(_ budget: Budget) async throws
    func deleteBudget(id: UUID) async throws
}

extension BudgetStore {
    func budgets() async throws -> [Budget] {
        try await budgets(workspaceId: nil)
    }
}

/// Merchant catalog and durable categorization-rule persistence.
protocol MerchantStore: Sendable {
    func allMerchantCategoryRules(workspaceId: UUID?) async throws -> [MerchantCategoryRule]
    func saveMerchantCategoryRule(merchantId: UUID, categoryId: UUID, subcategoryId: UUID?, createdAt: Date, workspaceId: UUID?) async throws
    func deleteMerchantCategoryRule(merchantId: UUID, workspaceId: UUID?) async throws
    func allMerchants() async throws -> [Merchant]
    func allMerchantCategoryRules() async throws -> [MerchantCategoryRule]
    func saveMerchantCategoryRule(
        merchantId: UUID,
        categoryId: UUID,
        subcategoryId: UUID?,
        createdAt: Date
    ) async throws
    func deleteMerchantCategoryRule(merchantId: UUID) async throws
}

/// Resolves and applies an import inside an explicit workspace boundary.
protocol ImportStore: Sendable {
    func resolve(plan: ImportPlan, workspaceId: UUID) async throws -> ImportPlan
    func apply(plan: ImportPlan, workspaceId: UUID) async throws -> ImportResult
}


extension MerchantStore {
    func allMerchantCategoryRules(workspaceId: UUID?) async throws -> [MerchantCategoryRule] { try await allMerchantCategoryRules() }
    func saveMerchantCategoryRule(merchantId: UUID, categoryId: UUID, subcategoryId: UUID?, createdAt: Date, workspaceId: UUID?) async throws {
        try await saveMerchantCategoryRule(merchantId: merchantId, categoryId: categoryId, subcategoryId: subcategoryId, createdAt: createdAt)
    }
    func deleteMerchantCategoryRule(merchantId: UUID, workspaceId: UUID?) async throws { try await deleteMerchantCategoryRule(merchantId: merchantId) }
}

protocol BackupStore: Sendable {
    func makeBackupArchive(createdAt: Date) async throws -> BackupArchive
    func restore(from archive: BackupArchive) async throws
}

protocol QuickTemplateStore: Sendable {
    func quickTemplates(workspaceId: UUID) async throws -> [QuickTemplate]
    func saveQuickTemplate(_ template: QuickTemplate) async throws
    func deleteQuickTemplate(id: UUID, workspaceId: UUID) async throws
}

protocol GoalStore: Sendable {
    func goals(workspaceId: UUID?) async throws -> [SavingsGoal]
    func saveGoal(_ goal: SavingsGoal) async throws
    func deleteGoal(id: UUID) async throws
    func saveGoalEntry(_ entry: SavingsGoal.Entry, goalId: UUID) async throws
    func deleteGoalEntry(id: UUID, goalId: UUID) async throws
}

protocol SubscriptionStore: Sendable {
    func subscriptionItems(workspaceId: UUID?) async throws -> [Subscription]
    func saveSubscription(_ subscription: Subscription, workspaceId: UUID) async throws
    func deleteSubscription(id: UUID) async throws
}

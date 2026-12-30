import Foundation

actor WorkspaceStoreRouter: WorkspaceStore, AccountStore, CategoryStore, TransactionStore,
    RecurringRuleStore, BudgetStore, MerchantStore, ImportStore, SubscriptionStore, GoalStore, QuickTemplateStore {
    let personal: RolynStore
    private var shared: [UUID: RolynStore] = [:]
    init(personal: RolynStore) { self.personal = personal }
    func register(id: UUID, store: RolynStore) { shared[id] = store }
    func unregister(id: UUID) { shared.removeValue(forKey: id) }
    private func replacedPersonalIDs() async throws -> Set<UUID> {
        Set(try await personal.sharedMigrations().filter { shared[$0.id] != nil }.compactMap(\.sourceID))
    }
    func ensureVisibleWorkspace() async throws {
        let spaces: [Workspace] = try await all()
        if spaces.isEmpty { try await personal.save(Workspace(id: UUID(), name: Workspace.defaultName)) }
    }

    private func sharedStores() -> [RolynStore] {
        shared.sorted { $0.key.uuidString < $1.key.uuidString }.map(\.value)
    }
    private func stores() -> [RolynStore] { [personal] + sharedStores() }
    private func workspaceStore(_ id: UUID) async throws -> RolynStore {
        if let store = shared[id] { return store }
        if try await replacedPersonalIDs().contains(id) { throw WorkspaceSharingError.migrationInProgress }
        let workspaces: [Workspace] = try await personal.all()
        guard workspaces.contains(where: { $0.id == id }) else { throw WorkspaceSharingError.unavailable }
        return personal
    }
    private func accountStore(_ id: UUID) async throws -> RolynStore {
        let accounts: [Account] = try await all(workspaceId: nil)
        guard let account = accounts.first(where: { $0.id == id }) else { throw WorkspaceSharingError.unavailable }
        return try await workspaceStore(account.workspaceId)
    }
    private func categoryStore(_ id: UUID) async throws -> RolynStore {
        let categories: [Category] = try await all(workspaceId: nil)
        guard let category = categories.first(where: { $0.id == id }) else { throw WorkspaceSharingError.unavailable }
        return try await category.workspaceId.asyncMap { try await workspaceStore($0) } ?? personal
    }
    private func visiblePersonalIDs() async throws -> [UUID] {
        let archived = try await replacedPersonalIDs()
        let accounts: [Account] = try await personal.all(workspaceId: nil)
        return accounts.filter { !archived.contains($0.workspaceId) }.map(\.id)
    }
    private func scopedIDs(_ store: RolynStore, requested: [UUID]?) async throws -> [UUID] {
        let ids: [UUID]
        if store === personal { ids = try await visiblePersonalIDs() }
        else { let accounts: [Account] = try await store.all(workspaceId: nil); ids = accounts.map(\.id) }
        guard let requested else { return ids }
        let allowed = Set(requested)
        return ids.filter(allowed.contains)
    }
    func all() async throws -> [Workspace] {
        let archived = try await replacedPersonalIDs()
        let own: [Workspace] = try await personal.all()
        var result = own.filter { !archived.contains($0.id) }
        for store in sharedStores() { let rows: [Workspace] = try await store.all(); result += rows }
        return UniqueID.first(result).sorted { $0.sortOrder == $1.sortOrder ? $0.id.uuidString < $1.id.uuidString : $0.sortOrder < $1.sortOrder }
    }
    func save(_ workspace: Workspace) async throws {
        if let store = shared[workspace.id] { try await store.save(workspace) }
        else {
            guard try await !personal.archivedWorkspaceIDs().contains(workspace.id) else { throw WorkspaceSharingError.migrationInProgress }
            try await personal.save(workspace)
        }
    }
    func deleteWorkspace(id: UUID) async throws {
        guard shared[id] == nil else { throw WorkspaceSharingError.ownerOnly }
        try await personal.deleteWorkspace(id: id)
    }
    func all(workspaceId: UUID?) async throws -> [Account] {
        if let workspaceId { return UniqueID.first(try await workspaceStore(workspaceId).all(workspaceId: workspaceId)) }
        let archived = try await replacedPersonalIDs()
        let own: [Account] = try await personal.all(workspaceId: nil)
        var result = own.filter { !archived.contains($0.workspaceId) }
        for store in sharedStores() { let rows: [Account] = try await store.all(workspaceId: nil); result += rows }
        return UniqueID.first(result)
    }
    func save(_ account: Account) async throws { try await workspaceStore(account.workspaceId).save(account) }
    func reorder(ids: [UUID]) async throws {
        guard let first = ids.first else { return }
        let store = try await accountStore(first)
        for id in ids { guard try await accountStore(id) === store else { throw WorkspaceSharingError.crossWorkspaceTransfer } }
        try await store.reorder(ids: ids)
    }
    func setMainAccount(id: UUID) async throws { try await accountStore(id).setMainAccount(id: id) }
    func deleteAccount(id: UUID) async throws { try await accountStore(id).deleteAccount(id: id) }
    func transactionCount(accountId: UUID) async throws -> Int { try await accountStore(accountId).transactionCount(accountId: accountId) }
    func all(workspaceId: UUID?) async throws -> [Category] {
        if let workspaceId { return UniqueID.first(try await workspaceStore(workspaceId).all(workspaceId: workspaceId)) }
        let archived = try await replacedPersonalIDs()
        let own: [Category] = try await personal.all(workspaceId: nil)
        var result = own.filter { $0.workspaceId.map { !archived.contains($0) } ?? true }
        for store in sharedStores() { let rows: [Category] = try await store.all(workspaceId: nil); result += rows.filter { $0.id != Category.uncategorizedId } }
        return UniqueID.first(result)
    }
    func save(_ category: Category) async throws {
        let store = try await category.workspaceId.asyncMap { try await workspaceStore($0) } ?? personal
        try await store.save(category)
    }
    func saveGroup(_ group: CategoryGroup, members: Set<UUID>, workspaceId: UUID) async throws {
        try await workspaceStore(workspaceId).saveGroup(group, members: members, workspaceId: workspaceId)
    }
    func deleteCategory(id: UUID) async throws { try await categoryStore(id).deleteCategory(id: id) }
    func transactionCount(categoryId: UUID) async throws -> Int { try await categoryStore(categoryId).transactionCount(categoryId: categoryId) }
    func save(_ tx: Transaction) async throws { try await save([tx]) }
    func save(_ transactions: [Transaction]) async throws {
        try await store(for: transactions)?.save(transactions)
    }
    private func store(for transactions: [Transaction]) async throws -> RolynStore? {
        guard let first = transactions.first else { return nil }
        let store = try await accountStore(first.accountId)
        let accounts: [Account] = try await all(workspaceId: nil)
        let byID = Dictionary(keepingFirst: accounts.map { ($0.id, $0.workspaceId) })
        for tx in transactions {
            guard try await accountStore(tx.accountId) === store else { throw WorkspaceSharingError.crossWorkspaceTransfer }
            if case .transfer(let destination) = tx.kind {
                guard byID[tx.accountId] != nil, byID[tx.accountId] == byID[destination] else { throw WorkspaceSharingError.crossWorkspaceTransfer }
            }
        }
        return store
    }
    func delete(id: UUID) async throws {
        for store in stores() {
            if try await store.hasTransaction(id: id) { try await store.delete(id: id); return }
        }
    }
    func transactions(ids: Set<UUID>) async throws -> [Transaction] {
        var result: [Transaction] = []
        for store in stores() { result += try await store.transactions(ids: ids) }
        return UniqueID.first(result)
    }
    @discardableResult
    func replace(deleting ids: Set<UUID>, saving transactions: [Transaction]) async throws -> [UUID: UUID] {
        let target = try await store(for: transactions)
        let renewed = try await target?.replace(deleting: ids, saving: transactions) ?? [:]
        for store in stores() where store !== target {
            let found = Set(try await store.transactions(ids: ids).map(\.id))
            if !found.isEmpty { try await store.replace(deleting: found, saving: []) }
        }
        return renewed
    }
    func recent(limit: Int, accountIds: [UUID]?) async throws -> [Transaction] {
        guard limit > 0 else { return [] }
        var result: [Transaction] = []
        for store in stores() { result += try await store.recent(limit: limit, accountIds: scopedIDs(store, requested: accountIds)) }
        return Array(UniqueID.first(result).sorted(by: Self.transactionOrder).prefix(limit))
    }
    func page(limit: Int, offset: Int, accountIds: [UUID]?) async throws -> [Transaction] {
        guard limit > 0, offset >= 0, offset <= Int.max - limit else { return [] }
        return Array(try await recent(limit: offset + limit, accountIds: accountIds).dropFirst(offset))
    }
    private static func transactionOrder(_ lhs: Transaction, _ rhs: Transaction) -> Bool {
        lhs.date == rhs.date ? lhs.id.uuidString < rhs.id.uuidString : lhs.date > rhs.date
    }
    func inRange(_ range: ClosedRange<Date>, accountIds: [UUID]?) async throws -> [Transaction] {
        var result: [Transaction] = []
        for store in stores() { result += try await store.inRange(range, accountIds: scopedIDs(store, requested: accountIds)) }
        return UniqueID.first(result).sorted(by: Self.transactionOrder)
    }
    func reviewTransactions(accountIds: [UUID]?) async throws -> [Transaction] {
        var result: [Transaction] = []
        for store in stores() { result += try await store.reviewTransactions(accountIds: scopedIDs(store, requested: accountIds)) }
        return UniqueID.first(result).sorted(by: Self.transactionOrder)
    }
    func reviewSummary(accountIds: [UUID]?) async throws -> ReviewSummary {
        let rows = try await reviewTransactions(accountIds: accountIds)
        var totals: [String: Int] = [:]
        for row in rows {
            totals[row.money.currency.code] = Money.saturatedAdd(totals[row.money.currency.code] ?? 0, Money.saturatedMagnitude(row.money.amountMinor))
        }
        return ReviewSummary(count: rows.count, totalsByCurrency: totals)
    }
    func summaries(in range: ClosedRange<Date>, accountIds: [UUID]?) async throws -> [DailySummary] {
        var result: [DailySummary] = []
        for store in stores() { result += try await store.summaries(in: range, accountIds: scopedIDs(store, requested: accountIds)) }
        return result.sorted { $0.day < $1.day }
    }
    func balancesByAccount(accountIds: [UUID]?) async throws -> [UUID: Int] {
        var result: [UUID: Int] = [:]
        for store in stores() { result.merge(try await store.balancesByAccount(accountIds: scopedIDs(store, requested: accountIds))) { first, _ in first } }
        return result
    }
    func dateBounds(accountIds: [UUID]?) async throws -> ClosedRange<Date>? {
        var ranges: [ClosedRange<Date>] = []
        for store in stores() { if let range = try await store.dateBounds(accountIds: scopedIDs(store, requested: accountIds)) { ranges.append(range) } }
        guard let start = ranges.map(\.lowerBound).min(), let end = ranges.map(\.upperBound).max() else { return nil }
        return start...end
    }
    func all() async throws -> [RecurringRule] {
        let visible = Set(try await visiblePersonalIDs())
        let own: [RecurringRule] = try await personal.all()
        var result = own.filter { visible.contains($0.accountId) }
        for store in sharedStores() { let rows: [RecurringRule] = try await store.all(); result += rows }
        return UniqueID.first(result)
    }
    func save(_ rule: RecurringRule) async throws {
        let store = try await accountStore(rule.accountId)
        if case .transfer(let destination) = rule.kind {
            let accounts: [Account] = try await all(workspaceId: nil)
            guard accounts.first(where: { $0.id == rule.accountId })?.workspaceId == accounts.first(where: { $0.id == destination })?.workspaceId else { throw WorkspaceSharingError.crossWorkspaceTransfer }
        }
        try await store.save(rule)
    }
    func due(asOf date: Date) async throws -> [RecurringRule] { let rows: [RecurringRule] = try await all(); return rows.filter { $0.nextFireDate <= date } }
    func runRecurring(asOf date: Date) async throws {
        for store in stores() { try await store.runRecurring(asOf: date) }
    }
    func budgets(workspaceId: UUID?) async throws -> [Budget] {
        if let workspaceId { return UniqueID.first(try await workspaceStore(workspaceId).budgets(workspaceId: workspaceId)) }
        let archived = try await replacedPersonalIDs()
        var result = try await personal.budgets(workspaceId: nil).filter { !archived.contains($0.workspaceId) }
        for store in sharedStores() { result += try await store.budgets(workspaceId: nil) }
        return UniqueID.first(result)
    }
    func saveBudget(_ budget: Budget) async throws { try await workspaceStore(budget.workspaceId).saveBudget(budget) }
    func deleteBudget(id: UUID) async throws {
        guard let budget = try await budgets(workspaceId: nil).first(where: { $0.id == id }) else { return }
        try await workspaceStore(budget.workspaceId).deleteBudget(id: id)
    }
    func allMerchants() async throws -> [Merchant] {
        var result: [Merchant] = []
        for store in stores() { result += try await store.allMerchants() }
        return UniqueID.first(result)
    }
    func allMerchantCategoryRules() async throws -> [MerchantCategoryRule] {
        var result = try await personal.allMerchantCategoryRules()
        for store in sharedStores() { result += try await store.allMerchantCategoryRules() }
        return UniqueID.first(result)
    }
    func saveMerchantCategoryRule(merchantId: UUID, categoryId: UUID, subcategoryId: UUID?, createdAt: Date) async throws {
        try await categoryStore(categoryId).saveMerchantCategoryRule(merchantId: merchantId, categoryId: categoryId, subcategoryId: subcategoryId, createdAt: createdAt)
    }
    func deleteMerchantCategoryRule(merchantId: UUID) async throws {
        try await personal.deleteMerchantCategoryRule(merchantId: merchantId)
    }
    func allMerchantCategoryRules(workspaceId: UUID?) async throws -> [MerchantCategoryRule] {
        guard let workspaceId else { return UniqueID.first(try await personal.allMerchantCategoryRules()) }
        return UniqueID.first(try await workspaceStore(workspaceId).allMerchantCategoryRules())
    }
    func saveMerchantCategoryRule(merchantId: UUID, categoryId: UUID, subcategoryId: UUID?, createdAt: Date, workspaceId: UUID?) async throws {
        let store = try await workspaceId.asyncMap { try await workspaceStore($0) } ?? personal
        try await store.saveMerchantCategoryRule(merchantId: merchantId, categoryId: categoryId, subcategoryId: subcategoryId, createdAt: createdAt)
    }
    func deleteMerchantCategoryRule(merchantId: UUID, workspaceId: UUID?) async throws {
        let store = try await workspaceId.asyncMap { try await workspaceStore($0) } ?? personal
        try await store.deleteMerchantCategoryRule(merchantId: merchantId)
    }
    func quickTemplates(workspaceId: UUID) async throws -> [QuickTemplate] {
        UniqueID.first(try await workspaceStore(workspaceId).quickTemplates(workspaceId: workspaceId))
    }
    func saveQuickTemplate(_ template: QuickTemplate) async throws {
        try await workspaceStore(template.workspaceId).saveQuickTemplate(template)
    }
    func deleteQuickTemplate(id: UUID, workspaceId: UUID) async throws {
        try await workspaceStore(workspaceId).deleteQuickTemplate(id: id, workspaceId: workspaceId)
    }
    func goals(workspaceId: UUID?) async throws -> [SavingsGoal] {
        if let workspaceId { return UniqueID.first(try await workspaceStore(workspaceId).goals(workspaceId: workspaceId)) }
        let spaces: [Workspace] = try await all()
        var result: [SavingsGoal] = []
        for space in spaces { result += try await workspaceStore(space.id).goals(workspaceId: space.id) }
        return UniqueID.first(result)
    }
    func saveGoal(_ goal: SavingsGoal) async throws { try await workspaceStore(goal.workspaceId).saveGoal(goal) }
    func deleteGoal(id: UUID) async throws { try await goalStore(id).deleteGoal(id: id) }
    func saveGoalEntry(_ entry: SavingsGoal.Entry, goalId: UUID) async throws {
        try await goalStore(goalId).saveGoalEntry(entry, goalId: goalId)
    }
    func deleteGoalEntry(id: UUID, goalId: UUID) async throws {
        try await goalStore(goalId).deleteGoalEntry(id: id, goalId: goalId)
    }
    private func goalStore(_ id: UUID) async throws -> RolynStore {
        guard let goal = try await goals(workspaceId: nil).first(where: { $0.id == id }) else { throw WorkspaceSharingError.unavailable }
        return try await workspaceStore(goal.workspaceId)
    }
    func subscriptionItems(workspaceId: UUID?) async throws -> [Subscription] {
        if let workspaceId { return UniqueID.first(try await workspaceStore(workspaceId).subscriptionItems(workspaceId: workspaceId)) }
        let spaces: [Workspace] = try await all()
        var result: [Subscription] = []
        for space in spaces { result += try await workspaceStore(space.id).subscriptionItems(workspaceId: space.id) }
        return UniqueID.first(result)
    }
    func saveSubscription(_ subscription: Subscription, workspaceId: UUID) async throws {
        try await workspaceStore(workspaceId).saveSubscription(subscription, workspaceId: workspaceId)
    }
    func deleteSubscription(id: UUID) async throws {
        let spaces: [Workspace] = try await all()
        for space in spaces {
            let store = try await workspaceStore(space.id)
            if try await store.subscriptionItems(workspaceId: space.id).contains(where: { $0.id == id }) {
                try await store.deleteSubscription(id: id); return
            }
        }
    }
    func resolve(plan: ImportPlan, workspaceId: UUID) async throws -> ImportPlan { try await workspaceStore(workspaceId).resolve(plan: plan, workspaceId: workspaceId) }
    func apply(plan: ImportPlan, workspaceId: UUID) async throws -> ImportResult { try await workspaceStore(workspaceId).apply(plan: plan, workspaceId: workspaceId) }
}

private extension Optional {
    func asyncMap<T>(_ transform: (Wrapped) async throws -> T) async rethrows -> T? {
        guard let value = self else { return nil }
        return try await transform(value)
    }
}

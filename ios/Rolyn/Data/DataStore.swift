import Foundation
import SwiftData

enum DeletedSeedCategories {
    private static let key = "deletedSeedCategoryIds"

    static func load() -> Set<UUID> {
        Set((UserDefaults.standard.stringArray(forKey: key) ?? []).compactMap(UUID.init(uuidString:)))
    }

    static func mark(_ id: UUID) {
        var ids = load()
        guard ids.insert(id).inserted else { return }
        UserDefaults.standard.set(ids.map(\.uuidString), forKey: key)
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

@ModelActor
actor RolynStore: WorkspaceStore, TransactionStore, AccountStore, CategoryStore,
    RecurringRuleStore, BudgetStore, MerchantStore, ImportStore, SubscriptionStore, GoalStore,
    QuickTemplateStore {

    private var balanceCache: [UUID: Int]?
    private var sharedDescriptor: SharedWorkspaceDescriptor?
    private var sharedDeviceID = ""
    private var sharedWriteLocked = false
    private var sharedDidCommit: (@Sendable () -> Void)?


    private var accountingCalendar: Calendar {
        guard let sharedDescriptor else { return .current }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: sharedDescriptor.timeZone) ?? TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func summaryDeltas(for transaction: Transaction, sign: Int = 1) -> [SummaryAggregator.Delta] {
        SummaryAggregator.deltas(for: transaction, sign: sign, calendar: accountingCalendar)
    }

    private func commit() throws {
        do {
            if sharedDescriptor != nil {
                guard !sharedWriteLocked else { throw WorkspaceSharingError.unavailable }
                try journalSharedChanges()
            } else {
                try rejectArchivedWrites()
            }
            try modelContext.save()
            sharedDidCommit?()
            balanceCache = nil
        } catch {
            modelContext.rollback()
            balanceCache = nil
            throw error
        }
    }

    func save(_ tx: Transaction) async throws {
        try await save([tx])
    }

    func save(_ transactions: [Transaction]) async throws {
        guard !transactions.isEmpty else { return }
        do {
            try saveTransactions(transactions)
        } catch {
            modelContext.rollback()
            balanceCache = nil
            throw error
        }
    }

    func transactions(ids: Set<UUID>) throws -> [Transaction] {
        let wanted = Array(ids)
        return try modelContext.fetch(FetchDescriptor<TransactionRecord>(predicate: #Predicate { wanted.contains($0.id) }))
            .map(mapTransaction)
    }

    @discardableResult
    func replace(deleting ids: Set<UUID>, saving transactions: [Transaction]) throws -> [UUID: UUID] {
        do {
            for id in ids {
                guard let record = try fetchTransaction(id: id) else { continue }
                try applyDeltas(summaryDeltas(for: mapTransaction(record), sign: -1))
                modelContext.delete(record)
            }
            var renewed: [UUID: UUID] = [:]
            let sharedIDs = try liveSharedIDs()
            try saveTransactions(transactions.map { transaction in
                var copy = transaction
                copy.id = sharedIDs.live(transaction.id, kind: "Transaction")
                if copy.id != transaction.id { renewed[transaction.id] = copy.id }
                return copy
            })
            return renewed
        } catch {
            modelContext.rollback()
            balanceCache = nil
            throw error
        }
    }

    private func saveTransactions(_ transactions: [Transaction]) throws {
        for tx in transactions {
            let txId = tx.id
            if let existing = try fetchTransaction(id: txId) {
                try applyDeltas(summaryDeltas(for: mapTransaction(existing), sign: -1))
                apply(tx, to: existing)
            } else {
                modelContext.insert(makeRecord(tx))
            }
            try applyDeltas(summaryDeltas(for: tx, sign: 1))
        }
        try commit()
    }

    func delete(id: UUID) async throws {
        guard let record = try fetchTransaction(id: id) else { return }
        do {
            try applyDeltas(summaryDeltas(for: mapTransaction(record), sign: -1))
            modelContext.delete(record)
            try commit()
        } catch {
            modelContext.rollback()
            balanceCache = nil
            throw error
        }
    }

    private static func optional(_ ids: [UUID]) -> [UUID?] { ids.map { $0 } }

    private static func transactionScope(_ ids: [UUID]) -> Predicate<TransactionRecord> {
        let transferIds = optional(ids)
        return #Predicate<TransactionRecord> {
            ids.contains($0.accountId) || transferIds.contains($0.transferToAccountId)
        }
    }

    func recent(limit: Int, accountIds: [UUID]?) async throws -> [Transaction] {
        var descriptor: FetchDescriptor<TransactionRecord>
        if let accountIds {
            descriptor = FetchDescriptor<TransactionRecord>(
                predicate: Self.transactionScope(accountIds),
                sortBy: [SortDescriptor(\.date, order: .reverse)]
            )
        } else {
            descriptor = FetchDescriptor<TransactionRecord>(
                sortBy: [SortDescriptor(\.date, order: .reverse)]
            )
        }
        descriptor.fetchLimit = limit
        return try modelContext.fetch(descriptor).map(mapTransaction)
    }

    func page(limit: Int, offset: Int, accountIds: [UUID]?) async throws -> [Transaction] {
        var descriptor: FetchDescriptor<TransactionRecord>
        if let accountIds {
            descriptor = FetchDescriptor<TransactionRecord>(
                predicate: Self.transactionScope(accountIds),
                sortBy: [SortDescriptor(\.date, order: .reverse)]
            )
        } else {
            descriptor = FetchDescriptor<TransactionRecord>(
                sortBy: [SortDescriptor(\.date, order: .reverse)]
            )
        }
        descriptor.fetchLimit = limit
        descriptor.fetchOffset = offset
        return try modelContext.fetch(descriptor).map(mapTransaction)
    }

    func inRange(_ range: ClosedRange<Date>, accountIds: [UUID]?) async throws -> [Transaction] {
        let lower = range.lowerBound, upper = range.upperBound
        let descriptor: FetchDescriptor<TransactionRecord>
        if let ids = accountIds {
            let transferIds = Self.optional(ids)
            descriptor = FetchDescriptor<TransactionRecord>(
                predicate: #Predicate {
                    $0.date >= lower && $0.date <= upper
                        && (ids.contains($0.accountId)
                            || transferIds.contains($0.transferToAccountId))
                },
                sortBy: [SortDescriptor(\.date, order: .reverse)]
            )
        } else {
            descriptor = FetchDescriptor<TransactionRecord>(
                predicate: #Predicate { $0.date >= lower && $0.date <= upper },
                sortBy: [SortDescriptor(\.date, order: .reverse)]
            )
        }
        return try modelContext.fetch(descriptor).map(mapTransaction)
    }

    func reviewSummary(accountIds: [UUID]?) async throws -> ReviewSummary {
        let descriptor: FetchDescriptor<TransactionRecord>
        if let ids = accountIds {
            let transferIds = Self.optional(ids)
            descriptor = FetchDescriptor<TransactionRecord>(
                predicate: #Predicate {
                    $0.needsReview
                        && (ids.contains($0.accountId)
                            || transferIds.contains($0.transferToAccountId))
                }
            )
        } else {
            descriptor = FetchDescriptor<TransactionRecord>(
                predicate: #Predicate { $0.needsReview }
            )
        }
        let records = try modelContext.fetch(descriptor)
        var totals: [String: Int] = [:]
        for record in records {
            totals[record.currencyCode, default: 0] = Money.saturatedAdd(
                totals[record.currencyCode, default: 0],
                Money.saturatedMagnitude(record.amountMinor)
            )
        }
        return ReviewSummary(count: records.count, totalsByCurrency: totals)
    }

    func reviewTransactions(accountIds: [UUID]?) async throws -> [Transaction] {
        let descriptor: FetchDescriptor<TransactionRecord>
        if let ids = accountIds {
            let transferIds = Self.optional(ids)
            descriptor = FetchDescriptor<TransactionRecord>(
                predicate: #Predicate {
                    $0.needsReview
                        && (ids.contains($0.accountId)
                            || transferIds.contains($0.transferToAccountId))
                },
                sortBy: [SortDescriptor(\.date, order: .reverse)]
            )
        } else {
            descriptor = FetchDescriptor<TransactionRecord>(
                predicate: #Predicate { $0.needsReview },
                sortBy: [SortDescriptor(\.date, order: .reverse)]
            )
        }
        return try modelContext.fetch(descriptor).map(mapTransaction)
    }

    func summaries(in range: ClosedRange<Date>, accountIds: [UUID]?) async throws -> [DailySummary] {
        let lower = range.lowerBound, upper = range.upperBound
        let descriptor: FetchDescriptor<DailySummaryRecord>
        if let ids = accountIds {
            descriptor = FetchDescriptor<DailySummaryRecord>(
                predicate: #Predicate {
                    $0.day >= lower && $0.day <= upper && ids.contains($0.accountId)
                },
                sortBy: [SortDescriptor(\.day)]
            )
        } else {
            descriptor = FetchDescriptor<DailySummaryRecord>(
                predicate: #Predicate { $0.day >= lower && $0.day <= upper },
                sortBy: [SortDescriptor(\.day)]
            )
        }
        return try modelContext.fetch(descriptor).map {
            DailySummary(
                day: $0.day,
                accountId: $0.accountId,
                currency: Currency(code: $0.currencyCode, minorUnitExponent: $0.currencyExponent),
                incomeMinor: $0.incomeMinor,
                expenseMinor: $0.expenseMinor,
                transferMinor: $0.transferMinor
            )
        }
    }

    func balancesByAccount(accountIds: [UUID]?) async throws -> [UUID: Int] {
        let all = try foldedBalances()
        guard let ids = accountIds else { return all }
        return all.filter { ids.contains($0.key) }
    }

    private func foldedBalances() throws -> [UUID: Int] {
        if let balanceCache { return balanceCache }

        let accounts = try modelContext.fetch(FetchDescriptor<AccountRecord>())
        var result = Dictionary(
            keepingFirst: accounts.map { ($0.id, $0.initialBalanceMinor) }
        )
        for summary in try modelContext.fetch(FetchDescriptor<DailySummaryRecord>()) {
            guard let opening = result[summary.accountId] else { continue }
            let afterIncome = try checkedAdd(opening, summary.incomeMinor)
            let afterExpense = try checkedSubtract(afterIncome, summary.expenseMinor)
            result[summary.accountId] = try checkedAdd(afterExpense, summary.transferMinor)
        }
        balanceCache = result
        return result
    }

    func dateBounds(accountIds: [UUID]?) async throws -> ClosedRange<Date>? {
        func edge(_ order: SortOrder) throws -> Date? {
            var descriptor = FetchDescriptor<TransactionRecord>(
                sortBy: [SortDescriptor(\.date, order: order)]
            )
            if let accountIds { descriptor.predicate = Self.transactionScope(accountIds) }
            descriptor.fetchLimit = 1
            return try modelContext.fetch(descriptor).first?.date
        }
        guard let oldest = try edge(.forward), let newest = try edge(.reverse) else { return nil }
        return oldest...newest
    }


    func all() async throws -> [Workspace] {
        try modelContext.fetch(
            FetchDescriptor<WorkspaceRecord>(sortBy: [SortDescriptor(\.sortOrder)])
        ).map {
            Workspace(
                id: $0.id, name: $0.name, icon: $0.icon,
                colorHex: UInt32($0.colorHex), sortOrder: $0.sortOrder
            )
        }
    }

    func save(_ workspace: Workspace) async throws {
        let workspaceId = workspace.id
        let existing = try modelContext.fetch(
            FetchDescriptor<WorkspaceRecord>(predicate: #Predicate { $0.id == workspaceId })
        ).first
        if let existing {
            existing.name = workspace.name
            existing.icon = workspace.icon
            existing.colorHex = Int(workspace.colorHex)
            existing.sortOrder = workspace.sortOrder
        } else {
            modelContext.insert(WorkspaceRecord(
                id: workspace.id, name: workspace.name, icon: workspace.icon,
                colorHex: Int(workspace.colorHex), sortOrder: workspace.sortOrder
            ))
            insertFallbackAccount(workspaceId: workspace.id)
        }
        try commit()
    }

    func deleteWorkspace(id: UUID) async throws {
        guard let record = try modelContext.fetch(
            FetchDescriptor<WorkspaceRecord>(predicate: #Predicate { $0.id == id })
        ).first else { return }
        guard try modelContext.fetchCount(FetchDescriptor<WorkspaceRecord>()) > 1 else {
            throw StoreError.lastWorkspace
        }

        let accounts = try modelContext.fetch(
            FetchDescriptor<AccountRecord>(predicate: #Predicate { $0.workspaceId == id })
        )
        for account in accounts { try purgeAccount(account, insertingFallback: false) }

        let budgets = try modelContext.fetch(
            FetchDescriptor<BudgetRecord>(predicate: #Predicate { $0.workspaceId == id })
        )
        for budget in budgets { modelContext.delete(budget) }

        let categories = try modelContext.fetch(
            FetchDescriptor<CategoryRecord>(predicate: #Predicate { $0.workspaceId == id })
        )
        for category in categories { modelContext.delete(category) }

        for subscription in try modelContext.fetch(FetchDescriptor<SubscriptionRecord>(predicate: #Predicate { $0.workspaceId == id })) { modelContext.delete(subscription) }
        for goal in try modelContext.fetch(FetchDescriptor<GoalRecord>(predicate: #Predicate { $0.workspaceId == id })) { modelContext.delete(goal) }
        for entry in try modelContext.fetch(FetchDescriptor<GoalEntryRecord>(predicate: #Predicate { $0.workspaceId == id })) { modelContext.delete(entry) }
        for template in try modelContext.fetch(FetchDescriptor<QuickTemplateRecord>(predicate: #Predicate { $0.workspaceId == id })) { modelContext.delete(template) }
        modelContext.delete(record)
        try commit()
    }


    func all(workspaceId: UUID?) async throws -> [Account] {
        var descriptor = FetchDescriptor<AccountRecord>(sortBy: [SortDescriptor(\.sortOrder)])
        if let workspaceId {
            descriptor.predicate = #Predicate { $0.workspaceId == workspaceId }
        }
        var records = try modelContext.fetch(descriptor)
        if sharedDescriptor == nil {
            let archived = try archivedWorkspaceIDs()
            try normalizeMainAccount(in: records.filter { !archived.contains($0.workspaceId) })
        } else {
            records.sort {
                if $0.sortOrder != $1.sortOrder { return $0.sortOrder < $1.sortOrder }
                return $0.id.uuidString < $1.id.uuidString
            }
        }
        return records.map {
            let currency = Currency(code: $0.currencyCode, minorUnitExponent: $0.currencyExponent)
            return Account(
                id: $0.id, workspaceId: $0.workspaceId,
                name: $0.name, iconAsset: $0.iconAsset,
                iconColorHex: UInt32($0.iconColorHex),
                imageData: $0.imageData,
                currency: currency,
                initialBalance: Money(amountMinor: $0.initialBalanceMinor, currency: currency),
                sortOrder: $0.sortOrder,
                includeInBalance: $0.includeInBalance,
                isMain: $0.isMain
            )
        }
    }

    func save(_ account: Account) async throws {
        let accountId = account.id
        let workspaceId = account.workspaceId
        let records = try modelContext.fetch(
            FetchDescriptor<AccountRecord>(
                predicate: #Predicate { $0.workspaceId == workspaceId },
                sortBy: [SortDescriptor(\.sortOrder)]
            )
        )
        let existing = records.first { $0.id == accountId }
        let anotherMainExists = records.contains { $0.id != accountId && $0.isMain }
        let shouldBeMain = account.isMain || !anotherMainExists
        if shouldBeMain {
            for record in records where record.id != accountId { record.isMain = false }
        }
        if let existing {
            existing.workspaceId = account.workspaceId
            existing.name = account.name
            existing.iconAsset = account.iconAsset
            existing.iconColorHex = Int(account.iconColorHex)
            existing.imageData = account.imageData
            existing.currencyCode = account.currency.code
            existing.currencyExponent = account.currency.minorUnitExponent
            existing.initialBalanceMinor = account.initialBalance.amountMinor
            existing.sortOrder = account.sortOrder
            existing.includeInBalance = account.includeInBalance
            existing.isMain = shouldBeMain
        } else {
            modelContext.insert(AccountRecord(
                id: account.id, workspaceId: account.workspaceId,
                name: account.name, iconAsset: account.iconAsset,
                iconColorHex: Int(account.iconColorHex),
                imageData: account.imageData,
                currencyCode: account.currency.code, currencyExponent: account.currency.minorUnitExponent,
                initialBalanceMinor: account.initialBalance.amountMinor, sortOrder: account.sortOrder,
                includeInBalance: account.includeInBalance, isMain: shouldBeMain
            ))
        }
        try commit()
    }

    func reorder(ids: [UUID]) async throws {
        let records = try modelContext.fetch(
            FetchDescriptor<AccountRecord>(predicate: #Predicate { ids.contains($0.id) })
        )
        let byId = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var didChange = false
        for (index, id) in ids.enumerated() {
            guard let record = byId[id], record.sortOrder != index else { continue }
            record.sortOrder = index
            didChange = true
        }
        guard didChange else { return }
        try commit()
    }

    func setMainAccount(id: UUID) async throws {
        let records = try modelContext.fetch(FetchDescriptor<AccountRecord>())
        guard let target = records.first(where: { $0.id == id }) else { return }
        for record in records where record.workspaceId == target.workspaceId {
            record.isMain = record.id == id
        }
        try commit()
    }

    func deleteAccount(id: UUID) async throws {
        guard let account = try modelContext.fetch(
            FetchDescriptor<AccountRecord>(predicate: #Predicate { $0.id == id })
        ).first else { return }
        try purgeAccount(account, insertingFallback: true)
        try commit()
    }

    private func purgeAccount(_ account: AccountRecord, insertingFallback: Bool) throws {
        let id = account.id
        let workspaceId = account.workspaceId
        let siblings = try modelContext.fetch(
            FetchDescriptor<AccountRecord>(
                predicate: #Predicate { $0.workspaceId == workspaceId },
                sortBy: [SortDescriptor(\.sortOrder)]
            )
        ).filter { $0.id != id }

        let owned = try modelContext.fetch(
            FetchDescriptor<TransactionRecord>(predicate: #Predicate { $0.accountId == id })
        )
        for record in owned {
            try applyDeltas(summaryDeltas(for: mapTransaction(record), sign: -1))
            modelContext.delete(record)
        }
        let incoming = try modelContext.fetch(
            FetchDescriptor<TransactionRecord>(predicate: #Predicate { $0.transferToAccountId == id })
        )
        for record in incoming {
            try applyDeltas(summaryDeltas(for: mapTransaction(record), sign: -1))
            modelContext.delete(record)
        }
        let recurring = try modelContext.fetch(
            FetchDescriptor<RecurringRuleRecord>(predicate: #Predicate {
                $0.accountId == id || $0.transferToAccountId == id
            })
        )
        for record in recurring { modelContext.delete(record) }
        for template in try modelContext.fetch(FetchDescriptor<QuickTemplateRecord>(predicate: #Predicate { $0.accountId == id })) {
            modelContext.delete(template)
        }
        modelContext.delete(account)

        guard insertingFallback else { return }
        if siblings.isEmpty {
            insertFallbackAccount(workspaceId: workspaceId)
        } else if account.isMain || !siblings.contains(where: \.isMain) {
            siblings.first?.isMain = true
        }
    }

    private func insertFallbackAccount(workspaceId: UUID) {
        let id = workspaceId == Workspace.defaultId ? Account.defaultCashId : UUID()
        modelContext.insert(AccountRecord(
            id: id, workspaceId: workspaceId,
            name: "Cash", iconAsset: "banknote.fill", iconColorHex: 0x2FA84C,
            currencyCode: "PLN", currencyExponent: 2,
            initialBalanceMinor: 0, sortOrder: 0, isMain: true
        ))
    }

    func transactionCount(accountId: UUID) async throws -> Int {
        try modelContext.fetchCount(
            FetchDescriptor<TransactionRecord>(
                predicate: #Predicate { $0.accountId == accountId || $0.transferToAccountId == accountId }
            )
        )
    }


    func all(workspaceId: UUID?) async throws -> [Category] {
        var descriptor = FetchDescriptor<CategoryRecord>(sortBy: [
            SortDescriptor(\.sortOrder), SortDescriptor(\.name),
        ])
        if let workspaceId {
            descriptor.predicate = #Predicate {
                $0.workspaceId == nil || $0.workspaceId == workspaceId
            }
        }
        let records = try modelContext.fetch(descriptor)
        if sharedDescriptor == nil {
            let archived = try archivedWorkspaceIDs()
            let repairable = records.filter { $0.workspaceId.map { !archived.contains($0) } ?? true }
            let byId = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var repairedParents: [UUID: UUID] = [:]
            for record in repairable {
                var visited: Set<UUID> = [record.id]
                var next = record.parentId
                while let id = next, visited.insert(id).inserted, let ancestor = byId[id] {
                    if ancestor.parentId == nil {
                        repairedParents[record.id] = ancestor.id
                        break
                    }
                    next = ancestor.parentId
                }
            }
            var repaired = false
            for record in repairable where record.parentId != repairedParents[record.id] {
                record.parentId = repairedParents[record.id]
                repaired = true
            }
            if repaired { try commit() }
        }
        return records.map {
            Category(
                id: $0.id, workspaceId: $0.workspaceId,
                name: $0.name,
                icon: $0.icon,
                colorHex: UInt32($0.colorHex),
                parentId: $0.parentId, key: $0.key.isEmpty ? nil : $0.key,
                sortOrder: $0.sortOrder, isSystem: $0.isSystem,
                kind: CategoryKind(rawValue: $0.kindRaw) ?? .expense,
                imageData: $0.imageData ?? BundledBrandLogos.data(for: $0.name),
                group: $0.group
            )
        }
    }

    func save(_ category: Category) async throws {
        let categoryId = category.id
        if let parentId = category.parentId {
            guard parentId != categoryId,
                  let parent = try modelContext.fetch(
                      FetchDescriptor<CategoryRecord>(predicate: #Predicate { $0.id == parentId })
                  ).first,
                  parent.parentId == nil,
                  parent.workspaceId == nil || parent.workspaceId == category.workspaceId,
                  try modelContext.fetchCount(
                      FetchDescriptor<CategoryRecord>(predicate: #Predicate { $0.parentId == categoryId })
                  ) == 0
            else { throw StoreError.categoryDepth }
        }
        let existing = try modelContext.fetch(
            FetchDescriptor<CategoryRecord>(predicate: #Predicate { $0.id == categoryId })
        ).first
        if let existing {
            existing.workspaceId = category.workspaceId
            existing.name = category.name
            existing.icon = category.icon
            existing.colorHex = Int(category.colorHex)
            existing.parentId = category.parentId
            existing.key = category.key
            existing.sortOrder = category.sortOrder
            existing.isSystem = category.isSystem
            existing.kindRaw = category.kind.rawValue
            existing.imageData = category.imageData
            let previousGroup = existing.groupId
            existing.group = category.parentId == nil ? category.group : nil
            if let previousGroup, previousGroup != existing.groupId { try deleteBudgets(ofEmptyGroup: previousGroup) }
        } else {
            modelContext.insert(CategoryRecord(
                id: category.id, workspaceId: category.workspaceId,
                name: category.name, icon: category.icon,
                colorHex: Int(category.colorHex), parentId: category.parentId,
                key: category.key, sortOrder: category.sortOrder,
                isSystem: category.isSystem, kindRaw: category.kind.rawValue,
                imageData: category.imageData, group: category.group
            ))
        }
        try commit()
    }

    func saveGroup(_ group: CategoryGroup, members: Set<UUID>, workspaceId: UUID) async throws {
        var replaced: Set<UUID> = [group.id]
        for record in try modelContext.fetch(FetchDescriptor<CategoryRecord>())
            where record.workspaceId == nil || record.workspaceId == workspaceId {
            if members.contains(record.id), record.parentId == nil, !record.isSystem {
                if let previous = record.groupId { replaced.insert(previous) }
                if record.group != group { record.group = group }
            } else if record.groupId == group.id {
                record.group = nil
            }
        }
        for id in replaced { try deleteBudgets(ofEmptyGroup: id) }
        try commit()
    }

    private func deleteBudgets(ofEmptyGroup id: UUID) throws {
        guard try !modelContext.fetch(FetchDescriptor<CategoryRecord>()).contains(where: { $0.groupId == id }) else { return }
        for budget in try modelContext.fetch(FetchDescriptor<BudgetRecord>(predicate: #Predicate { $0.categoryId == id })) {
            modelContext.delete(budget)
        }
    }

    func deleteCategory(id: UUID) async throws {
        guard id != Category.uncategorizedId else { throw StoreError.systemCategory }
        guard let record = try modelContext.fetch(
            FetchDescriptor<CategoryRecord>(predicate: #Predicate { $0.id == id })
        ).first else { return }
        guard !record.isSystem else { throw StoreError.systemCategory }

        let affected = try modelContext.fetch(FetchDescriptor<TransactionRecord>())
            .filter { $0.categoryId == id || $0.subcategoryId == id }
        for tx in affected {
            if tx.categoryId == id {
                tx.categoryId = Category.uncategorizedId
                tx.subcategoryId = nil
            } else if tx.subcategoryId == id {
                tx.subcategoryId = nil
            }
            tx.categorizationSourceRaw = CategorizationSource.userTransactionOverride.rawValue
            tx.categorizationConfidenceRaw = CategorizationConfidence.high.rawValue
        }

        for template in try every(QuickTemplateRecord.self) {
            if template.categoryId == id {
                template.categoryId = Category.uncategorizedId
                template.subcategoryId = nil
            } else if template.subcategoryId == id {
                template.subcategoryId = nil
            }
        }

        let children = try modelContext.fetch(
            FetchDescriptor<CategoryRecord>(predicate: #Predicate { $0.parentId == id })
        )
        for child in children {
            child.parentId = record.parentId
            child.group = record.parentId == nil ? record.group : nil
        }

        let budgets = try modelContext.fetch(
            FetchDescriptor<BudgetRecord>(predicate: #Predicate { $0.categoryId == id })
        )
        for budget in budgets { modelContext.delete(budget) }

        if CategorySeed.ids.contains(id) {
            try markSeedCategoryDeleted(id)
        }
        let group = record.groupId
        record.group = nil
        if let group { try deleteBudgets(ofEmptyGroup: group) }
        modelContext.delete(record)
        try commit()
    }

    func transactionCount(categoryId: UUID) async throws -> Int {
        try modelContext.fetch(FetchDescriptor<TransactionRecord>())
            .count { $0.categoryId == categoryId || $0.subcategoryId == categoryId }
    }


    func allMerchants() async throws -> [Merchant] {
        try modelContext.fetch(FetchDescriptor<MerchantRecord>(sortBy: [SortDescriptor(\.canonicalName)]))
            .map { Merchant(id: $0.id, canonicalName: $0.canonicalName, aliases: $0.aliases) }
    }

    func allMerchantCategoryRules() async throws -> [MerchantCategoryRule] {
        try modelContext.fetch(FetchDescriptor<MerchantCategoryRuleRecord>())
            .map(mapMerchantRule)
    }

    func saveMerchantCategoryRule(
        merchantId: UUID,
        categoryId: UUID,
        subcategoryId: UUID?,
        createdAt: Date
    ) async throws {
        let records = try modelContext.fetch(FetchDescriptor<MerchantCategoryRuleRecord>())
        if let existing = records.first(where: { $0.merchantId == merchantId }) {
            existing.categoryId = categoryId
            existing.subcategoryId = subcategoryId
            existing.sourceRaw = CategorizationSource.userMerchantRule.rawValue
            existing.createdAt = createdAt
        } else {
            modelContext.insert(MerchantCategoryRuleRecord(
                id: UUID(), merchantId: merchantId, categoryId: categoryId,
                subcategoryId: subcategoryId,
                sourceRaw: CategorizationSource.userMerchantRule.rawValue,
                createdAt: createdAt
            ))
        }
        try commit()
    }

    func deleteMerchantCategoryRule(merchantId: UUID) async throws {
        for record in try modelContext.fetch(FetchDescriptor<MerchantCategoryRuleRecord>())
            where record.merchantId == merchantId {
            modelContext.delete(record)
        }
        try commit()
    }

    func budgets(workspaceId: UUID? = nil) async throws -> [Budget] {
        var descriptor = FetchDescriptor<BudgetRecord>()
        if let workspaceId {
            descriptor.predicate = #Predicate { $0.workspaceId == workspaceId }
        }
        return try modelContext.fetch(descriptor).map {
            Budget(
                id: $0.id,
                workspaceId: $0.workspaceId,
                categoryId: $0.categoryId,
                limit: Money(
                    amountMinor: $0.limitMinor,
                    currency: Currency(code: $0.currencyCode, minorUnitExponent: $0.currencyExponent)
                ),
                rollover: $0.rollover
            )
        }
    }

    func saveBudget(_ budget: Budget) async throws {
        let budgetId = budget.id
        let existing = try modelContext.fetch(
            FetchDescriptor<BudgetRecord>(predicate: #Predicate { $0.id == budgetId })
        ).first
        if let existing {
            existing.workspaceId = budget.workspaceId
            existing.categoryId = budget.categoryId
            existing.limitMinor = budget.limit.amountMinor
            existing.currencyCode = budget.limit.currency.code
            existing.currencyExponent = budget.limit.currency.minorUnitExponent
            existing.rollover = budget.rollover
        } else {
            modelContext.insert(BudgetRecord(
                id: budget.id,
                workspaceId: budget.workspaceId,
                categoryId: budget.categoryId,
                limitMinor: budget.limit.amountMinor,
                currencyCode: budget.limit.currency.code,
                currencyExponent: budget.limit.currency.minorUnitExponent,
                rollover: budget.rollover
            ))
        }
        try commit()
    }

    func deleteBudget(id: UUID) async throws {
        guard let record = try modelContext.fetch(
            FetchDescriptor<BudgetRecord>(predicate: #Predicate { $0.id == id })
        ).first else { return }
        modelContext.delete(record)
        try commit()
    }


    func all() async throws -> [RecurringRule] {
        try modelContext.fetch(FetchDescriptor<RecurringRuleRecord>()).map(mapRule)
    }

    func save(_ rule: RecurringRule) async throws {
        let ruleId = rule.id
        let existing = try modelContext.fetch(
            FetchDescriptor<RecurringRuleRecord>(predicate: #Predicate { $0.id == ruleId })
        ).first
        let scheduleKind: Int
        let day: Int
        let month: Int
        switch rule.schedule {
        case .monthly(let scheduledDay):
            scheduleKind = 0
            day = scheduledDay
            month = 1
        case .yearly(let scheduledMonth, let scheduledDay):
            scheduleKind = 1
            day = scheduledDay
            month = scheduledMonth
        }
        var transferTo: UUID?
        if case .transfer(let to) = rule.kind { transferTo = to }
        if let existing {
            existing.name = rule.name
            existing.amountMinor = rule.money.amountMinor
            existing.currencyCode = rule.money.currency.code
            existing.currencyExponent = rule.money.currency.minorUnitExponent
            existing.kindRaw = kindRaw(rule.kind)
            existing.transferToAccountId = transferTo
            existing.accountId = rule.accountId
            existing.categoryId = rule.categoryId
            existing.comment = rule.comment
            existing.monthlyDay = day
            existing.nextFireDate = rule.nextFireDate
            existing.scheduleKindRaw = scheduleKind
            existing.scheduleMonth = month
        } else {
            modelContext.insert(RecurringRuleRecord(
                id: rule.id, name: rule.name, amountMinor: rule.money.amountMinor,
                currencyCode: rule.money.currency.code, currencyExponent: rule.money.currency.minorUnitExponent,
                kindRaw: kindRaw(rule.kind), transferToAccountId: transferTo,
                accountId: rule.accountId, categoryId: rule.categoryId, comment: rule.comment,
                monthlyDay: day, nextFireDate: rule.nextFireDate,
                scheduleKindRaw: scheduleKind, scheduleMonth: month
            ))
        }
        try commit()
    }

    func due(asOf date: Date) async throws -> [RecurringRule] {
        let descriptor = FetchDescriptor<RecurringRuleRecord>(
            predicate: #Predicate { $0.nextFireDate <= date }
        )
        return try modelContext.fetch(descriptor).map(mapRule)
    }

    @discardableResult
    func runRecurring(asOf date: Date, calendar: Calendar = .current) async throws -> Int {
        var calendar = calendar
        if let sharedDescriptor {
            calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: sharedDescriptor.timeZone) ?? TimeZone(secondsFromGMT: 0)!
        }
        let dueRecords = try modelContext.fetch(
            FetchDescriptor<RecurringRuleRecord>(
                predicate: #Predicate { $0.nextFireDate <= date }
            )
        )
        guard !dueRecords.isEmpty else { return 0 }

        do {
            var created = 0
            var deltas: [SummaryAggregator.Delta] = []
            let archivedAccounts = try archivedAccountIDs()
        for record in dueRecords where !archivedAccounts.contains(record.accountId) {
                let rule = mapRule(record)
                let result = RecurringEngine.generate(rule: rule, asOf: date, calendar: calendar)
                for item in result.generated {
                    var transaction = item.transaction
                    if sharedDescriptor != nil {
                        transaction = Transaction(
                            id: SharedIdentity.occurrence(rule: rule.id, date: transaction.date, calendar: calendar),
                            money: transaction.money, kind: transaction.kind, date: transaction.date,
                            accountId: transaction.accountId, categoryId: transaction.categoryId,
                            comment: transaction.comment, needsReview: transaction.needsReview,
                            recurringRuleId: rule.id
                        )
                        let key = "Transaction:" + transaction.id.uuidString.lowercased()
                        if try modelContext.fetch(FetchDescriptor<SharedSyncRecord>(predicate: #Predicate { $0.key == key })).first != nil { continue }
                    }
                    modelContext.insert(makeRecord(transaction))
                    deltas.append(contentsOf: summaryDeltas(for: transaction))
                    created += 1
                }
                record.nextFireDate = result.updatedRule.nextFireDate
            }
            try applyDeltasBatched(deltas)
            try commit()
            return created
        } catch {
            modelContext.rollback()
            balanceCache = nil
            throw error
        }
    }

    private func liveSharedIDs() throws -> LiveSharedIDs {
        LiveSharedIDs(try modelContext.fetch(FetchDescriptor<SharedSyncRecord>()))
    }

    private func importPlan(_ original: ImportPlan, scopedTo workspaceId: UUID) throws -> ImportPlan {
        var plan = original
        if let descriptor = sharedDescriptor {
            plan = try plan.namespaced(for: descriptor.id)
            let sharedIDs = try liveSharedIDs()
            for index in plan.rows.indices {
                plan.rows[index].sourceId = plan.rows[index].sourceId.map { sharedIDs.live($0, kind: "Transaction") }
            }
        }
        let allAccounts = try modelContext.fetch(FetchDescriptor<AccountRecord>())
        let allCategories = try modelContext.fetch(FetchDescriptor<CategoryRecord>())
        let allTransactions = try modelContext.fetch(FetchDescriptor<TransactionRecord>())
        let allRules = try modelContext.fetch(FetchDescriptor<RecurringRuleRecord>())

        let ownedAccountIds = Set(allAccounts.lazy.filter { $0.workspaceId == workspaceId }.map(\.id))
        let visibleCategoryIds = Set(allCategories.lazy.filter {
            $0.workspaceId == nil || $0.workspaceId == workspaceId
        }.map(\.id))
        let allAccountIds = Set(allAccounts.map(\.id))
        let allCategoryIds = Set(allCategories.map(\.id))
        let scopedTransactionIds = Set(allTransactions.lazy.filter {
            ownedAccountIds.contains($0.accountId)
                || $0.transferToAccountId.map(ownedAccountIds.contains) == true
        }.map(\.id))
        let allTransactionIds = Set(allTransactions.map(\.id))
        let scopedRuleIds = Set(allRules.lazy.filter { ownedAccountIds.contains($0.accountId) }.map(\.id))
        let allRuleIds = Set(allRules.map(\.id))

        var walletIds: [UUID: UUID] = [:]
        for wallet in plan.wallets where allAccountIds.contains(wallet.id)
            && !ownedAccountIds.contains(wallet.id) {
            walletIds[wallet.id] = SharedIdentity.uuid("import-account:\(workspaceId):\(wallet.id)")
        }
        var categoryIds: [UUID: UUID] = [:]
        for category in plan.categories where allCategoryIds.contains(category.id)
            && !visibleCategoryIds.contains(category.id) {
            categoryIds[category.id] = SharedIdentity.uuid("import-category:\(workspaceId):\(category.id)")
        }
        var transactionIds: [UUID: UUID] = [:]
        for row in plan.rows {
            guard let id = row.sourceId,
                  allTransactionIds.contains(id), !scopedTransactionIds.contains(id) else { continue }
            transactionIds[id] = SharedIdentity.uuid("import-transaction:\(workspaceId):\(id)")
        }
        var ruleIds: [UUID: UUID] = [:]
        for rule in plan.recurringRules where allRuleIds.contains(rule.id)
            && !scopedRuleIds.contains(rule.id) {
            ruleIds[rule.id] = SharedIdentity.uuid("import-rule:\(workspaceId):\(rule.id)")
        }

        plan.wallets = plan.wallets.map { wallet in
            var copy = wallet
            copy.id = walletIds[wallet.id] ?? wallet.id
            return copy
        }
        plan.categories = plan.categories.map { category in
            var copy = category
            copy.id = categoryIds[category.id] ?? category.id
            copy.parentId = category.parentId.map { categoryIds[$0] ?? $0 }
            return copy
        }
        let importedAccountIds = Set(plan.wallets.map(\.id))
        let importedCategoryIds = Set(plan.categories.map(\.id))
        plan.rows = plan.rows.map { row in
            var copy = row
            copy.sourceId = row.sourceId.map { transactionIds[$0] ?? $0 }
            copy.walletId = row.walletId.flatMap { id in
                walletIds[id] ?? (ownedAccountIds.contains(id) || importedAccountIds.contains(id) ? id : nil)
            }
            copy.destinationWalletId = row.destinationWalletId.flatMap { id in
                walletIds[id] ?? (ownedAccountIds.contains(id) || importedAccountIds.contains(id) ? id : nil)
            }
            copy.categoryId = row.categoryId.flatMap { id in
                categoryIds[id] ?? (visibleCategoryIds.contains(id) || importedCategoryIds.contains(id) ? id : nil)
            }
            return copy
        }
        plan.recurringRules = plan.recurringRules.map { rule in
            var copy = rule
            copy.id = ruleIds[rule.id] ?? rule.id
            copy.walletId = walletIds[rule.walletId] ?? rule.walletId
            copy.categoryId = rule.categoryId.flatMap { categoryIds[$0] ?? $0 }
            if case .transfer(let destinationId) = rule.kind {
                copy.kind = .transfer(toAccountId: walletIds[destinationId] ?? destinationId)
            }
            return copy
        }
        return plan
    }

    func resolve(plan originalPlan: ImportPlan, workspaceId: UUID = Workspace.defaultId) async throws -> ImportPlan {
        let plan = try importPlan(originalPlan, scopedTo: workspaceId)
        let existingAccounts = try modelContext.fetch(
            FetchDescriptor<AccountRecord>(predicate: #Predicate { $0.workspaceId == workspaceId })
        )
        let accountIds = Set(existingAccounts.map(\.id))
        let existingCategories = try modelContext.fetch(
            FetchDescriptor<CategoryRecord>(predicate: #Predicate {
                $0.workspaceId == nil || $0.workspaceId == workspaceId
            })
        )
        let existingTransactions = try modelContext.fetch(FetchDescriptor<TransactionRecord>())
            .filter {
                accountIds.contains($0.accountId)
                    || $0.transferToAccountId.map(accountIds.contains) == true
            }
        let existingRules = try modelContext.fetch(FetchDescriptor<RecurringRuleRecord>())
            .filter { accountIds.contains($0.accountId) }
        let accountNames = Set(existingAccounts.map { $0.name.lowercased() })
        let categoryNames = Set(existingCategories.map { $0.name.lowercased() })
        let categoriesById = Dictionary(existingCategories.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let categoryIds = Set(existingCategories.map(\.id))
        let ruleIds = Set(existingRules.map(\.id))
        let duplicates = ImportDuplicateIndex(existingTransactions)

        func existingRecord(for row: ImportedRow) -> TransactionRecord? {
            duplicates.record(for: row)
        }

        let uncategorizedName = categoriesById[Category.uncategorizedId]?.name
        func needsCategoryAssignment(_ row: ImportedRow, record: TransactionRecord) -> Bool {
            if let explicitId = row.categoryId, let category = categoriesById[explicitId],
               (category.parentId ?? category.id) != Category.uncategorizedId,
               record.categoryId == nil || record.categoryId == Category.uncategorizedId {
                return true
            }
            guard let suggestedName = row.categoryName,
                  uncategorizedName.map({ suggestedName.caseInsensitiveCompare($0) != .orderedSame }) ?? true
            else { return false }
            guard let currentId = record.categoryId,
                  currentId != Category.uncategorizedId else { return true }
            guard row.suggestedCategoryParentName != nil,
                  let current = categoriesById[currentId],
                  current.parentId == Category.uncategorizedId else { return false }
            return current.name.caseInsensitiveCompare(suggestedName) != .orderedSame
        }

        var resolved = plan
        let mismatches = Self.currencyMismatches(
            in: plan.rows,
            accounts: existingAccounts,
            importedWallets: plan.wallets,
            adoptable: Self.untouchedPlaceholder(in: existingAccounts, transactions: existingTransactions)
        )
        if !mismatches.isEmpty {
            let rejected = Set(mismatches.map(\.index))
            resolved.rows = plan.rows.enumerated().filter { !rejected.contains($0.offset) }.map(\.element)
            resolved.problems = (plan.problems + mismatches.map { ($0.line, $0.reason) })
                .sorted { $0.line < $1.line }
        }
        let ruleMismatches = Self.recurringCurrencyMismatches(
            in: plan.recurringRules, accounts: existingAccounts, importedWallets: plan.wallets
        )
        if !ruleMismatches.isEmpty {
            let rejected = Set(ruleMismatches.map(\.index))
            resolved.recurringRules = plan.recurringRules.enumerated()
                .filter { !rejected.contains($0.offset) }.map(\.element)
            resolved.problems += ruleMismatches.map { ($0.line, $0.reason) }
        }
        let rows = resolved.rows
        let accountNamesById = Dictionary(existingAccounts.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let keyMatched = Set(rows.indices.filter { existingRecord(for: rows[$0]) != nil })
        let captured = CapturedExpenseMatcher.matches(
            rows: rows, keyMatched: keyMatched, records: existingTransactions,
            accountNames: accountNamesById, calendar: accountingCalendar
        )
        let duplicateRows = keyMatched.union(captured.keys)
        if plan.wallets.isEmpty {
            var seenWallets = Set<String>()
            resolved.newWallets = rows.indices.filter { !duplicateRows.contains($0) }.map { rows[$0] }
                .flatMap { [$0.walletName, $0.destinationWalletName].compactMap { $0 } }
                .filter { !accountNames.contains($0.lowercased()) && seenWallets.insert($0.lowercased()).inserted }
        } else {
            resolved.newWallets = plan.wallets.filter { !accountIds.contains($0.id) }.map(\.name)
        }
        if plan.categories.isEmpty {
            var seenNeededCategoryNames = Set<String>()
            let neededCategoryNames = rows.indices.flatMap { index -> [String] in
                let row = rows[index]
                guard row.suggestedCategoryParentName == nil, captured[index] == nil else { return [] }
                if let record = existingRecord(for: row),
                   !needsCategoryAssignment(row, record: record) {
                    return []
                }
                return [row.categoryParentName, row.categoryName].compactMap { $0 }
            }.filter { seenNeededCategoryNames.insert($0.lowercased()).inserted }
            resolved.newCategories = neededCategoryNames.filter {
                !categoryNames.contains($0.lowercased())
            }
        } else {
            resolved.newCategories = plan.categories.filter { !categoryIds.contains($0.id) }.map(\.name)
        }
        resolved.categoryAssignmentCount = rows.count { row in
            guard let record = existingRecord(for: row) else { return false }
            return needsCategoryAssignment(row, record: record)
        }
        resolved.newRecurringRules = resolved.recurringRules.count { !ruleIds.contains($0.id) }
        resolved.duplicateCount = duplicateRows.count
        resolved.statementBalanceAccountName = nil

        if let balances = plan.statementBalances,
           balances.matches(rows: plan.rows),
           let firstWalletName = plan.rows.first?.walletName,
           let lastStatementDate = plan.rows.map(\.date).max(),
           plan.rows.allSatisfy({
               $0.walletName.caseInsensitiveCompare(firstWalletName) == .orderedSame
                   && $0.destinationWalletName == nil
           }) {
            let requestedAccount = existingAccounts.first {
                $0.name.caseInsensitiveCompare(firstWalletName) == .orderedSame
            }
            let statementKeys = Set(plan.rows.map {
                TransactionImporter.normalizedImportKey(
                    $0.importKey, ignoringWallet: $0.deduplicationIgnoresWallet
                )
            })
            let ignoresWallet = plan.rows.allSatisfy(\.deduplicationIgnoresWallet)
            let duplicateAccountCounts = existingTransactions.reduce(into: [UUID: Int]()) { counts, record in
                guard let key = record.importKey else { return }
                let comparable = TransactionImporter.normalizedImportKey(
                    key, ignoringWallet: ignoresWallet
                )
                guard statementKeys.contains(comparable) else { return }
                counts[record.accountId, default: 0] += 1
            }
            let accountWithMostStatementRows = duplicateAccountCounts.max { $0.value < $1.value }
                .flatMap { match in existingAccounts.first { $0.id == match.key } }
            let requestedHasStatementRows = requestedAccount.map {
                duplicateAccountCounts[$0.id, default: 0] > 0
            } ?? false
            let account = requestedHasStatementRows || duplicateAccountCounts.isEmpty
                ? requestedAccount
                : accountWithMostStatementRows

            if let account {
                if account.name.caseInsensitiveCompare(firstWalletName) != .orderedSame {
                    resolved.rows = resolved.rows.map { row in
                        var updated = row
                        updated.walletName = account.name
                        return updated
                    }
                    resolved.newWallets.removeAll {
                        $0.caseInsensitiveCompare(firstWalletName) == .orderedSame
                    }
                }
                let calendar = accountingCalendar
                let cutoff = calendar.date(
                    byAdding: .day, value: 1, to: calendar.startOfDay(for: lastStatementDate)
                ) ?? lastStatementDate
                let existingEffect = try existingTransactions.reduce(0) { result, record in
                    guard record.date < cutoff else { return result }
                    let transaction = mapTransaction(record)
                    return try checkedAdd(
                        result,
                        SummaryAggregator.balanceEffect(of: transaction, on: account.id)
                    )
                }
                let newEffect = try rows.indices.reduce(0) { result, index in
                    let row = rows[index]
                    guard row.date < cutoff, !duplicateRows.contains(index) else { return result }
                    let amount = row.money.magnitudeMinor
                    switch row.kind {
                    case .expense, .transfer: return try checkedSubtract(result, amount)
                    case .income: return try checkedAdd(result, amount)
                    case .adjustment: return try checkedAdd(result, row.money.amountMinor)
                    }
                }
                let withoutExisting = try checkedSubtract(
                    balances.closing.amountMinor,
                    existingEffect
                )
                let requiredInitialBalance = try checkedSubtract(withoutExisting, newEffect)
                if account.currencyCode == balances.opening.currency.code,
                   account.currencyExponent == balances.opening.currency.minorUnitExponent,
                   account.initialBalanceMinor != requiredInitialBalance {
                    resolved.statementBalanceAccountName = account.name
                }
            } else {
                resolved.statementBalanceAccountName = firstWalletName
            }
        }
        return resolved
    }

    static func untouchedPlaceholder(
        in accounts: [AccountRecord], transactions: [TransactionRecord]
    ) -> AccountRecord? {
        guard accounts.count == 1, transactions.isEmpty, let only = accounts.first,
              only.name == "Cash", only.currencyCode == "PLN", only.currencyExponent == 2,
              only.initialBalanceMinor == 0, only.iconAsset == "banknote.fill" else { return nil }
        return only
    }

    static func currencyMismatches(
        in rows: [ImportedRow], accounts: [AccountRecord],
        importedWallets: [ImportedWallet] = [], adoptable: AccountRecord?
    ) -> [(index: Int, line: Int, reason: String)] {
        var currencies: [String: (name: String, currency: Currency)] = [:]
        var currenciesById: [UUID: (name: String, currency: Currency)] = [:]
        for account in accounts where account !== adoptable {
            let value = (account.name, Currency(code: account.currencyCode, minorUnitExponent: account.currencyExponent))
            currencies[account.name.lowercased()] = value
            currenciesById[account.id] = value
        }
        for wallet in importedWallets where currenciesById[wallet.id] == nil {
            currenciesById[wallet.id] = (wallet.name, wallet.currency)
        }
        var result: [(index: Int, line: Int, reason: String)] = []
        for (index, row) in rows.enumerated() {
            let currency = row.money.currency
            let arriving = row.arrivingMoney.currency
            var targets: [(id: UUID?, name: String, currency: Currency)] = [(row.walletId, row.walletName, currency)]
            if let destinationName = row.destinationWalletName {
                targets.append((row.destinationWalletId, destinationName, arriving))
            } else if let destinationId = row.destinationWalletId {
                targets.append((destinationId, "", arriving))
            }
            let known = targets.compactMap { target -> (name: String, currency: Currency, expected: Currency)? in
                let found = target.id.flatMap { currenciesById[$0] }
                    ?? (target.id == nil ? currencies[target.name.lowercased()] : nil)
                return found.map { ($0.name, $0.currency, target.currency) }
            }
            if let clash = known.first(where: { $0.currency != $0.expected }) {
                let reason = clash.currency.code != clash.expected.code
                    ? "\(clash.expected.code) doesn't match “\(clash.name)”, which is in \(clash.currency.code)"
                    : "\(clash.expected.code) precision doesn't match “\(clash.name)”"
                result.append((index, row.line, reason))
                continue
            }
            for target in targets where target.id == nil && currencies[target.name.lowercased()] == nil {
                currencies[target.name.lowercased()] = (target.name, target.currency)
            }
        }
        return result
    }

    private static func recurringCurrencyMismatches(
        in rules: [ImportedRecurringRule], accounts: [AccountRecord], importedWallets: [ImportedWallet]
    ) -> [(index: Int, line: Int, reason: String)] {
        let rows = rules.map { rule -> ImportedRow in
            let destination: UUID?
            if case .transfer(let id) = rule.kind { destination = id } else { destination = nil }
            return ImportedRow(
                sourceId: rule.id, date: rule.nextFireDate, kind: rule.kind, money: rule.money,
                walletName: rule.name, walletId: rule.walletId,
                destinationWalletName: nil, destinationWalletId: destination,
                categoryName: nil, comment: rule.comment, importKey: "rule:\(rule.id)"
            )
        }
        return currencyMismatches(
            in: rows, accounts: accounts, importedWallets: importedWallets, adoptable: nil
        ).map { mismatch in
            (mismatch.index, mismatch.line, "Recurring rule “\(rules[mismatch.index].name)”: \(mismatch.reason)")
        }
    }

    @discardableResult
    func apply(
        plan originalPlan: ImportPlan,
        workspaceId: UUID = Workspace.defaultId
    ) async throws -> ImportResult {
        do {
            return try await performApply(plan: originalPlan, workspaceId: workspaceId)
        } catch {
            modelContext.rollback()
            balanceCache = nil
            throw error
        }
    }

    private func performApply(
        plan originalPlan: ImportPlan,
        workspaceId: UUID
    ) async throws -> ImportResult {
        var plan = try importPlan(originalPlan, scopedTo: workspaceId)
        var accountRecords = try modelContext.fetch(
            FetchDescriptor<AccountRecord>(predicate: #Predicate { $0.workspaceId == workspaceId })
        )
        let initialAccountIds = Set(accountRecords.map(\.id))
        let scopedTransactions = try modelContext.fetch(FetchDescriptor<TransactionRecord>())
            .filter {
                initialAccountIds.contains($0.accountId)
                    || $0.transferToAccountId.map(initialAccountIds.contains) == true
            }
        let rejectedRows = Self.currencyMismatches(
            in: plan.rows, accounts: accountRecords, importedWallets: plan.wallets,
            adoptable: Self.untouchedPlaceholder(in: accountRecords, transactions: scopedTransactions)
        )
        let rejectedRowIndexes = Set(rejectedRows.map(\.index))
        plan.rows = plan.rows.enumerated().filter { !rejectedRowIndexes.contains($0.offset) }.map(\.element)
        let rejectedRules = Self.recurringCurrencyMismatches(
            in: plan.recurringRules, accounts: accountRecords, importedWallets: plan.wallets
        )
        let rejectedRuleIndexes = Set(rejectedRules.map(\.index))
        plan.recurringRules = plan.recurringRules.enumerated()
            .filter { !rejectedRuleIndexes.contains($0.offset) }.map(\.element)

        var placeholder = Self.untouchedPlaceholder(in: accountRecords, transactions: scopedTransactions)
        var replacesPlaceholder = false
        if let untouched = placeholder {
            let targetsPlaceholder = plan.rows.contains {
                $0.walletName.caseInsensitiveCompare(untouched.name) == .orderedSame
                    || $0.destinationWalletName?.caseInsensitiveCompare(untouched.name) == .orderedSame
            }
            if !plan.wallets.isEmpty || (!plan.rows.isEmpty && !targetsPlaceholder) {
                modelContext.delete(untouched)
                accountRecords.removeAll()
                placeholder = nil
                replacesPlaceholder = true
            }
        }

        var accountsByName: [String: AccountRecord] = [:]
        var accountsById: [UUID: AccountRecord] = [:]
        for record in accountRecords {
            accountsByName[record.name.lowercased()] = record
            accountsById[record.id] = record
        }
        var categoriesByName: [String: CategoryRecord] = [:]
        var categoriesById: [UUID: CategoryRecord] = [:]
        var rootsByName: [String: CategoryRecord] = [:]
        var childrenByParent: [UUID: [String: CategoryRecord]] = [:]
        func index(_ record: CategoryRecord) {
            categoriesByName[record.name.lowercased()] = record
            categoriesById[record.id] = record
            if let parentId = record.parentId {
                childrenByParent[parentId, default: [:]][record.name.lowercased()] = record
            } else {
                rootsByName[record.name.lowercased()] = record
            }
        }
        for record in try modelContext.fetch(
            FetchDescriptor<CategoryRecord>(predicate: #Predicate {
                $0.workspaceId == nil || $0.workspaceId == workspaceId
            })
        ) {
            index(record)
        }
        let userRules = try modelContext.fetch(FetchDescriptor<MerchantCategoryRuleRecord>())
            .map(mapMerchantRule)
        let scopedCategories = categoriesById.values.map {
            Category(id: $0.id, workspaceId: $0.workspaceId, name: $0.name, icon: $0.icon,
                     colorHex: UInt32($0.colorHex), parentId: $0.parentId, key: $0.key,
                     sortOrder: $0.sortOrder, isSystem: $0.isSystem,
                     kind: CategoryKind(rawValue: $0.kindRaw) ?? .expense, imageData: $0.imageData)
        }
        let categorizer = TransactionCategorizer.Rolyn(userRules: userRules, categories: scopedCategories)

        func categorization(for row: ImportedRow) -> CategorizationResult? {
            guard row.suggestedCategoryParentName != nil else { return nil }
            let classified = categorizer.categorize(transaction: TransactionCategorizationInput(
                rawMerchantDescription: row.comment,
                kind: row.kind
            ))
            guard classified.source == .fallback,
                  let legacyParent = row.suggestedCategoryParentName else { return classified }
            let mapped: (UUID, UUID?)? = switch legacyParent {
            case "Food & Drinks": (CategorySeed.ID.food, nil)
            case "Transport": (CategorySeed.ID.transport, nil)
            case "Fashion": (CategorySeed.ID.shopping, CategorySeed.ID.clothing)
            case "Home": (CategorySeed.ID.shopping, CategorySeed.ID.shoppingHome)
            case "Subscriptions": (CategorySeed.ID.bills, CategorySeed.ID.subscriptions)
            case "Health & Wellness": (CategorySeed.ID.health, nil)
            default: nil
            }
            guard let mapped else { return classified }
            return CategorizationResult(
                merchant: classified.merchant,
                categoryId: mapped.0,
                subcategoryId: mapped.1,
                source: .automatic,
                confidence: .medium
            )
        }
        let existingTransactions = scopedTransactions
        let duplicates = ImportDuplicateIndex(existingTransactions)
        var insertedKeys = Set<String>()
        var insertedLooseKeys = Set<String>()
        var insertedIds = Set<UUID>()
        let legacyQuotedRecords = existingTransactions.filter {
            $0.comment.contains(";\"") || $0.importKey?.contains(";\"") == true
        }
        var existingRuleIds = Set(
            try modelContext.fetch(FetchDescriptor<RecurringRuleRecord>())
                .filter { initialAccountIds.contains($0.accountId) }
                .map(\.id)
        )

        var createdWallets = 0
        var createdCategories = 0
        var createdRecurringRules = 0
        var imported = 0
        var skipped = 0
        var notImported = rejectedRows.count + rejectedRules.count
        var categorizedOperations = 0
        var reconciledAccountBalance = false
        var importDeltas: [SummaryAggregator.Delta] = []
        var importedTransactionRecords: [TransactionRecord] = []
        var nextSortOrder = (accountsByName.values.map(\.sortOrder).max() ?? -1) + 1

        for wallet in plan.wallets.sorted(by: { $0.sortOrder < $1.sortOrder }) {
            guard accountsById[wallet.id] == nil else { continue }
            let record = AccountRecord(
                id: wallet.id,
                workspaceId: workspaceId,
                name: wallet.name,
                iconAsset: wallet.iconAsset,
                iconColorHex: Int(wallet.iconColorHex),
                currencyCode: wallet.currency.code,
                currencyExponent: wallet.currency.minorUnitExponent,
                initialBalanceMinor: wallet.initialBalance.amountMinor,
                sortOrder: nextSortOrder,
                includeInBalance: wallet.includeInBalance
            )
            nextSortOrder += 1
            createdWallets += 1
            if replacesPlaceholder, createdWallets == 1 { record.isMain = true }
            modelContext.insert(record)
            accountsById[record.id] = record
            accountsByName[record.name.lowercased()] = record
        }

        for category in plan.categories {
            guard categoriesById[category.id] == nil else { continue }
            let record = CategoryRecord(
                id: category.id,
                workspaceId: workspaceId,
                name: category.name,
                icon: category.icon,
                colorHex: Int(category.colorHex),
                parentId: category.parentId,
                key: "custom.\(category.id.uuidString.lowercased())",
                isSystem: false,
                kindRaw: category.kind.rawValue,
                imageData: category.imageData
            )
            createdCategories += 1
            modelContext.insert(record)
            index(record)
        }

        let isSharedImport = sharedDescriptor != nil
        let sharedIDs = try liveSharedIDs()
        func account(named name: String, currency: Currency) -> AccountRecord? {
            let key = name.lowercased()
            if let existing = accountsByName[key] {
                if existing.currencyCode == currency.code,
                   existing.currencyExponent == currency.minorUnitExponent { return existing }
                guard existing === placeholder else { return nil }
                existing.currencyCode = currency.code
                existing.currencyExponent = currency.minorUnitExponent
                placeholder = nil
                return existing
            }
            let record = AccountRecord(
                id: isSharedImport ? sharedIDs.live(SharedIdentity.uuid("import-account:\(workspaceId):\(key):\(currency.code)"), kind: "Account") : UUID(), workspaceId: workspaceId,
                name: name, iconAsset: "creditcard.fill",
                iconColorHex: Int(CatalogPresets.colors[createdWallets % CatalogPresets.colors.count]),
                currencyCode: currency.code, currencyExponent: currency.minorUnitExponent,
                initialBalanceMinor: 0, sortOrder: nextSortOrder
            )
            nextSortOrder += 1
            createdWallets += 1
            if replacesPlaceholder, createdWallets == 1 { record.isMain = true }
            modelContext.insert(record)
            accountsByName[key] = record
            accountsById[record.id] = record
            return record
        }

        func createCategory(named name: String, parent: CategoryRecord?, kind: CategoryKind) -> CategoryRecord {
            let key = name.lowercased()
            let template = CatalogPresets.categoryTemplates.first {
                $0.name.caseInsensitiveCompare(name) == .orderedSame
            }
            let palette = CatalogPresets.colors
            let record = CategoryRecord(
                id: isSharedImport ? sharedIDs.live(SharedIdentity.uuid("import-category:\(workspaceId):\(parent?.name.lowercased() ?? ""):\(key)"), kind: "Category") : UUID(), workspaceId: workspaceId,
                name: name, icon: template?.icon ?? parent?.icon ?? "tag.fill",
                colorHex: Int(template?.colorHex
                    ?? parent.map { UInt32($0.colorHex) }
                    ?? palette[createdCategories % palette.count]),
                parentId: parent?.id, isSystem: false,
                kindRaw: template?.kind.rawValue
                    ?? parent.map(\.kindRaw)
                    ?? kind.rawValue
            )
            createdCategories += 1
            modelContext.insert(record)
            index(record)
            return record
        }

        func category(named name: String, parentName: String? = nil) -> CategoryRecord {
            if let existing = categoriesByName[name.lowercased()] { return existing }
            let parent = parentName.flatMap { category(named: $0) }
            return createCategory(named: name, parent: parent, kind: .expense)
        }

        func placedCategory(
            named name: String, under parentName: String?, kind: CategoryKind
        ) -> (root: CategoryRecord, child: CategoryRecord?) {
            if let parentName {
                let root = rootsByName[parentName.lowercased()]
                    ?? createCategory(named: parentName, parent: nil, kind: kind)
                guard name.caseInsensitiveCompare(parentName) != .orderedSame else { return (root, nil) }
                let child = childrenByParent[root.id]?[name.lowercased()]
                    ?? createCategory(named: name, parent: root, kind: kind)
                return (root, child)
            }
            if let root = rootsByName[name.lowercased()] { return (root, nil) }
            if let existing = categoriesByName[name.lowercased()] {
                if let parentId = existing.parentId, parentId != Category.uncategorizedId,
                   let parent = categoriesById[parentId] {
                    return (parent, existing)
                }
                return (existing, nil)
            }
            return (createCategory(named: name, parent: nil, kind: kind), nil)
        }

        func categoryPlacement(for row: ImportedRow) -> (root: CategoryRecord, child: CategoryRecord?)? {
            if let explicitId = row.categoryId, let restored = categoriesById[explicitId] {
                if let parentId = restored.parentId, let parent = categoriesById[parentId] {
                    return (parent, restored)
                }
                return (restored, nil)
            }
            guard let name = row.categoryName else { return nil }
            return placedCategory(named: name, under: row.categoryParentName, kind: row.kind.categoryKind)
        }

        func canonicalize(
            legacyCategory: CategoryRecord,
            as name: String,
            parentName: String?
        ) -> CategoryRecord {
            let key = name.lowercased()
            if let existing = categoriesByName[key] { return existing }
            let oldKey = legacyCategory.name.lowercased()
            let parent = parentName.flatMap { category(named: $0) }
            let template = CatalogPresets.categoryTemplates.first {
                $0.name.caseInsensitiveCompare(name) == .orderedSame
            }
            categoriesByName.removeValue(forKey: oldKey)
            legacyCategory.name = name
            legacyCategory.icon = template?.icon ?? parent?.icon ?? "tag.fill"
            legacyCategory.colorHex = Int(
                template?.colorHex ?? parent.map { UInt32($0.colorHex) } ?? 0x8E8E93
            )
            legacyCategory.parentId = parent?.id
            legacyCategory.kindRaw = template?.kind.rawValue ?? CategoryKind.expense.rawValue
            categoriesByName[key] = legacyCategory
            return legacyCategory
        }

        let reconciliationAccount = plan.statementBalanceAccountName.flatMap { accountName in
            plan.statementBalances.flatMap { balances in
                account(named: accountName, currency: balances.opening.currency)
            }
        }

        let importAccountNames = accountsById.mapValues(\.name)
        let importKeyMatched = Set(plan.rows.indices.filter { duplicates.record(for: plan.rows[$0]) != nil })
        let captured = CapturedExpenseMatcher.matches(
            rows: plan.rows, keyMatched: importKeyMatched, records: existingTransactions,
            accountNames: importAccountNames, calendar: accountingCalendar
        )
        let capturedRecords = Dictionary(existingTransactions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        for (index, row) in plan.rows.enumerated() {
            if let capturedId = captured[index], let capturedRecord = capturedRecords[capturedId] {
                capturedRecord.importKey = row.importKey
                skipped += 1
                continue
            }
            let classification = categorization(for: row)
            let looseKey = TransactionImporter.normalizedImportKey(row.importKey, ignoringWallet: true)
            if let duplicateRecord = duplicates.record(for: row) {
                let existingSource = CategorizationSource(rawValue: duplicateRecord.categorizationSourceRaw)
                    ?? .fallback
                let hasTransactionOverride = existingSource == .userTransactionOverride
                if let classification, !hasTransactionOverride,
                   (classification.source == .userMerchantRule
                    || duplicateRecord.categoryId == nil
                    || duplicateRecord.categoryId == Category.uncategorizedId
                    || existingSource == .fallback),
                   (duplicateRecord.categoryId != classification.categoryId
                    || duplicateRecord.subcategoryId != classification.subcategoryId
                    || duplicateRecord.merchantId != classification.merchant?.id
                    || existingSource != classification.source) {
                    duplicateRecord.categoryId = classification.categoryId
                    duplicateRecord.subcategoryId = classification.subcategoryId
                    duplicateRecord.merchantId = classification.merchant?.id
                    duplicateRecord.originalMerchantName = duplicateRecord.originalMerchantName ?? row.comment
                    duplicateRecord.categorizationSourceRaw = classification.source.rawValue
                    duplicateRecord.categorizationConfidenceRaw = classification.confidence.rawValue
                    categorizedOperations += 1
                } else if classification == nil {
                    let current = duplicateRecord.categoryId.flatMap { categoriesById[$0] }
                    let replacesLegacyCategory = row.suggestedCategoryParentName != nil
                        && current?.parentId == Category.uncategorizedId
                        && row.categoryName.map { current?.name.caseInsensitiveCompare($0) != .orderedSame } == true
                    if replacesLegacyCategory, let current, let categoryName = row.categoryName {
                        duplicateRecord.categoryId = canonicalize(
                            legacyCategory: current,
                            as: categoryName,
                            parentName: row.suggestedCategoryParentName
                        ).id
                        duplicateRecord.subcategoryId = nil
                        categorizedOperations += 1
                    } else if (duplicateRecord.categoryId == nil
                        || duplicateRecord.categoryId == Category.uncategorizedId),
                        let placed = categoryPlacement(for: row), placed.root.id != Category.uncategorizedId {
                        duplicateRecord.categoryId = placed.root.id
                        duplicateRecord.subcategoryId = placed.child?.id
                        categorizedOperations += 1
                    }
                }
                skipped += 1
                continue
            }
            let repeatsThisImport = if let sourceId = row.sourceId {
                insertedIds.contains(sourceId)
            } else {
                insertedKeys.contains(row.importKey)
                    || (row.deduplicationIgnoresWallet && insertedLooseKeys.contains(looseKey))
            }
            guard !repeatsThisImport else {
                skipped += 1
                continue
            }

            let source: AccountRecord
            if let walletId = row.walletId {
                guard let restored = accountsById[walletId] else {
                    notImported += 1
                    continue
                }
                source = restored
            } else {
                guard let named = account(named: row.walletName, currency: row.money.currency) else {
                    notImported += 1
                    continue
                }
                source = named
            }
            guard source.currencyCode == row.money.currency.code,
                  source.currencyExponent == row.money.currency.minorUnitExponent else {
                notImported += 1
                continue
            }

            var kind = row.kind
            if case .transfer = row.kind {
                let destination: AccountRecord?
                if let destinationId = row.destinationWalletId {
                    destination = accountsById[destinationId]
                } else if let destinationName = row.destinationWalletName {
                    destination = account(named: destinationName, currency: row.arrivingMoney.currency)
                } else {
                    destination = nil
                }
                guard let destination,
                      destination.currencyCode == row.arrivingMoney.currency.code,
                      destination.currencyExponent == row.arrivingMoney.currency.minorUnitExponent else {
                    notImported += 1
                    continue
                }
                kind = .transfer(toAccountId: destination.id)
            }

            let categoryId: UUID?
            let subcategoryId: UUID?
            if kind == .adjustment {
                categoryId = nil
                subcategoryId = nil
            } else if let classification {
                categoryId = classification.categoryId
                subcategoryId = classification.subcategoryId
            } else if let placed = categoryPlacement(for: row) {
                categoryId = placed.root.id
                subcategoryId = placed.child?.id
            } else {
                categoryId = Category.uncategorizedId
                subcategoryId = nil
            }
            let merchant = classification == nil
                ? row.merchantName.flatMap {
                    categorizer.categorize(transaction: TransactionCategorizationInput(
                        rawMerchantDescription: $0, kind: row.kind
                    )).merchant
                }
                : classification?.merchant

            let transaction = Transaction(
                id: row.sourceId ?? UUID(),
                money: row.money,
                kind: kind,
                date: row.date,
                accountId: source.id,
                categoryId: categoryId,
                subcategoryId: subcategoryId,
                merchantId: merchant?.id,
                originalMerchantName: classification == nil ? row.merchantName : row.comment,
                categorizationSource: classification?.source ?? .fallback,
                categorizationConfidence: classification?.confidence ?? .low,
                comment: row.comment,
                needsReview: row.needsReview,
                recurringRuleId: nil,
                importKey: row.importKey,
                received: row.received
            )

            let malformedCommentPrefix = row.comment + ";"
            if row.deduplicationIgnoresWallet,
               !row.comment.isEmpty,
               let legacyRecord = legacyQuotedRecords.first(where: {
                   $0.accountId == source.id
                       && Calendar.current.isDate($0.date, inSameDayAs: row.date)
                       && $0.comment.hasPrefix(malformedCommentPrefix)
                       && ($0.comment.contains(";\"") || $0.importKey?.contains(";\"") == true)
                       && ($0.amountMinor != transaction.money.amountMinor
                           || $0.kindRaw != kindRaw(transaction.kind))
               }) {
                let oldTransaction = mapTransaction(legacyRecord)
                importDeltas.append(contentsOf: summaryDeltas(
                    for: oldTransaction, sign: -1
                ))

                legacyRecord.amountMinor = transaction.money.amountMinor
                legacyRecord.currencyCode = transaction.money.currency.code
                legacyRecord.currencyExponent = transaction.money.currency.minorUnitExponent
                legacyRecord.kindRaw = kindRaw(transaction.kind)
                if case .transfer(let destinationId) = transaction.kind {
                    legacyRecord.transferToAccountId = destinationId
                } else {
                    legacyRecord.transferToAccountId = nil
                }
                legacyRecord.date = transaction.date
                legacyRecord.accountId = transaction.accountId
                legacyRecord.categoryId = transaction.categoryId
                legacyRecord.subcategoryId = transaction.subcategoryId
                legacyRecord.merchantId = transaction.merchantId
                legacyRecord.originalMerchantName = transaction.originalMerchantName
                legacyRecord.categorizationSourceRaw = transaction.categorizationSource.rawValue
                legacyRecord.categorizationConfidenceRaw = transaction.categorizationConfidence.rawValue
                legacyRecord.comment = transaction.comment
                legacyRecord.needsReview = transaction.needsReview
                legacyRecord.recurringRuleId = transaction.recurringRuleId
                legacyRecord.importKey = transaction.importKey
                legacyRecord.receivedMinor = transaction.received?.amountMinor
                legacyRecord.receivedCurrencyCode = transaction.received?.currency.code
                legacyRecord.receivedCurrencyExponent = transaction.received?.currency.minorUnitExponent

                importDeltas.append(contentsOf: summaryDeltas(for: transaction))
                insertedKeys.insert(row.importKey)
                insertedLooseKeys.insert(looseKey)
                imported += 1
                continue
            }

            let transactionRecord = makeRecord(transaction)
            modelContext.insert(transactionRecord)
            importedTransactionRecords.append(transactionRecord)
            importDeltas.append(contentsOf: summaryDeltas(for: transaction))
            insertedKeys.insert(row.importKey)
            insertedLooseKeys.insert(looseKey)
            insertedIds.insert(transaction.id)
            imported += 1
        }

        if let account = reconciliationAccount,
           let balances = plan.statementBalances,
           let lastStatementDate = plan.rows.map(\.date).max() {
            let accountId = account.id
            let calendar = accountingCalendar
            let cutoff = calendar.date(
                byAdding: .day, value: 1, to: calendar.startOfDay(for: lastStatementDate)
            ) ?? lastStatementDate
            let statementEndEffect = try (existingTransactions + importedTransactionRecords)
                .reduce(0) { result, record in
                    guard record.date < cutoff else { return result }
                    let transaction = mapTransaction(record)
                    return try checkedAdd(
                        result,
                        SummaryAggregator.balanceEffect(of: transaction, on: accountId)
                    )
                }
            let requiredInitialBalance = try checkedSubtract(
                balances.closing.amountMinor,
                statementEndEffect
            )
            if account.currencyCode == balances.closing.currency.code,
               account.currencyExponent == balances.closing.currency.minorUnitExponent,
               account.initialBalanceMinor != requiredInitialBalance {
                account.initialBalanceMinor = requiredInitialBalance
                reconciledAccountBalance = true
            }
        }

        try applyDeltasBatched(importDeltas)

        for rule in plan.recurringRules {
            guard !existingRuleIds.contains(rule.id),
                  accountsById[rule.walletId] != nil else { continue }
            let categoryId = rule.categoryId.flatMap { categoriesById[$0] == nil ? nil : $0 }
            var transferTo: UUID?
            if case .transfer(let destination) = rule.kind { transferTo = destination }
            modelContext.insert(RecurringRuleRecord(
                id: rule.id,
                name: rule.name,
                amountMinor: rule.money.amountMinor,
                currencyCode: rule.money.currency.code,
                currencyExponent: rule.money.currency.minorUnitExponent,
                kindRaw: kindRaw(rule.kind),
                transferToAccountId: transferTo,
                accountId: rule.walletId,
                categoryId: categoryId,
                comment: rule.comment,
                monthlyDay: rule.monthlyDay,
                nextFireDate: rule.nextFireDate
            ))
            existingRuleIds.insert(rule.id)
            createdRecurringRules += 1
        }

        try commit()
        return ImportResult(
            imported: imported,
            skippedDuplicates: skipped,
            categorizedOperations: categorizedOperations,
            createdWallets: createdWallets,
            createdCategories: createdCategories,
            createdRecurringRules: createdRecurringRules,
            reconciledAccountBalance: reconciledAccountBalance,
            notImported: notImported
        )
    }


    func seedIfNeeded() async throws {
        if try seedRecordsIfNeeded(includeLegacyTombstones: true) { try commit() }
    }

    private func seedRecordsIfNeeded(includeLegacyTombstones: Bool) throws -> Bool {
        var didMutate = false

        if try modelContext.fetchCount(FetchDescriptor<WorkspaceRecord>()) == 0 {
            didMutate = true
            modelContext.insert(WorkspaceRecord(
                id: Workspace.defaultId, name: Workspace.defaultName,
                icon: "person.fill", colorHex: 0x2FA84C, sortOrder: 0
            ))
        }

        let categoryRecords = try modelContext.fetch(FetchDescriptor<CategoryRecord>())
        var categoryIds = Set(categoryRecords.map(\.id))

        let seededIds = Set(CategorySeed.categories.map(\.id)).union([Category.uncategorizedId])
        for record in categoryRecords
        where record.workspaceId == nil && !seededIds.contains(record.id) {
            didMutate = true
            record.workspaceId = Workspace.defaultId
        }
        if categoryIds.insert(Category.uncategorizedId).inserted {
            didMutate = true
            modelContext.insert(CategoryRecord(
                id: Category.uncategorizedId, name: "Uncategorized", icon: "slash.circle",
                colorHex: 0x8E8E93, parentId: nil, key: "category.uncategorized",
                sortOrder: Int.max, isSystem: true, kindRaw: CategoryKind.both.rawValue
            ))
        }
        let tombstones: Set<UUID>
        if includeLegacyTombstones {
            tombstones = try loadTombstones(didMutate: &didMutate)
        } else {
            tombstones = Set(try modelContext.fetch(FetchDescriptor<DeletedSeedCategoryRecord>()).map(\.id))
        }
        categoryIds.formUnion(tombstones)
        for category in CategorySeed.categories where categoryIds.insert(category.id).inserted {
            didMutate = true
            modelContext.insert(CategoryRecord(
                id: category.id, name: category.name, icon: category.icon,
                colorHex: Int(category.colorHex), parentId: category.parentId,
                key: category.key, sortOrder: category.sortOrder,
                isSystem: category.isSystem, kindRaw: category.kind.rawValue
            ))
        }

        let merchantIds = Set(try modelContext.fetch(FetchDescriptor<MerchantRecord>()).map(\.id))
        for definition in MerchantSeed.definitions where !merchantIds.contains(definition.merchant.id) {
            didMutate = true
            modelContext.insert(MerchantRecord(
                id: definition.merchant.id,
                canonicalName: definition.merchant.canonicalName,
                aliases: definition.merchant.aliases
            ))
        }

        if try modelContext.fetchCount(FetchDescriptor<AccountRecord>()) == 0 {
            didMutate = true
            insertFallbackAccount(workspaceId: Workspace.defaultId)
        }
        return didMutate
    }

    func eraseAllData(includeSharedArchives: Bool = false) async throws {
        guard try includeSharedArchives || modelContext.fetch(FetchDescriptor<SharedMigrationRecord>()).isEmpty else {
            throw WorkspaceSharingError.sharedSpacesExist
        }
        if includeSharedArchives { try modelContext.delete(model: SharedMigrationRecord.self) }
        try modelContext.delete(model: TransactionRecord.self)
        try modelContext.delete(model: DailySummaryRecord.self)
        try modelContext.delete(model: RecurringRuleRecord.self)
        try modelContext.delete(model: ExchangeRateRecord.self)
        try modelContext.delete(model: AccountRecord.self)
        try modelContext.delete(model: CategoryRecord.self)
        try modelContext.delete(model: BudgetRecord.self)
        try modelContext.delete(model: SubscriptionRecord.self)
        try modelContext.delete(model: GoalRecord.self)
        try modelContext.delete(model: GoalEntryRecord.self)
        try modelContext.delete(model: QuickTemplateRecord.self)
        try modelContext.delete(model: MerchantCategoryRuleRecord.self)
        try modelContext.delete(model: MerchantRecord.self)
        try modelContext.delete(model: WorkspaceRecord.self)
        try modelContext.delete(model: DeletedSeedCategoryRecord.self)
        DeletedSeedCategories.clear()
        try commit()
        try await seedIfNeeded()
    }

    func hasAnyAccounts() throws -> Bool {
        try modelContext.fetchCount(FetchDescriptor<AccountRecord>()) > 0
    }

    func reconcileAfterRemoteChange() throws {
        var didDelete = false
        didDelete = try deduplicate(WorkspaceRecord.self, id: \.id) || didDelete
        didDelete = try deduplicate(AccountRecord.self, id: \.id) || didDelete
        didDelete = try deduplicate(CategoryRecord.self, id: \.id) || didDelete
        didDelete = try deduplicate(TransactionRecord.self, id: \.id) || didDelete
        didDelete = try deduplicate(RecurringRuleRecord.self, id: \.id) || didDelete
        didDelete = try deduplicate(BudgetRecord.self, id: \.id) || didDelete
        didDelete = try deduplicate(GoalRecord.self, id: \.id) || didDelete
        didDelete = try deduplicate(GoalEntryRecord.self, id: \.id) || didDelete
        didDelete = try deduplicate(QuickTemplateRecord.self, id: \.id) || didDelete
        didDelete = try deduplicate(MerchantRecord.self, id: \.id) || didDelete
        didDelete = try deduplicate(MerchantCategoryRuleRecord.self, id: \.id) || didDelete
        didDelete = try deduplicate(DeletedSeedCategoryRecord.self, id: \.id) || didDelete
        try rebuildSummariesFromTransactions()
        if didDelete {
            balanceCache = nil
        }
    }


    private func normalizeMainAccount(in records: [AccountRecord]) throws {
        var didMutate = false
        for (_, group) in Dictionary(grouping: records, by: \.workspaceId) {
            guard let first = group.first else { continue }
            let mainAccounts = group.filter(\.isMain).sorted { $0.id.uuidString < $1.id.uuidString }
            guard mainAccounts.count != 1 else { continue }
            let keeper = mainAccounts.first ?? group.min { $0.id.uuidString < $1.id.uuidString } ?? first
            for record in group { record.isMain = record.id == keeper.id }
            didMutate = true
        }
        if didMutate { try commit() }
    }

    private func fetchTransaction(id: UUID) throws -> TransactionRecord? {
        try modelContext.fetch(
            FetchDescriptor<TransactionRecord>(predicate: #Predicate { $0.id == id })
        ).first
    }

    private func checkedAdd(_ lhs: Int, _ rhs: Int) throws -> Int {
        let (value, overflow) = lhs.addingReportingOverflow(rhs)
        guard !overflow else { throw StoreError.numericOverflow }
        return value
    }

    private func checkedSubtract(_ lhs: Int, _ rhs: Int) throws -> Int {
        let (value, overflow) = lhs.subtractingReportingOverflow(rhs)
        guard !overflow else { throw StoreError.numericOverflow }
        return value
    }

    private func applyDeltas(_ deltas: [SummaryAggregator.Delta]) throws {
        for delta in deltas {
            let day = delta.day, accountId = delta.accountId, code = delta.currency.code
            let existing = try modelContext.fetch(
                FetchDescriptor<DailySummaryRecord>(
                    predicate: #Predicate { $0.day == day && $0.accountId == accountId && $0.currencyCode == code }
                )
            ).first
            if let existing {
                existing.incomeMinor = try checkedAdd(existing.incomeMinor, delta.incomeMinor)
                existing.expenseMinor = try checkedAdd(existing.expenseMinor, delta.expenseMinor)
                existing.transferMinor = try checkedAdd(existing.transferMinor, delta.transferMinor)
                if existing.incomeMinor == 0 && existing.expenseMinor == 0
                    && existing.transferMinor == 0 {
                    modelContext.delete(existing)
                }
            } else if delta.incomeMinor != 0 || delta.expenseMinor != 0 || delta.transferMinor != 0 {
                modelContext.insert(DailySummaryRecord(
                    day: delta.day, accountId: delta.accountId,
                    currencyCode: delta.currency.code, currencyExponent: delta.currency.minorUnitExponent,
                    incomeMinor: delta.incomeMinor, expenseMinor: delta.expenseMinor,
                    transferMinor: delta.transferMinor
                ))
            }
        }
    }

    private func applyDeltasBatched(_ deltas: [SummaryAggregator.Delta]) throws {
        guard !deltas.isEmpty else { return }

        struct Key: Hashable {
            var day: Date
            var accountId: UUID
            var currencyCode: String
        }
        struct Value {
            var currency: Currency
            var incomeMinor: Int
            var expenseMinor: Int
            var transferMinor: Int
        }

        var grouped: [Key: Value] = [:]
        for delta in deltas {
            let key = Key(
                day: delta.day,
                accountId: delta.accountId,
                currencyCode: delta.currency.code
            )
            var value = grouped[key] ?? Value(
                currency: delta.currency,
                incomeMinor: 0,
                expenseMinor: 0,
                transferMinor: 0
            )
            value.incomeMinor = try checkedAdd(value.incomeMinor, delta.incomeMinor)
            value.expenseMinor = try checkedAdd(value.expenseMinor, delta.expenseMinor)
            value.transferMinor = try checkedAdd(value.transferMinor, delta.transferMinor)
            grouped[key] = value
        }

        var existingByKey: [Key: DailySummaryRecord] = [:]
        for record in try modelContext.fetch(FetchDescriptor<DailySummaryRecord>()) {
            existingByKey[Key(
                day: record.day,
                accountId: record.accountId,
                currencyCode: record.currencyCode
            )] = record
        }

        for (key, value) in grouped {
            if let existing = existingByKey[key] {
                existing.incomeMinor = try checkedAdd(existing.incomeMinor, value.incomeMinor)
                existing.expenseMinor = try checkedAdd(existing.expenseMinor, value.expenseMinor)
                existing.transferMinor = try checkedAdd(existing.transferMinor, value.transferMinor)
                if existing.incomeMinor == 0 && existing.expenseMinor == 0
                    && existing.transferMinor == 0 {
                    modelContext.delete(existing)
                }
            } else if value.incomeMinor != 0 || value.expenseMinor != 0 || value.transferMinor != 0 {
                modelContext.insert(DailySummaryRecord(
                    day: key.day,
                    accountId: key.accountId,
                    currencyCode: key.currencyCode,
                    currencyExponent: value.currency.minorUnitExponent,
                    incomeMinor: value.incomeMinor,
                    expenseMinor: value.expenseMinor,
                    transferMinor: value.transferMinor
                ))
            }
        }
    }

    private func kindRaw(_ kind: TransactionKind) -> Int {
        switch kind {
        case .expense: 0
        case .income: 1
        case .transfer, .adjustment: 2
        }
    }

    private func apply(_ tx: Transaction, to record: TransactionRecord) {
        var transferTo: UUID?
        if case .transfer(let to) = tx.kind { transferTo = to }
        record.amountMinor = tx.money.amountMinor
        record.currencyCode = tx.money.currency.code
        record.currencyExponent = tx.money.currency.minorUnitExponent
        record.kindRaw = kindRaw(tx.kind)
        record.transferToAccountId = transferTo
        record.date = tx.date
        record.accountId = tx.accountId
        record.categoryId = tx.categoryId
        record.subcategoryId = tx.subcategoryId
        record.merchantId = tx.merchantId
        record.originalMerchantName = tx.originalMerchantName
        record.categorizationSourceRaw = tx.categorizationSource.rawValue
        record.categorizationConfidenceRaw = tx.categorizationConfidence.rawValue
        record.comment = tx.comment
        record.needsReview = tx.needsReview
        record.recurringRuleId = tx.recurringRuleId
        record.importKey = tx.importKey
        record.receivedMinor = tx.received?.amountMinor
        record.receivedCurrencyCode = tx.received?.currency.code
        record.receivedCurrencyExponent = tx.received?.currency.minorUnitExponent
    }

    private func markSeedCategoryDeleted(_ id: UUID) throws {
        let existing = try modelContext.fetch(
            FetchDescriptor<DeletedSeedCategoryRecord>(predicate: #Predicate { $0.id == id })
        )
        if existing.isEmpty {
            modelContext.insert(DeletedSeedCategoryRecord(id: id))
        }
        DeletedSeedCategories.mark(id)
    }

    private func loadTombstones(didMutate: inout Bool) throws -> Set<UUID> {
        var ids = Set(
            try modelContext.fetch(FetchDescriptor<DeletedSeedCategoryRecord>()).map(\.id)
        )
        let legacy = DeletedSeedCategories.load()
        for id in legacy where ids.insert(id).inserted {
            modelContext.insert(DeletedSeedCategoryRecord(id: id))
            didMutate = true
        }
        if !legacy.isEmpty { DeletedSeedCategories.clear() }
        return ids
    }

    private func deduplicate<T: PersistentModel>(_ type: T.Type, id: KeyPath<T, UUID>) throws -> Bool {
        let records = try modelContext.fetch(FetchDescriptor<T>())
        var seen: Set<UUID> = []
        var didDelete = false
        for record in records {
            let value = record[keyPath: id]
            if seen.contains(value) {
                modelContext.delete(record)
                didDelete = true
            } else {
                seen.insert(value)
            }
        }
        return didDelete
    }

    private func rebuildSummariesFromTransactions(save: Bool = true) throws {
        do {
            if sharedDescriptor != nil {
                for row in try modelContext.fetch(FetchDescriptor<DailySummaryRecord>()) { modelContext.delete(row) }
            } else {
                try modelContext.delete(model: DailySummaryRecord.self)
            }
            let records = try modelContext.fetch(FetchDescriptor<TransactionRecord>())
            var deltas: [SummaryAggregator.Delta] = []
            deltas.reserveCapacity(records.count)
            for record in records {
                deltas.append(contentsOf: summaryDeltas(for: mapTransaction(record), sign: 1))
            }
            try applyDeltasBatched(deltas)
            if save { try commit() }
        } catch {
            modelContext.rollback()
            balanceCache = nil
            throw error
        }
    }

    private func makeRecord(_ tx: Transaction) -> TransactionRecord {
        var transferTo: UUID?
        if case .transfer(let to) = tx.kind { transferTo = to }
        return TransactionRecord(
            id: tx.id, amountMinor: tx.money.amountMinor,
            currencyCode: tx.money.currency.code, currencyExponent: tx.money.currency.minorUnitExponent,
            kindRaw: kindRaw(tx.kind), transferToAccountId: transferTo,
            date: tx.date, accountId: tx.accountId, categoryId: tx.categoryId,
            subcategoryId: tx.subcategoryId, merchantId: tx.merchantId,
            originalMerchantName: tx.originalMerchantName,
            categorizationSourceRaw: tx.categorizationSource.rawValue,
            categorizationConfidenceRaw: tx.categorizationConfidence.rawValue,
            comment: tx.comment, needsReview: tx.needsReview, recurringRuleId: tx.recurringRuleId,
            importKey: tx.importKey, receivedMinor: tx.received?.amountMinor,
            receivedCurrencyCode: tx.received?.currency.code,
            receivedCurrencyExponent: tx.received?.currency.minorUnitExponent
        )
    }

    private func receivedMoney(_ r: TransactionRecord) -> Money? {
        guard r.kindRaw == 2, r.transferToAccountId != nil,
              let minor = r.receivedMinor, let code = r.receivedCurrencyCode else { return nil }
        return Money(
            amountMinor: minor,
            currency: Currency(code: code, minorUnitExponent: r.receivedCurrencyExponent ?? 2)
        )
    }

    private func mapTransaction(_ r: TransactionRecord) -> Transaction {
        let currency = Currency(code: r.currencyCode, minorUnitExponent: r.currencyExponent)
        let kind: TransactionKind = switch r.kindRaw {
        case 1: .income
        case 2: r.transferToAccountId.map(TransactionKind.transfer(toAccountId:)) ?? .adjustment
        default: .expense
        }
        return Transaction(
            id: r.id, money: Money(amountMinor: r.amountMinor, currency: currency),
            kind: kind, date: r.date, accountId: r.accountId, categoryId: r.categoryId,
            subcategoryId: r.subcategoryId, merchantId: r.merchantId,
            originalMerchantName: r.originalMerchantName,
            categorizationSource: CategorizationSource(rawValue: r.categorizationSourceRaw) ?? .fallback,
            categorizationConfidence: CategorizationConfidence(rawValue: r.categorizationConfidenceRaw) ?? .low,
            comment: r.comment, needsReview: r.needsReview, recurringRuleId: r.recurringRuleId,
            importKey: r.importKey, received: receivedMoney(r)
        )
    }

    private func mapRule(_ r: RecurringRuleRecord) -> RecurringRule {
        let currency = Currency(code: r.currencyCode, minorUnitExponent: r.currencyExponent)
        let kind: TransactionKind = switch r.kindRaw {
        case 1: .income
        case 2: .transfer(toAccountId: r.transferToAccountId ?? r.accountId)
        default: .expense
        }
        let schedule: RecurringRule.Schedule = r.scheduleKindRaw == 1
            ? .yearly(month: r.scheduleMonth, day: r.monthlyDay)
            : .monthly(day: r.monthlyDay)
        return RecurringRule(
            id: r.id, name: r.name,
            money: Money(amountMinor: r.amountMinor, currency: currency),
            kind: kind, accountId: r.accountId, categoryId: r.categoryId,
            comment: r.comment, schedule: schedule, nextFireDate: r.nextFireDate
        )
    }

    private func mapMerchantRule(_ record: MerchantCategoryRuleRecord) -> MerchantCategoryRule {
        MerchantCategoryRule(
            id: record.id,
            merchantId: record.merchantId,
            categoryId: record.categoryId,
            subcategoryId: record.subcategoryId,
            source: CategorizationSource(rawValue: record.sourceRaw) ?? .userMerchantRule,
            createdAt: record.createdAt
        )
    }
}


enum DataStack {
    static var cloudServicesEnabled: Bool { !UITestMode.isEnabled }

    static let cloudKitContainerIdentifier = AppIdentity.cloudContainer

    static func makeContainer(inMemory: Bool = false) throws -> ModelContainer {
        if inMemory || !cloudServicesEnabled {
            return try makeContainer(inMemory: inMemory, cloudKit: false)
        }
        do {
            return try makeContainer(inMemory: false, cloudKit: true)
        } catch {
            return try makeContainer(inMemory: false, cloudKit: false)
        }
    }

    static func makeContainer(inMemory: Bool, cloudKit: Bool) throws -> ModelContainer {
        if !inMemory {
            let support = URL.applicationSupportDirectory
            try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
            protectDirectory(at: support)
        }
        let schema = Schema(RolynSchema.models)
        let cloudKitDatabase: ModelConfiguration.CloudKitDatabase = (cloudKit && cloudServicesEnabled)
            ? .private(cloudKitContainerIdentifier)
            : .none
        let config = ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: inMemory,
            cloudKitDatabase: cloudKitDatabase
        )
        let container = try ModelContainer(for: schema, configurations: [config])
        if !inMemory {
            protectStoreFiles(at: config.url)
        }
        return container
    }

    private static func protectStoreFiles(at storeURL: URL) {
        let fm = FileManager.default
        let name = storeURL.lastPathComponent
        let directory = storeURL.deletingLastPathComponent()
        protectDirectory(at: directory)
        let files = [name, name + "-wal", name + "-shm"]
            .map { directory.appendingPathComponent($0) }
        for url in files where fm.fileExists(atPath: url.path) {
            try? fm.setAttributes(
                [.protectionKey: FileProtectionType.completeUnlessOpen],
                ofItemAtPath: url.path
            )
        }
    }

    private static func protectDirectory(at url: URL) {
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUnlessOpen],
            ofItemAtPath: url.path
        )
    }
}


extension RolynStore {
    func configureSharing(_ descriptor: SharedWorkspaceDescriptor, deviceID: String,
                          didCommit: @escaping @Sendable () -> Void) {
        modelContext.autosaveEnabled = false
        sharedDescriptor = descriptor
        sharedDeviceID = deviceID
        sharedDidCommit = didCommit
    }

    func lockSharedWrites(_ locked: Bool) { sharedWriteLocked = locked }

    private func journalSharedChanges() throws {
        let changedModels = modelContext.insertedModelsArray + modelContext.changedModelsArray
        let entities = try changedModels.compactMap(SharedRecordCodec.entity)
        let records = try modelContext.fetch(FetchDescriptor<SharedSyncRecord>())
        let existing = Dictionary(keepingFirst: records.map { ($0.key, $0) })
        let counter = records.map(\.counter).max() ?? 0
        guard counter < Int64.max else { throw StoreError.numericOverflow }
        let revision = SharedRevision(counter: counter + 1, device: sharedDeviceID)
        let removedKeys = Set(modelContext.deletedModelsArray.compactMap(SharedRecordCodec.key))
        if let sharedDescriptor {
            for entity in entities { try SharedRecordCodec.validateShape(entity, workspaceID: sharedDescriptor.id) }
        }
        for entity in entities {
            if let record = existing[entity.key] {
                let previous = try record.envelope()
                guard !previous.deleted else { throw WorkspaceSharingError.invalidData }
                if previous.entity.payload != entity.payload {
                    record.envelopeData = try SharedRecordCodec.encode(SharedEnvelope(entity: entity, revision: revision, deleted: false))
                    record.counter = revision.counter
                    record.pending = true
                }
            } else {
                modelContext.insert(try SharedSyncRecord(SharedEnvelope(entity: entity, revision: revision, deleted: false), pending: true))
            }
        }
        for record in records where removedKeys.contains(record.key) {
            var previous = try record.envelope()
            guard !previous.deleted else { continue }
            previous.deleted = true
            previous.revision = revision
            record.envelopeData = try SharedRecordCodec.encode(previous)
            record.counter = revision.counter
            record.pending = true
        }
    }

    func pendingSharedEnvelopes() throws -> [SharedEnvelope] {
        try modelContext.fetch(FetchDescriptor<SharedSyncRecord>(predicate: #Predicate { $0.pending }))
            .map { try $0.envelope() }
    }

    func sharedRecordData(key: String) throws -> (SharedEnvelope, Data?)? {
        guard let record = try modelContext.fetch(FetchDescriptor<SharedSyncRecord>(predicate: #Predicate { $0.key == key })).first else { return nil }
        return (try record.envelope(), record.systemFields)
    }

    func acknowledgeShared(_ envelope: SharedEnvelope, systemFields: Data) throws {
        let key = envelope.entity.key
        guard let record = try modelContext.fetch(FetchDescriptor<SharedSyncRecord>(predicate: #Predicate { $0.key == key })).first else { return }
        record.systemFields = systemFields
        if try record.envelope() == envelope { record.pending = false }
        try modelContext.save()
    }

    func receiveShared(_ changes: [(SharedEnvelope, Data)]) throws {
        guard !sharedWriteLocked else { throw WorkspaceSharingError.unavailable }
        do {
            for (remote, fields) in changes {
                let key = remote.entity.key
                if let record = try modelContext.fetch(FetchDescriptor<SharedSyncRecord>(predicate: #Predicate { $0.key == key })).first {
                    let winner = SharedEnvelope.merged(try record.envelope(), remote)
                    record.envelopeData = try SharedRecordCodec.encode(winner)
                    record.counter = max(record.counter, remote.revision.counter, winner.revision.counter)
                    record.pending = winner != remote
                    record.systemFields = fields
                } else {
                    let record = try SharedSyncRecord(remote, pending: false)
                    record.systemFields = fields
                    modelContext.insert(record)
                }
            }
            try SharedRecordCodec.clear(modelContext)
            guard let sharedDescriptor else { throw WorkspaceSharingError.invalidData }
            let live = try modelContext.fetch(FetchDescriptor<SharedSyncRecord>()).compactMap { record -> SharedEntity? in
                let envelope = try record.envelope()
                return envelope.deleted ? nil : envelope.entity
            }
            for entity in try SharedRecordCodec.projection(live, workspaceID: sharedDescriptor.id) {
                try SharedRecordCodec.insert(entity, into: modelContext)
            }
            try rebuildSummariesFromTransactions(save: false)
            try modelContext.save()
            balanceCache = nil
        } catch {
            modelContext.rollback()
            balanceCache = nil
            throw error
        }
    }

    func installSharedSnapshot(_ entities: [SharedEntity]) throws {
        do {
            guard try modelContext.fetch(FetchDescriptor<SharedSyncRecord>()).isEmpty else { return }
            for entity in entities { try SharedRecordCodec.insert(entity, into: modelContext) }
            try rebuildSummariesFromTransactions(save: false)
            try commit()
        } catch { modelContext.rollback(); throw error }
    }

    func sharingSnapshot(workspaceID: UUID) throws -> [SharedEntity] {
        let entities = try SharedRecordCodec.capture(modelContext)
        let accounts = try modelContext.fetch(FetchDescriptor<AccountRecord>()).filter { $0.workspaceId == workspaceID }
        let ids = Set(accounts.map(\.id))
        let categories = try modelContext.fetch(FetchDescriptor<CategoryRecord>()).filter { $0.workspaceId == nil || $0.workspaceId == workspaceID }
        let categoryIDs = Set(categories.map(\.id))
        let goalIDs = Set(try modelContext.fetch(FetchDescriptor<GoalRecord>()).filter { $0.workspaceId == workspaceID }.map(\.id))
        let scopedTransactions = try modelContext.fetch(FetchDescriptor<TransactionRecord>()).filter { ids.contains($0.accountId) }
        let scopedRules = try modelContext.fetch(FetchDescriptor<MerchantCategoryRuleRecord>()).filter { categoryIDs.contains($0.categoryId) }
        let merchantIDs = Set(scopedTransactions.compactMap(\.merchantId) + scopedRules.map(\.merchantId))
        return try entities.filter { entity in
            let object = try JSONSerialization.jsonObject(with: entity.payload) as? [String: Any] ?? [:]
            func uuid(_ key: String) -> UUID? { (object[key] as? String).flatMap(UUID.init(uuidString:)) }
            switch entity.kind {
            case "Workspace": return entity.id == workspaceID
            case "Account": return ids.contains(entity.id)
            case "Category": return categoryIDs.contains(entity.id)
            case "Budget", "Subscription", "Goal": return uuid("workspaceId") == workspaceID
            case "GoalEntry":
                return uuid("workspaceId") == workspaceID && uuid("goalId").map(goalIDs.contains) == true
            case "QuickTemplate":
                return uuid("workspaceId") == workspaceID && uuid("accountId").map(ids.contains) == true
                    && [uuid("categoryId"), uuid("subcategoryId")].compactMap { $0 }.allSatisfy(categoryIDs.contains)
            case "Transaction", "RecurringRule":
                let source = uuid("accountId").map(ids.contains) ?? false
                let target = uuid("transferToAccountId").map(ids.contains)
                if (source && target == false) || (!source && target == true) { throw WorkspaceSharingError.crossWorkspaceTransfer }
                return source
            case "MerchantCategoryRule": return uuid("categoryId").map(categoryIDs.contains) ?? false
            case "Merchant": return merchantIDs.contains(entity.id)
            default: return false
            }
        }
    }

    func beginSharedMigration(_ descriptor: SharedWorkspaceDescriptor, sourceID: UUID) throws -> [SharedEntity] {
        if let marker = try modelContext.fetch(FetchDescriptor<SharedMigrationRecord>(predicate: #Predicate { $0.id == sourceID })).first {
            guard let backup = marker.backup else { throw WorkspaceSharingError.invalidData }
            return try JSONDecoder().decode([SharedEntity].self, from: backup)
        }
        let snapshot = try sharingSnapshot(workspaceID: sourceID)
        let remapped = try WorkspaceSharingService.remap(snapshot, sourceID: sourceID, descriptor: descriptor)
        try WorkspaceSharingService.validate(remapped, workspaceID: descriptor.id)
        let backup = try SharedRecordCodec.encode(snapshot)
        do {
            modelContext.insert(SharedMigrationRecord(id: sourceID, sharedID: descriptor.id,
                zoneName: descriptor.zoneName, ownerName: descriptor.accountName, timeZone: descriptor.timeZone,
                backup: backup))
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw error
        }
        return snapshot
    }

    func retargetSharedMigration(sourceID: UUID, to descriptor: SharedWorkspaceDescriptor) throws {
        guard let marker = try modelContext.fetch(FetchDescriptor<SharedMigrationRecord>(predicate: #Predicate { $0.id == sourceID })).first,
              !marker.ready else { return }
        marker.sharedID = descriptor.id
        marker.zoneName = descriptor.zoneName
        try modelContext.save()
    }

    func finishSharedMigration(sourceID: UUID) throws {
        guard let marker = try modelContext.fetch(FetchDescriptor<SharedMigrationRecord>(predicate: #Predicate { $0.id == sourceID })).first else { throw WorkspaceSharingError.invalidData }
        marker.ready = true
        try modelContext.save()
    }

    func cancelUnfinishedSharedMigrations() throws {
        let unfinished = try modelContext.fetch(FetchDescriptor<SharedMigrationRecord>(predicate: #Predicate { !$0.ready }))
        guard !unfinished.isEmpty else { return }
        do {
            unfinished.forEach(modelContext.delete)
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw error
        }
    }

    func sharedMigrations() throws -> [SharedWorkspaceDescriptor] {
        try modelContext.fetch(FetchDescriptor<SharedMigrationRecord>()).map {
            SharedWorkspaceDescriptor(id: $0.sharedID, zoneName: $0.zoneName, ownerName: "__defaultOwner__",
                isOwner: true, timeZone: $0.timeZone, accountName: $0.ownerName, ready: $0.ready, sourceID: $0.id)
        }
    }

    func archivedWorkspaceIDs() throws -> Set<UUID> {
        Set(try modelContext.fetch(FetchDescriptor<SharedMigrationRecord>()).map(\.id))
    }

    private func archivedAccountIDs() throws -> Set<UUID> {
        guard sharedDescriptor == nil else { return [] }
        let archived = try archivedWorkspaceIDs()
        return Set(try modelContext.fetch(FetchDescriptor<AccountRecord>()).filter { archived.contains($0.workspaceId) }.map(\.id))
    }

    private func rejectArchivedWrites() throws {
        let archived = try archivedWorkspaceIDs()
        guard !archived.isEmpty else { return }
        let accounts = try archivedAccountIDs()
        for model in modelContext.insertedModelsArray + modelContext.changedModelsArray + modelContext.deletedModelsArray {
            let blocked: Bool
            switch model {
            case let value as WorkspaceRecord: blocked = archived.contains(value.id)
            case let value as AccountRecord: blocked = archived.contains(value.workspaceId)
            case let value as CategoryRecord: blocked = value.workspaceId.map(archived.contains) ?? false
            case let value as BudgetRecord: blocked = archived.contains(value.workspaceId)
            case let value as SubscriptionRecord: blocked = archived.contains(value.workspaceId)
            case let value as GoalRecord: blocked = archived.contains(value.workspaceId)
            case let value as GoalEntryRecord: blocked = archived.contains(value.workspaceId)
            case let value as QuickTemplateRecord: blocked = archived.contains(value.workspaceId)
            case let value as TransactionRecord: blocked = accounts.contains(value.accountId) || value.transferToAccountId.map(accounts.contains) == true
            case let value as RecurringRuleRecord: blocked = accounts.contains(value.accountId)
            default: blocked = false
            }
            if blocked { throw WorkspaceSharingError.migrationInProgress }
        }
    }
}

extension RolynStore {
    func hasTransaction(id: UUID) throws -> Bool { try fetchTransaction(id: id) != nil }
}

extension RolynStore {
    func clearSharedProjection() throws {
        do {
            try SharedRecordCodec.clear(modelContext)
            for row in try modelContext.fetch(FetchDescriptor<SharedSyncRecord>()) { modelContext.delete(row) }
            try modelContext.save()
            balanceCache = nil
        } catch { modelContext.rollback(); throw error }
    }
}

struct ArchivedWorkspaceRecoverySummary: Equatable, Sendable {
    let sourceID: UUID
    let addedCount: Int
    let updatedCount: Int
    let deletedCount: Int

    var totalChangedCount: Int { addedCount + updatedCount + deletedCount }
    var hasChanges: Bool { totalChangedCount > 0 }
}

extension RolynStore {
    func migrationBackup(sourceID: UUID) throws -> [SharedEntity] {
        guard let marker = try modelContext.fetch(FetchDescriptor<SharedMigrationRecord>(predicate: #Predicate { $0.id == sourceID })).first,
              let backup = marker.backup else { throw WorkspaceSharingError.unavailable }
        return try JSONDecoder().decode([SharedEntity].self, from: backup)
    }

    func archivedWorkspaceRecoverySummary(sourceID: UUID) throws -> ArchivedWorkspaceRecoverySummary {
        guard sharedDescriptor == nil else { throw WorkspaceSharingError.invalidData }
        let original = try migrationBackup(sourceID: sourceID)
        let current = try sharingSnapshot(workspaceID: sourceID)
        let before = Dictionary(original.map { ($0.key, $0.payload) }, uniquingKeysWith: { first, _ in first })
        let after = Dictionary(current.map { ($0.key, $0.payload) }, uniquingKeysWith: { first, _ in first })
        return ArchivedWorkspaceRecoverySummary(
            sourceID: sourceID,
            addedCount: after.keys.filter { before[$0] == nil }.count,
            updatedCount: after.keys.filter { before[$0] != nil && before[$0] != after[$0] }.count,
            deletedCount: before.keys.filter { after[$0] == nil }.count
        )
    }

    func recoverLatestArchivedWorkspace(sourceID: UUID) throws -> UUID {
        guard sharedDescriptor == nil,
              let marker = try modelContext.fetch(FetchDescriptor<SharedMigrationRecord>(predicate: #Predicate { $0.id == sourceID })).first
        else { throw WorkspaceSharingError.unavailable }
        let current = try sharingSnapshot(workspaceID: sourceID)
        let recoveredID = UUID()
        let descriptor = SharedWorkspaceDescriptor(
            id: recoveredID, zoneName: marker.zoneName, ownerName: "__defaultOwner__",
            isOwner: true, timeZone: marker.timeZone, accountName: marker.ownerName,
            ready: true, sourceID: sourceID
        )
        var recovered = try WorkspaceSharingService.remap(current, sourceID: sourceID, descriptor: descriptor)
        if let index = recovered.firstIndex(where: { $0.kind == "Workspace" }) {
            var workspace = try JSONDecoder().decode(SharedWorkspaceValue.self, from: recovered[index].payload)
            workspace.name += " (Recovered latest)"
            recovered[index].payload = try SharedRecordCodec.encode(workspace)
        }
        try WorkspaceSharingService.validate(recovered, workspaceID: recoveredID)
        try restorePersonalSnapshot(recovered)
        return recoveredID
    }

    func restorePersonalSnapshot(_ snapshot: [SharedEntity]) throws {
        guard sharedDescriptor == nil else { throw WorkspaceSharingError.invalidData }
        do {
            let existing = Set(try SharedRecordCodec.capture(modelContext).map(\.key))
            for entity in snapshot {
                if existing.contains(entity.key) {
                    guard entity.kind == "Merchant" || entity.id == Category.uncategorizedId else { throw WorkspaceSharingError.invalidData }
                    continue
                }
                try SharedRecordCodec.insert(entity, into: modelContext)
            }
            try rebuildSummariesFromTransactions(save: false)
            try commit()
        } catch { modelContext.rollback(); throw error }
    }
}


extension RolynStore {
    func quickTemplates(workspaceId: UUID) throws -> [QuickTemplate] {
        try modelContext.fetch(FetchDescriptor<QuickTemplateRecord>(predicate: #Predicate { $0.workspaceId == workspaceId }))
            .sorted { $0.createdAt == $1.createdAt ? $0.id.uuidString < $1.id.uuidString : $0.createdAt < $1.createdAt }
            .map { QuickTemplateValue($0).template }
    }

    func saveQuickTemplate(_ template: QuickTemplate) throws {
        let value = QuickTemplateValue(template), id = template.id
        if let record = try modelContext.fetch(FetchDescriptor<QuickTemplateRecord>(predicate: #Predicate { $0.id == id })).first {
            value.write(to: record)
        } else {
            value.insert(into: modelContext)
        }
        try commit()
    }

    func deleteQuickTemplate(id: UUID, workspaceId: UUID) throws {
        for record in try modelContext.fetch(FetchDescriptor<QuickTemplateRecord>(predicate: #Predicate { $0.id == id })) {
            modelContext.delete(record)
        }
        try commit()
    }

    func goals(workspaceId: UUID?) throws -> [SavingsGoal] {
        let entries = Dictionary(grouping: try every(GoalEntryRecord.self), by: \.goalId)
        return try every(GoalRecord.self)
            .filter { workspaceId == nil || $0.workspaceId == workspaceId }
            .sorted { $0.createdAt == $1.createdAt ? $0.id.uuidString < $1.id.uuidString : $0.createdAt < $1.createdAt }
            .map { record in
                GoalValue(record).goal(entries: (entries[record.id] ?? [])
                    .map { SavingsGoal.Entry(id: $0.id, amountMinor: $0.amountMinor, date: $0.date) }
                    .sorted { $0.date == $1.date ? $0.id.uuidString < $1.id.uuidString : $0.date > $1.date })
            }
    }

    func saveGoal(_ goal: SavingsGoal) throws {
        let value = GoalValue(goal)
        if let record = try goalRecord(goal.id) {
            value.write(to: record)
        } else {
            value.insert(into: modelContext)
        }
        try commit()
    }

    func deleteGoal(id: UUID) throws {
        guard let record = try goalRecord(id) else { return }
        for entry in try modelContext.fetch(FetchDescriptor<GoalEntryRecord>(predicate: #Predicate { $0.goalId == id })) {
            modelContext.delete(entry)
        }
        modelContext.delete(record)
        try commit()
    }

    func saveGoalEntry(_ entry: SavingsGoal.Entry, goalId: UUID) throws {
        guard let goal = try goalRecord(goalId) else { return }
        let id = entry.id
        if let record = try modelContext.fetch(FetchDescriptor<GoalEntryRecord>(predicate: #Predicate { $0.id == id })).first {
            record.amountMinor = entry.amountMinor
            record.date = entry.date
        } else {
            modelContext.insert(GoalEntryRecord(id: id, goalId: goalId, workspaceId: goal.workspaceId,
                                                amountMinor: entry.amountMinor, date: entry.date))
        }
        try commit()
    }

    func deleteGoalEntry(id: UUID, goalId: UUID) throws {
        for entry in try modelContext.fetch(FetchDescriptor<GoalEntryRecord>(predicate: #Predicate { $0.id == id && $0.goalId == goalId })) {
            modelContext.delete(entry)
        }
        try commit()
    }

    private func goalRecord(_ id: UUID) throws -> GoalRecord? {
        try modelContext.fetch(FetchDescriptor<GoalRecord>(predicate: #Predicate { $0.id == id })).first
    }

    func subscriptionItems(workspaceId: UUID?) throws -> [Subscription] {
        try modelContext.fetch(FetchDescriptor<SubscriptionRecord>()).filter { workspaceId == nil || $0.workspaceId == workspaceId }.map {
            Subscription(id: $0.id, name: $0.name,
                amount: Money(amountMinor: $0.amountMinor, currency: Currency(code: $0.currencyCode, minorUnitExponent: $0.currencyExponent)),
                cadence: Subscription.Cadence(rawValue: $0.cadence) ?? .monthly,
                nextChargeDate: $0.nextChargeDate, colorHex: UInt32($0.colorHex), logoData: $0.imageData)
        }
    }
    func saveSubscription(_ subscription: Subscription, workspaceId: UUID) throws {
        let id = subscription.id
        if let row = try modelContext.fetch(FetchDescriptor<SubscriptionRecord>(predicate: #Predicate { $0.id == id })).first {
            row.name = subscription.name; row.amountMinor = subscription.amount.amountMinor
            row.currencyCode = subscription.currency.code; row.currencyExponent = subscription.currency.minorUnitExponent
            row.cadence = subscription.cadence.rawValue; row.nextChargeDate = subscription.nextChargeDate
            row.colorHex = Int(subscription.colorHex); row.imageData = subscription.logoData
        } else {
            modelContext.insert(SubscriptionRecord(id: id, workspaceId: workspaceId, name: subscription.name,
                amountMinor: subscription.amount.amountMinor, currencyCode: subscription.currency.code,
                currencyExponent: subscription.currency.minorUnitExponent, cadence: subscription.cadence.rawValue,
                nextChargeDate: subscription.nextChargeDate, colorHex: Int(subscription.colorHex), imageData: subscription.logoData))
        }
        try commit()
    }
    func deleteSubscription(id: UUID) throws {
        for row in try modelContext.fetch(FetchDescriptor<SubscriptionRecord>(predicate: #Predicate { $0.id == id })) { modelContext.delete(row) }
        try commit()
    }
    func migrateLegacySubscriptions(_ subscriptions: [Subscription]) throws {
        guard try !archivedWorkspaceIDs().contains(Workspace.defaultId) else { return }
        let existing = Set(try subscriptionItems(workspaceId: nil).map(\.id))
        for subscription in subscriptions where !existing.contains(subscription.id) {
            try saveSubscription(subscription, workspaceId: Workspace.defaultId)
        }
    }
}

extension RolynStore: BackupStore {
    func makeBackupArchive(createdAt: Date) async throws -> BackupArchive {
        try backupSnapshot(createdAt: createdAt)
    }

    private func backupSnapshot(createdAt: Date) throws -> BackupArchive {
        let tombstones = Set(try every(DeletedSeedCategoryRecord.self).map(\.id)).union(DeletedSeedCategories.load())
        let accountIDs = Set(try every(AccountRecord.self).map(\.id))
        let goalIDs = Set(try every(GoalRecord.self).map(\.id))
        let goalEntries = try every(GoalEntryRecord.self).filter { goalIDs.contains($0.goalId) }
        let quickTemplates = try every(QuickTemplateRecord.self).filter { accountIDs.contains($0.accountId) }
        return BackupArchive(
            createdAt: createdAt,
            workspaces: try every(WorkspaceRecord.self).map {
                .init(id: $0.id, name: $0.name, icon: $0.icon, colorHex: $0.colorHex, sortOrder: $0.sortOrder)
            }.sorted(by: Self.byID),
            accounts: try every(AccountRecord.self).map {
                .init(id: $0.id, workspaceId: $0.workspaceId, name: $0.name, iconAsset: $0.iconAsset,
                      iconColorHex: $0.iconColorHex, imageData: $0.imageData, currencyCode: $0.currencyCode,
                      currencyExponent: $0.currencyExponent, initialBalanceMinor: $0.initialBalanceMinor,
                      sortOrder: $0.sortOrder, includeInBalance: $0.includeInBalance, isMain: $0.isMain)
            }.sorted(by: Self.byID),
            categories: try every(CategoryRecord.self).map {
                .init(id: $0.id, workspaceId: $0.workspaceId, key: $0.key, name: $0.name, icon: $0.icon,
                      colorHex: $0.colorHex, parentId: $0.parentId, sortOrder: $0.sortOrder,
                      isSystem: $0.isSystem, kindRaw: $0.kindRaw, imageData: $0.imageData,
                      groupId: $0.group?.id, groupName: $0.group?.name, groupIcon: $0.group?.icon,
                      groupColorHex: $0.group.map { Int($0.colorHex) })
            }.sorted(by: Self.byID),
            transactions: try every(TransactionRecord.self).map {
                .init(id: $0.id, amountMinor: $0.amountMinor, currencyCode: $0.currencyCode,
                      currencyExponent: $0.currencyExponent, kindRaw: $0.kindRaw,
                      transferToAccountId: $0.transferToAccountId, date: $0.date, accountId: $0.accountId,
                      categoryId: $0.categoryId, subcategoryId: $0.subcategoryId, merchantId: $0.merchantId,
                      originalMerchantName: $0.originalMerchantName,
                      categorizationSourceRaw: $0.categorizationSourceRaw,
                      categorizationConfidenceRaw: $0.categorizationConfidenceRaw, comment: $0.comment,
                      needsReview: $0.needsReview, recurringRuleId: $0.recurringRuleId, importKey: $0.importKey,
                      receivedMinor: $0.receivedMinor, receivedCurrencyCode: $0.receivedCurrencyCode,
                      receivedCurrencyExponent: $0.receivedCurrencyExponent)
            }.sorted(by: Self.byID),
            recurringRules: try every(RecurringRuleRecord.self).map {
                .init(id: $0.id, name: $0.name, amountMinor: $0.amountMinor, currencyCode: $0.currencyCode,
                      currencyExponent: $0.currencyExponent, kindRaw: $0.kindRaw,
                      transferToAccountId: $0.transferToAccountId, accountId: $0.accountId,
                      categoryId: $0.categoryId, comment: $0.comment, monthlyDay: $0.monthlyDay,
                      nextFireDate: $0.nextFireDate, scheduleKindRaw: $0.scheduleKindRaw,
                      scheduleMonth: $0.scheduleMonth)
            }.sorted(by: Self.byID),
            budgets: try every(BudgetRecord.self).map {
                .init(id: $0.id, workspaceId: $0.workspaceId, categoryId: $0.categoryId, limitMinor: $0.limitMinor,
                      currencyCode: $0.currencyCode, currencyExponent: $0.currencyExponent,
                      rolloverSince: $0.rolloverSince, rolloverBaseMinor: $0.rolloverBaseMinor)
            }.sorted(by: Self.byID),
            subscriptions: try every(SubscriptionRecord.self).map {
                .init(id: $0.id, workspaceId: $0.workspaceId, name: $0.name, amountMinor: $0.amountMinor,
                      currencyCode: $0.currencyCode, currencyExponent: $0.currencyExponent, cadence: $0.cadence,
                      nextChargeDate: $0.nextChargeDate, colorHex: $0.colorHex, imageData: $0.imageData)
            }.sorted(by: Self.byID),
            merchants: try every(MerchantRecord.self).map {
                .init(id: $0.id, canonicalName: $0.canonicalName, aliases: $0.aliases)
            }.sorted(by: Self.byID),
            merchantRules: try every(MerchantCategoryRuleRecord.self).map {
                .init(id: $0.id, merchantId: $0.merchantId, categoryId: $0.categoryId,
                      subcategoryId: $0.subcategoryId, sourceRaw: $0.sourceRaw, createdAt: $0.createdAt)
            }.sorted(by: Self.byID),
            deletedSeedCategoryIds: tombstones.sorted { $0.uuidString < $1.uuidString },
            goals: try nonEmpty(every(GoalRecord.self).map(GoalValue.init)),
            goalEntries: nonEmpty(goalEntries.map(GoalEntryValue.init)),
            quickTemplates: nonEmpty(quickTemplates.map(QuickTemplateValue.init))
        ).stampedWithOldestReadableVersion()
    }

    func restore(from archive: BackupArchive) async throws {
        try validateArchiveForRestore(archive)
        try performRestore(from: archive)
    }

    func restoreSafely(
        from archive: BackupArchive,
        createdAt: Date,
        saveCurrent: @Sendable (BackupArchive) throws -> Void
    ) async throws {
        try validateArchiveForRestore(archive)
        let current = try backupSnapshot(createdAt: createdAt)
        try current.validate()
        try saveCurrent(current)
        try performRestore(from: archive)
    }

    private func validateArchiveForRestore(_ archive: BackupArchive) throws {
        try archive.validate()
        guard try modelContext.fetchCount(FetchDescriptor<SharedMigrationRecord>()) == 0 else {
            throw WorkspaceSharingError.sharedSpacesExist
        }
    }

    private func performRestore(from archive: BackupArchive) throws {
        do {
            try deleteEvery(TransactionRecord.self)
            try deleteEvery(DailySummaryRecord.self)
            try deleteEvery(RecurringRuleRecord.self)
            try deleteEvery(AccountRecord.self)
            try deleteEvery(CategoryRecord.self)
            try deleteEvery(BudgetRecord.self)
            try deleteEvery(SubscriptionRecord.self)
            try deleteEvery(GoalRecord.self)
            try deleteEvery(GoalEntryRecord.self)
            try deleteEvery(QuickTemplateRecord.self)
            try deleteEvery(MerchantCategoryRuleRecord.self)
            try deleteEvery(MerchantRecord.self)
            try deleteEvery(WorkspaceRecord.self)
            try deleteEvery(DeletedSeedCategoryRecord.self)
            insert(archive)
            _ = try seedRecordsIfNeeded(includeLegacyTombstones: false)
            try rebuildSummariesFromTransactions(save: false)
            try commit()
        } catch {
            modelContext.rollback()
            balanceCache = nil
            throw error
        }
        DeletedSeedCategories.clear()
    }

    private func insert(_ archive: BackupArchive) {
        for entry in archive.workspaces {
            modelContext.insert(WorkspaceRecord(
                id: entry.id, name: entry.name, icon: entry.icon, colorHex: entry.colorHex, sortOrder: entry.sortOrder
            ))
        }
        for entry in archive.accounts {
            modelContext.insert(AccountRecord(
                id: entry.id, workspaceId: entry.workspaceId, name: entry.name, iconAsset: entry.iconAsset,
                iconColorHex: entry.iconColorHex, imageData: entry.imageData, currencyCode: entry.currencyCode,
                currencyExponent: entry.currencyExponent, initialBalanceMinor: entry.initialBalanceMinor,
                sortOrder: entry.sortOrder, includeInBalance: entry.includeInBalance, isMain: entry.isMain
            ))
        }
        for entry in archive.categories {
            modelContext.insert(CategoryRecord(
                id: entry.id, workspaceId: entry.workspaceId, name: entry.name, icon: entry.icon,
                colorHex: entry.colorHex, parentId: entry.parentId, key: entry.key, sortOrder: entry.sortOrder,
                isSystem: entry.isSystem, kindRaw: entry.kindRaw, imageData: entry.imageData, group: entry.group
            ))
        }
        for entry in archive.transactions {
            modelContext.insert(TransactionRecord(
                id: entry.id, amountMinor: entry.amountMinor, currencyCode: entry.currencyCode,
                currencyExponent: entry.currencyExponent, kindRaw: entry.kindRaw,
                transferToAccountId: entry.transferToAccountId, date: entry.date, accountId: entry.accountId,
                categoryId: entry.categoryId, subcategoryId: entry.subcategoryId, merchantId: entry.merchantId,
                originalMerchantName: entry.originalMerchantName,
                categorizationSourceRaw: entry.categorizationSourceRaw,
                categorizationConfidenceRaw: entry.categorizationConfidenceRaw, comment: entry.comment,
                needsReview: entry.needsReview, recurringRuleId: entry.recurringRuleId, importKey: entry.importKey,
                receivedMinor: entry.receivedMinor, receivedCurrencyCode: entry.receivedCurrencyCode,
                receivedCurrencyExponent: entry.receivedCurrencyExponent
            ))
        }
        for entry in archive.recurringRules {
            modelContext.insert(RecurringRuleRecord(
                id: entry.id, name: entry.name, amountMinor: entry.amountMinor, currencyCode: entry.currencyCode,
                currencyExponent: entry.currencyExponent, kindRaw: entry.kindRaw,
                transferToAccountId: entry.transferToAccountId, accountId: entry.accountId,
                categoryId: entry.categoryId, comment: entry.comment, monthlyDay: entry.monthlyDay,
                nextFireDate: entry.nextFireDate, scheduleKindRaw: entry.scheduleKindRaw,
                scheduleMonth: entry.scheduleMonth
            ))
        }
        for entry in archive.budgets {
            modelContext.insert(BudgetRecord(
                id: entry.id, workspaceId: entry.workspaceId, categoryId: entry.categoryId,
                limitMinor: entry.limitMinor, currencyCode: entry.currencyCode, currencyExponent: entry.currencyExponent,
                rollover: entry.rolloverSince.map { .init(since: $0, baseMinor: entry.rolloverBaseMinor ?? 0) }
            ))
        }
        for entry in archive.subscriptions {
            modelContext.insert(SubscriptionRecord(
                id: entry.id, workspaceId: entry.workspaceId, name: entry.name, amountMinor: entry.amountMinor,
                currencyCode: entry.currencyCode, currencyExponent: entry.currencyExponent, cadence: entry.cadence,
                nextChargeDate: entry.nextChargeDate, colorHex: entry.colorHex, imageData: entry.imageData
            ))
        }
        for goal in archive.goals ?? [] { goal.insert(into: modelContext) }
        for entry in archive.goalEntries ?? [] { entry.insert(into: modelContext) }
        for template in archive.quickTemplates ?? [] { template.insert(into: modelContext) }
        for entry in archive.merchants {
            modelContext.insert(MerchantRecord(id: entry.id, canonicalName: entry.canonicalName, aliases: entry.aliases))
        }
        for entry in archive.merchantRules {
            modelContext.insert(MerchantCategoryRuleRecord(
                id: entry.id, merchantId: entry.merchantId, categoryId: entry.categoryId,
                subcategoryId: entry.subcategoryId, sourceRaw: entry.sourceRaw, createdAt: entry.createdAt
            ))
        }
        for id in archive.deletedSeedCategoryIds {
            modelContext.insert(DeletedSeedCategoryRecord(id: id))
        }
    }

    private func every<T: PersistentModel>(_ type: T.Type) throws -> [T] {
        try modelContext.fetch(FetchDescriptor<T>())
    }

    private func nonEmpty<T: Identifiable>(_ values: [T]) -> [T]? where T.ID == UUID {
        values.isEmpty ? nil : values.sorted(by: Self.byID)
    }

    private func deleteEvery<T: PersistentModel>(_ type: T.Type) throws {
        for record in try every(type) { modelContext.delete(record) }
    }

    private static func byID<T: Identifiable>(_ lhs: T, _ rhs: T) -> Bool where T.ID == UUID {
        lhs.id.uuidString < rhs.id.uuidString
    }
}

// Shared import ids are deterministic, so devices importing the same file agree. A tombstone
// wins every merge (`SharedEnvelope.merged`), so a deleted id can never come back: derive the
// next id from it. Devices that saw the same tombstones derive the same id.
private struct LiveSharedIDs {
    private let records: [String: SharedSyncRecord]

    init(_ records: [SharedSyncRecord]) {
        self.records = Dictionary(keepingFirst: records.map { ($0.key, $0) })
    }

    func live(_ id: UUID, kind: String) -> UUID {
        var id = id
        while let record = records["\(kind):\(id.uuidString.lowercased())"],
              (try? record.envelope())?.deleted == true {
            id = SharedIdentity.uuid("recreated:\(kind):\(id.uuidString.lowercased())")
        }
        return id
    }
}

private struct ImportDuplicateIndex {
    private var byId: [UUID: TransactionRecord] = [:]
    private var byKey: [String: TransactionRecord] = [:]
    private var byLooseKey: [String: TransactionRecord] = [:]

    init(_ records: [TransactionRecord]) {
        for record in records {
            if byId[record.id] == nil { byId[record.id] = record }
            guard let key = record.importKey else { continue }
            if byKey[key] == nil { byKey[key] = record }
            let loose = TransactionImporter.normalizedImportKey(key, ignoringWallet: true)
            if byLooseKey[loose] == nil { byLooseKey[loose] = record }
        }
    }

    func record(for row: ImportedRow) -> TransactionRecord? {
        if let sourceId = row.sourceId { return byId[sourceId] }
        if let record = byKey[row.importKey] { return record }
        guard row.deduplicationIgnoresWallet else { return nil }
        return byLooseKey[TransactionImporter.normalizedImportKey(row.importKey, ignoringWallet: true)]
    }
}

private extension TransactionKind {
    var categoryKind: CategoryKind {
        if case .income = self { return .income }
        return .expense
    }
}

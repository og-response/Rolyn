import Foundation
import SwiftData

// Explicit wire values keep CloudKit payloads independent of SwiftData storage metadata.
struct SharedWorkspaceValue: Codable, Sendable {
    var id: UUID
    var name: String
    var icon: String
    var colorHex: Int
    var sortOrder: Int
    init(_ record: WorkspaceRecord) {
        id = record.id
        name = record.name
        icon = record.icon
        colorHex = record.colorHex
        sortOrder = record.sortOrder
    }
    func insert(into context: ModelContext) {
        let record = WorkspaceRecord(id: id, name: name, icon: icon, colorHex: colorHex, sortOrder: sortOrder)
        context.insert(record)
    }
}
struct SharedAccountValue: Codable, Sendable {
    var id: UUID
    var workspaceId: UUID
    var name: String
    var iconAsset: String
    var iconColorHex: Int
    var imageData: Data?
    var currencyCode: String
    var currencyExponent: Int
    var initialBalanceMinor: Int
    var sortOrder: Int
    var includeInBalance: Bool
    var isMain: Bool
    init(_ record: AccountRecord) {
        id = record.id
        workspaceId = record.workspaceId
        name = record.name
        iconAsset = record.iconAsset
        iconColorHex = record.iconColorHex
        imageData = record.imageData
        currencyCode = record.currencyCode
        currencyExponent = record.currencyExponent
        initialBalanceMinor = record.initialBalanceMinor
        sortOrder = record.sortOrder
        includeInBalance = record.includeInBalance
        isMain = record.isMain
    }
    func insert(into context: ModelContext) {
        let record = AccountRecord(id: id, workspaceId: workspaceId, name: name, iconAsset: iconAsset, iconColorHex: iconColorHex, imageData: imageData, currencyCode: currencyCode, currencyExponent: currencyExponent, initialBalanceMinor: initialBalanceMinor, sortOrder: sortOrder, includeInBalance: includeInBalance, isMain: isMain)
        context.insert(record)
    }
}
struct SharedCategoryValue: Codable, Sendable {
    var id: UUID
    var workspaceId: UUID?
    var key: String
    var name: String
    var icon: String
    var colorHex: Int
    var parentId: UUID?
    var sortOrder: Int
    var isSystem: Bool
    var kindRaw: Int
    var imageData: Data?
    var groupId: UUID?
    var groupName: String?
    var groupIcon: String?
    var groupColorHex: Int?
    init(_ record: CategoryRecord) {
        id = record.id
        workspaceId = record.workspaceId
        key = record.key
        name = record.name
        icon = record.icon
        colorHex = record.colorHex
        parentId = record.parentId
        sortOrder = record.sortOrder
        isSystem = record.isSystem
        kindRaw = record.kindRaw
        imageData = record.imageData
        groupId = record.group?.id
        groupName = record.group?.name
        groupIcon = record.group?.icon
        groupColorHex = record.group.map { Int($0.colorHex) }
    }
    func insert(into context: ModelContext) {
        let record = CategoryRecord(id: id, workspaceId: workspaceId, name: name, icon: icon, colorHex: colorHex, parentId: parentId, key: key, sortOrder: sortOrder, isSystem: isSystem, kindRaw: kindRaw, imageData: imageData)
        record.groupId = groupId
        record.groupName = groupName
        record.groupIcon = groupIcon
        record.groupColorHex = groupColorHex
        context.insert(record)
    }
}
struct SharedTransactionValue: Codable, Sendable {
    var id: UUID
    var amountMinor: Int
    var currencyCode: String
    var currencyExponent: Int
    var kindRaw: Int
    var transferToAccountId: UUID?
    var date: Date
    var accountId: UUID
    var categoryId: UUID?
    var subcategoryId: UUID?
    var merchantId: UUID?
    var originalMerchantName: String?
    var categorizationSourceRaw: String
    var categorizationConfidenceRaw: Int
    var comment: String
    var needsReview: Bool
    var recurringRuleId: UUID?
    var importKey: String?
    var receivedMinor: Int?
    var receivedCurrencyCode: String?
    var receivedCurrencyExponent: Int?
    init(_ record: TransactionRecord) {
        id = record.id
        amountMinor = record.amountMinor
        currencyCode = record.currencyCode
        currencyExponent = record.currencyExponent
        kindRaw = record.kindRaw
        transferToAccountId = record.transferToAccountId
        date = record.date
        accountId = record.accountId
        categoryId = record.categoryId
        subcategoryId = record.subcategoryId
        merchantId = record.merchantId
        originalMerchantName = record.originalMerchantName
        categorizationSourceRaw = record.categorizationSourceRaw
        categorizationConfidenceRaw = record.categorizationConfidenceRaw
        comment = record.comment
        needsReview = record.needsReview
        recurringRuleId = record.recurringRuleId
        importKey = record.importKey
        receivedMinor = record.receivedMinor
        receivedCurrencyCode = record.receivedCurrencyCode
        receivedCurrencyExponent = record.receivedCurrencyExponent
    }
    func insert(into context: ModelContext) {
        let record = TransactionRecord(id: id, amountMinor: amountMinor, currencyCode: currencyCode, currencyExponent: currencyExponent, kindRaw: kindRaw, transferToAccountId: transferToAccountId, date: date, accountId: accountId, categoryId: categoryId, subcategoryId: subcategoryId, merchantId: merchantId, originalMerchantName: originalMerchantName, categorizationSourceRaw: categorizationSourceRaw, categorizationConfidenceRaw: categorizationConfidenceRaw, comment: comment, needsReview: needsReview, recurringRuleId: recurringRuleId, importKey: importKey, receivedMinor: receivedMinor, receivedCurrencyCode: receivedCurrencyCode, receivedCurrencyExponent: receivedCurrencyExponent)
        context.insert(record)
    }
}
struct SharedMerchantValue: Codable, Sendable {
    var id: UUID
    var canonicalName: String
    var aliases: [String]
    init(_ record: MerchantRecord) {
        id = record.id
        canonicalName = record.canonicalName
        aliases = record.aliases
    }
    func insert(into context: ModelContext) {
        let record = MerchantRecord(id: id, canonicalName: canonicalName, aliases: aliases)
        context.insert(record)
    }
}
struct SharedMerchantCategoryRuleValue: Codable, Sendable {
    var id: UUID
    var merchantId: UUID
    var categoryId: UUID
    var subcategoryId: UUID?
    var sourceRaw: String
    var createdAt: Date
    init(_ record: MerchantCategoryRuleRecord) {
        id = record.id
        merchantId = record.merchantId
        categoryId = record.categoryId
        subcategoryId = record.subcategoryId
        sourceRaw = record.sourceRaw
        createdAt = record.createdAt
    }
    func insert(into context: ModelContext) {
        let record = MerchantCategoryRuleRecord(id: id, merchantId: merchantId, categoryId: categoryId, subcategoryId: subcategoryId, sourceRaw: sourceRaw, createdAt: createdAt)
        context.insert(record)
    }
}
struct SharedRecurringRuleValue: Codable, Sendable {
    var id: UUID
    var name: String
    var amountMinor: Int
    var currencyCode: String
    var currencyExponent: Int
    var kindRaw: Int
    var transferToAccountId: UUID?
    var accountId: UUID
    var categoryId: UUID?
    var comment: String
    var monthlyDay: Int
    var nextFireDate: Date
    var scheduleKindRaw: Int
    var scheduleMonth: Int
    init(_ record: RecurringRuleRecord) {
        id = record.id
        name = record.name
        amountMinor = record.amountMinor
        currencyCode = record.currencyCode
        currencyExponent = record.currencyExponent
        kindRaw = record.kindRaw
        transferToAccountId = record.transferToAccountId
        accountId = record.accountId
        categoryId = record.categoryId
        comment = record.comment
        monthlyDay = record.monthlyDay
        nextFireDate = record.nextFireDate
        scheduleKindRaw = record.scheduleKindRaw
        scheduleMonth = record.scheduleMonth
    }
    func insert(into context: ModelContext) {
        let record = RecurringRuleRecord(id: id, name: name, amountMinor: amountMinor, currencyCode: currencyCode, currencyExponent: currencyExponent, kindRaw: kindRaw, transferToAccountId: transferToAccountId, accountId: accountId, categoryId: categoryId, comment: comment, monthlyDay: monthlyDay, nextFireDate: nextFireDate, scheduleKindRaw: scheduleKindRaw, scheduleMonth: scheduleMonth)
        context.insert(record)
    }
}
struct SharedBudgetValue: Codable, Sendable {
    var id: UUID
    var workspaceId: UUID
    var categoryId: UUID
    var limitMinor: Int
    var currencyCode: String
    var currencyExponent: Int
    var rolloverSince: Date?
    var rolloverBaseMinor: Int?
    init(_ record: BudgetRecord) {
        id = record.id
        workspaceId = record.workspaceId
        categoryId = record.categoryId
        limitMinor = record.limitMinor
        currencyCode = record.currencyCode
        currencyExponent = record.currencyExponent
        rolloverSince = record.rolloverSince
        rolloverBaseMinor = record.rolloverBaseMinor
    }
    func insert(into context: ModelContext) {
        let record = BudgetRecord(id: id, workspaceId: workspaceId, categoryId: categoryId, limitMinor: limitMinor, currencyCode: currencyCode, currencyExponent: currencyExponent)
        record.rolloverSince = rolloverSince
        record.rolloverBaseMinor = rolloverBaseMinor
        context.insert(record)
    }
}
enum SharedRecordCodec {
    static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(value)
    }
    static func capture(_ context: ModelContext) throws -> [SharedEntity] {
        var result: [SharedEntity] = []
        for record in try context.fetch(FetchDescriptor<WorkspaceRecord>()) {
            result.append(SharedEntity(kind: "Workspace", id: record.id, payload: try encode(SharedWorkspaceValue(record))))
        }
        for record in try context.fetch(FetchDescriptor<AccountRecord>()) {
            result.append(SharedEntity(kind: "Account", id: record.id, payload: try encode(SharedAccountValue(record))))
        }
        for record in try context.fetch(FetchDescriptor<CategoryRecord>()) {
            result.append(SharedEntity(kind: "Category", id: record.id, payload: try encode(SharedCategoryValue(record))))
        }
        for record in try context.fetch(FetchDescriptor<TransactionRecord>()) {
            result.append(SharedEntity(kind: "Transaction", id: record.id, payload: try encode(SharedTransactionValue(record))))
        }
        for record in try context.fetch(FetchDescriptor<MerchantRecord>()) {
            result.append(SharedEntity(kind: "Merchant", id: record.id, payload: try encode(SharedMerchantValue(record))))
        }
        for record in try context.fetch(FetchDescriptor<MerchantCategoryRuleRecord>()) {
            result.append(SharedEntity(kind: "MerchantCategoryRule", id: record.id, payload: try encode(SharedMerchantCategoryRuleValue(record))))
        }
        for record in try context.fetch(FetchDescriptor<RecurringRuleRecord>()) {
            result.append(SharedEntity(kind: "RecurringRule", id: record.id, payload: try encode(SharedRecurringRuleValue(record))))
        }
        for record in try context.fetch(FetchDescriptor<BudgetRecord>()) {
            result.append(SharedEntity(kind: "Budget", id: record.id, payload: try encode(SharedBudgetValue(record))))
        }
        for record in try context.fetch(FetchDescriptor<SubscriptionRecord>()) {
            result.append(SharedEntity(kind: "Subscription", id: record.id, payload: try encode(SharedSubscriptionValue(record))))
        }
        for record in try context.fetch(FetchDescriptor<GoalRecord>()) {
            result.append(SharedEntity(kind: "Goal", id: record.id, payload: try encode(GoalValue(record))))
        }
        for record in try context.fetch(FetchDescriptor<GoalEntryRecord>()) {
            result.append(SharedEntity(kind: "GoalEntry", id: record.id, payload: try encode(GoalEntryValue(record))))
        }
        for record in try context.fetch(FetchDescriptor<QuickTemplateRecord>()) {
            result.append(SharedEntity(kind: "QuickTemplate", id: record.id, payload: try encode(QuickTemplateValue(record))))
        }
        return result
    }
    static func clear(_ context: ModelContext) throws {
        for record in try context.fetch(FetchDescriptor<SubscriptionRecord>()) { context.delete(record) }
        for record in try context.fetch(FetchDescriptor<GoalRecord>()) { context.delete(record) }
        for record in try context.fetch(FetchDescriptor<GoalEntryRecord>()) { context.delete(record) }
        for record in try context.fetch(FetchDescriptor<QuickTemplateRecord>()) { context.delete(record) }
        for record in try context.fetch(FetchDescriptor<WorkspaceRecord>()) { context.delete(record) }
        for record in try context.fetch(FetchDescriptor<AccountRecord>()) { context.delete(record) }
        for record in try context.fetch(FetchDescriptor<CategoryRecord>()) { context.delete(record) }
        for record in try context.fetch(FetchDescriptor<TransactionRecord>()) { context.delete(record) }
        for record in try context.fetch(FetchDescriptor<MerchantRecord>()) { context.delete(record) }
        for record in try context.fetch(FetchDescriptor<MerchantCategoryRuleRecord>()) { context.delete(record) }
        for record in try context.fetch(FetchDescriptor<RecurringRuleRecord>()) { context.delete(record) }
        for record in try context.fetch(FetchDescriptor<BudgetRecord>()) { context.delete(record) }
        for record in try context.fetch(FetchDescriptor<DailySummaryRecord>()) { context.delete(record) }
    }
    static func canonical(_ entity: SharedEntity) throws -> SharedEntity {
        let decoder = JSONDecoder()
        let payload: Data
        switch entity.kind {
        case "Workspace": payload = try encode(decoder.decode(SharedWorkspaceValue.self, from: entity.payload))
        case "Account": payload = try encode(decoder.decode(SharedAccountValue.self, from: entity.payload))
        case "Category": payload = try encode(decoder.decode(SharedCategoryValue.self, from: entity.payload))
        case "Transaction": payload = try encode(decoder.decode(SharedTransactionValue.self, from: entity.payload))
        case "Merchant": payload = try encode(decoder.decode(SharedMerchantValue.self, from: entity.payload))
        case "MerchantCategoryRule": payload = try encode(decoder.decode(SharedMerchantCategoryRuleValue.self, from: entity.payload))
        case "RecurringRule": payload = try encode(decoder.decode(SharedRecurringRuleValue.self, from: entity.payload))
        case "Budget": payload = try encode(decoder.decode(SharedBudgetValue.self, from: entity.payload))
        case "Subscription": payload = try encode(decoder.decode(SharedSubscriptionValue.self, from: entity.payload))
        case "Goal": payload = try encode(decoder.decode(GoalValue.self, from: entity.payload))
        case "GoalEntry": payload = try encode(decoder.decode(GoalEntryValue.self, from: entity.payload))
        case "QuickTemplate": payload = try encode(decoder.decode(QuickTemplateValue.self, from: entity.payload))
        default: throw WorkspaceSharingError.unsupportedVersion
        }
        return SharedEntity(kind: entity.kind, id: entity.id, payload: payload)
    }

    static func insert(_ entity: SharedEntity, into context: ModelContext) throws {
        let decoder = JSONDecoder()
        switch entity.kind {
        case "Workspace":
            let value = try decoder.decode(SharedWorkspaceValue.self, from: entity.payload)
            guard value.id == entity.id else { throw WorkspaceSharingError.invalidData }
            value.insert(into: context)
        case "Account":
            let value = try decoder.decode(SharedAccountValue.self, from: entity.payload)
            guard value.id == entity.id else { throw WorkspaceSharingError.invalidData }
            value.insert(into: context)
        case "Category":
            let value = try decoder.decode(SharedCategoryValue.self, from: entity.payload)
            guard value.id == entity.id else { throw WorkspaceSharingError.invalidData }
            value.insert(into: context)
        case "Transaction":
            let value = try decoder.decode(SharedTransactionValue.self, from: entity.payload)
            guard value.id == entity.id else { throw WorkspaceSharingError.invalidData }
            value.insert(into: context)
        case "Merchant":
            let value = try decoder.decode(SharedMerchantValue.self, from: entity.payload)
            guard value.id == entity.id else { throw WorkspaceSharingError.invalidData }
            value.insert(into: context)
        case "MerchantCategoryRule":
            let value = try decoder.decode(SharedMerchantCategoryRuleValue.self, from: entity.payload)
            guard value.id == entity.id else { throw WorkspaceSharingError.invalidData }
            value.insert(into: context)
        case "RecurringRule":
            let value = try decoder.decode(SharedRecurringRuleValue.self, from: entity.payload)
            guard value.id == entity.id else { throw WorkspaceSharingError.invalidData }
            value.insert(into: context)
        case "Budget":
            let value = try decoder.decode(SharedBudgetValue.self, from: entity.payload)
            guard value.id == entity.id else { throw WorkspaceSharingError.invalidData }
            value.insert(into: context)
        case "Goal":
            let value = try decoder.decode(GoalValue.self, from: entity.payload)
            guard value.id == entity.id else { throw WorkspaceSharingError.invalidData }
            value.insert(into: context)
        case "GoalEntry":
            let value = try decoder.decode(GoalEntryValue.self, from: entity.payload)
            guard value.id == entity.id else { throw WorkspaceSharingError.invalidData }
            value.insert(into: context)
        case "QuickTemplate":
            let value = try decoder.decode(QuickTemplateValue.self, from: entity.payload)
            guard value.id == entity.id else { throw WorkspaceSharingError.invalidData }
            value.insert(into: context)
        case "Subscription":
            let value = try decoder.decode(SharedSubscriptionValue.self, from: entity.payload)
            guard value.id == entity.id else { throw WorkspaceSharingError.invalidData }
            value.insert(into: context)
        default: throw WorkspaceSharingError.unsupportedVersion
        }
    }
}

extension SharedRecordCodec {
    static func entity(_ model: any PersistentModel) throws -> SharedEntity? {
        switch model {
        case let row as WorkspaceRecord: return SharedEntity(kind: "Workspace", id: row.id, payload: try encode(SharedWorkspaceValue(row)))
        case let row as AccountRecord: return SharedEntity(kind: "Account", id: row.id, payload: try encode(SharedAccountValue(row)))
        case let row as CategoryRecord: return SharedEntity(kind: "Category", id: row.id, payload: try encode(SharedCategoryValue(row)))
        case let row as TransactionRecord: return SharedEntity(kind: "Transaction", id: row.id, payload: try encode(SharedTransactionValue(row)))
        case let row as MerchantRecord: return SharedEntity(kind: "Merchant", id: row.id, payload: try encode(SharedMerchantValue(row)))
        case let row as MerchantCategoryRuleRecord: return SharedEntity(kind: "MerchantCategoryRule", id: row.id, payload: try encode(SharedMerchantCategoryRuleValue(row)))
        case let row as RecurringRuleRecord: return SharedEntity(kind: "RecurringRule", id: row.id, payload: try encode(SharedRecurringRuleValue(row)))
        case let row as BudgetRecord: return SharedEntity(kind: "Budget", id: row.id, payload: try encode(SharedBudgetValue(row)))
        case let row as SubscriptionRecord: return SharedEntity(kind: "Subscription", id: row.id, payload: try encode(SharedSubscriptionValue(row)))
        case let row as GoalRecord: return SharedEntity(kind: "Goal", id: row.id, payload: try encode(GoalValue(row)))
        case let row as GoalEntryRecord: return SharedEntity(kind: "GoalEntry", id: row.id, payload: try encode(GoalEntryValue(row)))
        case let row as QuickTemplateRecord: return SharedEntity(kind: "QuickTemplate", id: row.id, payload: try encode(QuickTemplateValue(row)))
        default: return nil
        }
    }

    static func key(_ model: any PersistentModel) -> String? {
        switch model {
        case let row as SubscriptionRecord: "Subscription:\(row.id.uuidString.lowercased())"
        case let row as GoalRecord: "Goal:\(row.id.uuidString.lowercased())"
        case let row as GoalEntryRecord: "GoalEntry:\(row.id.uuidString.lowercased())"
        case let row as QuickTemplateRecord: "QuickTemplate:\(row.id.uuidString.lowercased())"
        case let row as WorkspaceRecord: "Workspace:\(row.id.uuidString.lowercased())"
        case let row as AccountRecord: "Account:\(row.id.uuidString.lowercased())"
        case let row as CategoryRecord: "Category:\(row.id.uuidString.lowercased())"
        case let row as TransactionRecord: "Transaction:\(row.id.uuidString.lowercased())"
        case let row as MerchantRecord: "Merchant:\(row.id.uuidString.lowercased())"
        case let row as MerchantCategoryRuleRecord: "MerchantCategoryRule:\(row.id.uuidString.lowercased())"
        case let row as RecurringRuleRecord: "RecurringRule:\(row.id.uuidString.lowercased())"
        case let row as BudgetRecord: "Budget:\(row.id.uuidString.lowercased())"
        default: nil
        }
    }

    static func validateShape(_ entity: SharedEntity, workspaceID: UUID) throws {
        guard let object = try JSONSerialization.jsonObject(with: entity.payload) as? [String: Any],
              (object["id"] as? String).flatMap(UUID.init(uuidString:)) == entity.id else { throw WorkspaceSharingError.invalidData }
        if entity.kind == "Workspace", entity.id != workspaceID { throw WorkspaceSharingError.invalidData }
        if ["Account", "Category", "Budget", "Subscription", "Goal", "GoalEntry", "QuickTemplate"].contains(entity.kind) {
            guard (object["workspaceId"] as? String).flatMap(UUID.init(uuidString:)) == workspaceID else { throw WorkspaceSharingError.invalidData }
        }
        for key in ["colorHex", "iconColorHex", "groupColorHex"] {
            if let value = object[key] as? NSNumber, value.int64Value < 0 || value.int64Value > Int64(UInt32.max) { throw WorkspaceSharingError.invalidData }
        }
        for key in ["currencyExponent", "receivedCurrencyExponent"] {
            if let exponent = object[key] as? Int, !(0...6).contains(exponent) { throw WorkspaceSharingError.invalidData }
        }
        if let kind = object["kindRaw"] as? Int, !(0...2).contains(kind) { throw WorkspaceSharingError.invalidData }
        for key in ["date", "nextFireDate", "createdAt", "nextChargeDate", "rolloverSince", "deadline"] {
            if let value = object[key] as? Double, !value.isFinite || abs(value) > 3.2e10 { throw WorkspaceSharingError.invalidData }
        }
    }

    /// CloudKit may split related rows across pages. Keep every row in the journal,
    /// but only expose transactions once their accounts have arrived. Deleting an
    /// account also suppresses a concurrent offline transaction that refers to it.
    static func projection(_ entities: [SharedEntity], workspaceID: UUID) throws -> [SharedEntity] {
        for entity in entities { try validateShape(entity, workspaceID: workspaceID) }
        let accounts = Set(entities.filter { $0.kind == "Account" }.map(\.id))
        let categories = Set(entities.filter { $0.kind == "Category" }.map(\.id))
        let groups = try groupIDs(in: entities)
        let goals = Set(entities.filter { $0.kind == "Goal" }.map(\.id))
        return try entities.filter { entity in
            let object = try JSONSerialization.jsonObject(with: entity.payload) as? [String: Any] ?? [:]
            func id(_ key: String) -> UUID? { (object[key] as? String).flatMap(UUID.init(uuidString:)) }
            if ["Transaction", "RecurringRule"].contains(entity.kind) {
                guard let source = id("accountId"), accounts.contains(source) else { return false }
                if let target = id("transferToAccountId"), !accounts.contains(target) { return false }
            }
            if ["Budget", "MerchantCategoryRule"].contains(entity.kind) {
                guard let category = id("categoryId"),
                      categories.contains(category) || (entity.kind == "Budget" && groups.contains(category)) else { return false }
            }
            if entity.kind == "QuickTemplate" {
                guard let account = id("accountId"), accounts.contains(account),
                      let category = id("categoryId"), categories.contains(category) else { return false }
            }
            if entity.kind == "GoalEntry" {
                guard let goal = id("goalId"), goals.contains(goal) else { return false }
            }
            return true
        }
    }

    static func groupIDs(in entities: [SharedEntity]) throws -> Set<UUID> {
        Set(try entities.filter { $0.kind == "Category" }.compactMap {
            let object = try JSONSerialization.jsonObject(with: $0.payload) as? [String: Any]
            return (object?["groupId"] as? String).flatMap(UUID.init(uuidString:))
        })
    }
}

struct SharedSubscriptionValue: Codable, Sendable {
    var id: UUID
    var workspaceId: UUID
    var name: String
    var amountMinor: Int
    var currencyCode: String
    var currencyExponent: Int
    var cadence: String
    var nextChargeDate: Date
    var colorHex: Int
    var imageData: Data?
    init(_ record: SubscriptionRecord) {
        id = record.id
        workspaceId = record.workspaceId
        name = record.name
        amountMinor = record.amountMinor
        currencyCode = record.currencyCode
        currencyExponent = record.currencyExponent
        cadence = record.cadence
        nextChargeDate = record.nextChargeDate
        colorHex = record.colorHex
        imageData = record.imageData
    }
    func insert(into context: ModelContext) {
        context.insert(SubscriptionRecord(id: id, workspaceId: workspaceId, name: name, amountMinor: amountMinor, currencyCode: currencyCode, currencyExponent: currencyExponent, cadence: cadence, nextChargeDate: nextChargeDate, colorHex: colorHex, imageData: imageData))
    }
}

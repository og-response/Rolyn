import Foundation
import SwiftData

@Model
final class WorkspaceRecord {
    var id: UUID = UUID()
    var name: String = ""
    var icon: String = "person.fill"
    var colorHex: Int = 0x2FA84C
    var sortOrder: Int = 0

    init(id: UUID, name: String, icon: String, colorHex: Int, sortOrder: Int) {
        self.id = id
        self.name = name
        self.icon = icon
        self.colorHex = colorHex
        self.sortOrder = sortOrder
    }
}

@Model
final class AccountRecord {
    var id: UUID = UUID()
    var workspaceId: UUID = Workspace.defaultId
    var name: String = ""
    var iconAsset: String = "banknote.fill"
    var iconColorHex: Int = 0x2FA84C
    @Attribute(.externalStorage) var imageData: Data?
    var currencyCode: String = "PLN"
    var currencyExponent: Int = 2
    var initialBalanceMinor: Int = 0
    var sortOrder: Int = 0
    var includeInBalance: Bool = true
    var isMain: Bool = false

    init(id: UUID, workspaceId: UUID = Workspace.defaultId,
         name: String, iconAsset: String, iconColorHex: Int = 0x2FA84C,
         imageData: Data? = nil,
         currencyCode: String, currencyExponent: Int, initialBalanceMinor: Int,
         sortOrder: Int, includeInBalance: Bool = true, isMain: Bool = false) {
        self.id = id
        self.workspaceId = workspaceId
        self.name = name
        self.iconAsset = iconAsset
        self.iconColorHex = iconColorHex
        self.imageData = imageData
        self.currencyCode = currencyCode
        self.currencyExponent = currencyExponent
        self.initialBalanceMinor = initialBalanceMinor
        self.sortOrder = sortOrder
        self.includeInBalance = includeInBalance
        self.isMain = isMain
    }
}

@Model
final class CategoryRecord {
    var id: UUID = UUID()
    var workspaceId: UUID?
    var key: String = ""
    var name: String = ""
    var icon: String = "tag.fill"
    var colorHex: Int = 0x8E8E93
    var parentId: UUID?
    var sortOrder: Int = 0
    var isSystem: Bool = false
    var kindRaw: Int = 0
    @Attribute(.externalStorage) var imageData: Data?
    var groupId: UUID?
    var groupName: String?
    var groupIcon: String?
    var groupColorHex: Int?

    var group: CategoryGroup? {
        get {
            guard parentId == nil, let groupId, let groupName else { return nil }
            return CategoryGroup(id: groupId, name: groupName, icon: groupIcon ?? "folder.fill",
                                 colorHex: UInt32(exactly: groupColorHex ?? 0x8E8E93) ?? 0x8E8E93)
        }
        set {
            groupId = newValue?.id
            groupName = newValue?.name
            groupIcon = newValue?.icon
            groupColorHex = newValue.map { Int($0.colorHex) }
        }
    }

    init(id: UUID, workspaceId: UUID? = nil,
         name: String, icon: String, colorHex: Int, parentId: UUID?,
         key: String = "", sortOrder: Int = 0,
         isSystem: Bool, kindRaw: Int = 0, imageData: Data? = nil, group: CategoryGroup? = nil) {
        self.id = id
        self.workspaceId = workspaceId
        self.key = key
        self.name = name
        self.icon = icon
        self.colorHex = colorHex
        self.parentId = parentId
        self.sortOrder = sortOrder
        self.isSystem = isSystem
        self.kindRaw = kindRaw
        self.imageData = imageData
        self.group = parentId == nil ? group : nil
    }
}

@Model
final class TransactionRecord {
    var id: UUID = UUID()
    var amountMinor: Int = 0
    var currencyCode: String = "PLN"
    var currencyExponent: Int = 2
    /// 0 expense, 1 income, 2 transfer
    var kindRaw: Int = 0
    var transferToAccountId: UUID?
    var date: Date = Date(timeIntervalSince1970: 0)
    var accountId: UUID = UUID()
    var categoryId: UUID?
    var subcategoryId: UUID?
    var merchantId: UUID?
    var originalMerchantName: String?
    var categorizationSourceRaw: String = CategorizationSource.fallback.rawValue
    var categorizationConfidenceRaw: Int = CategorizationConfidence.low.rawValue
    var comment: String = ""
    var needsReview: Bool = false
    var recurringRuleId: UUID?
    var importKey: String?
    var receivedMinor: Int?
    var receivedCurrencyCode: String?
    var receivedCurrencyExponent: Int?

    init(id: UUID, amountMinor: Int, currencyCode: String, currencyExponent: Int,
         kindRaw: Int, transferToAccountId: UUID?, date: Date, accountId: UUID,
         categoryId: UUID?, subcategoryId: UUID? = nil, merchantId: UUID? = nil,
         originalMerchantName: String? = nil,
         categorizationSourceRaw: String = CategorizationSource.fallback.rawValue,
         categorizationConfidenceRaw: Int = CategorizationConfidence.low.rawValue,
         comment: String, needsReview: Bool, recurringRuleId: UUID?,
         importKey: String? = nil, receivedMinor: Int? = nil,
         receivedCurrencyCode: String? = nil, receivedCurrencyExponent: Int? = nil) {
        self.id = id
        self.amountMinor = amountMinor
        self.currencyCode = currencyCode
        self.currencyExponent = currencyExponent
        self.kindRaw = kindRaw
        self.transferToAccountId = transferToAccountId
        self.date = date
        self.accountId = accountId
        self.categoryId = categoryId
        self.subcategoryId = subcategoryId
        self.merchantId = merchantId
        self.originalMerchantName = originalMerchantName
        self.categorizationSourceRaw = categorizationSourceRaw
        self.categorizationConfidenceRaw = categorizationConfidenceRaw
        self.comment = comment
        self.needsReview = needsReview
        self.recurringRuleId = recurringRuleId
        self.importKey = importKey
        self.receivedMinor = receivedMinor
        self.receivedCurrencyCode = receivedCurrencyCode
        self.receivedCurrencyExponent = receivedCurrencyExponent
    }
}

@Model
final class MerchantRecord {
    var id: UUID = UUID()
    var canonicalName: String = ""
    var aliases: [String] = []

    init(id: UUID, canonicalName: String, aliases: [String]) {
        self.id = id
        self.canonicalName = canonicalName
        self.aliases = aliases
    }
}

@Model
final class MerchantCategoryRuleRecord {
    var id: UUID = UUID()
    var merchantId: UUID = UUID()
    var categoryId: UUID = UUID()
    var subcategoryId: UUID?
    var sourceRaw: String = ""
    var createdAt: Date = Date(timeIntervalSince1970: 0)

    init(id: UUID, merchantId: UUID, categoryId: UUID, subcategoryId: UUID?,
         sourceRaw: String, createdAt: Date) {
        self.id = id
        self.merchantId = merchantId
        self.categoryId = categoryId
        self.subcategoryId = subcategoryId
        self.sourceRaw = sourceRaw
        self.createdAt = createdAt
    }
}

@Model
final class RecurringRuleRecord {
    var id: UUID = UUID()
    var name: String = ""
    var amountMinor: Int = 0
    var currencyCode: String = "PLN"
    var currencyExponent: Int = 2
    var kindRaw: Int = 0
    var transferToAccountId: UUID?
    var accountId: UUID = UUID()
    var categoryId: UUID?
    var comment: String = ""
    var monthlyDay: Int = 1
    var nextFireDate: Date = Date(timeIntervalSince1970: 0)
    /// 0 = monthly, 1 = yearly. Defaulted so existing stores migrate to monthly.
    var scheduleKindRaw: Int = 0
    /// Month-of-year for a yearly schedule; ignored when monthly.
    var scheduleMonth: Int = 1

    init(id: UUID, name: String, amountMinor: Int, currencyCode: String, currencyExponent: Int,
         kindRaw: Int, transferToAccountId: UUID?, accountId: UUID, categoryId: UUID?,
         comment: String, monthlyDay: Int, nextFireDate: Date,
         scheduleKindRaw: Int = 0, scheduleMonth: Int = 1) {
        self.id = id
        self.name = name
        self.amountMinor = amountMinor
        self.currencyCode = currencyCode
        self.currencyExponent = currencyExponent
        self.kindRaw = kindRaw
        self.transferToAccountId = transferToAccountId
        self.accountId = accountId
        self.categoryId = categoryId
        self.comment = comment
        self.monthlyDay = monthlyDay
        self.nextFireDate = nextFireDate
        self.scheduleKindRaw = scheduleKindRaw
        self.scheduleMonth = scheduleMonth
    }
}

@Model
final class DailySummaryRecord {
    var day: Date = Date(timeIntervalSince1970: 0)
    var accountId: UUID = UUID()
    var currencyCode: String = "PLN"
    var currencyExponent: Int = 2
    var incomeMinor: Int = 0
    var expenseMinor: Int = 0
    var transferMinor: Int = 0

    init(day: Date, accountId: UUID, currencyCode: String, currencyExponent: Int,
         incomeMinor: Int, expenseMinor: Int, transferMinor: Int = 0) {
        self.day = day
        self.accountId = accountId
        self.currencyCode = currencyCode
        self.currencyExponent = currencyExponent
        self.incomeMinor = incomeMinor
        self.expenseMinor = expenseMinor
        self.transferMinor = transferMinor
    }
}

@Model
final class BudgetRecord {
    var id: UUID = UUID()
    var workspaceId: UUID = Workspace.defaultId
    var categoryId: UUID = UUID()
    var limitMinor: Int = 0
    var currencyCode: String = "PLN"
    var currencyExponent: Int = 2
    var rolloverSince: Date?
    var rolloverBaseMinor: Int?

    var rollover: Budget.Rollover? {
        get { rolloverSince.map { Budget.Rollover(since: $0, baseMinor: rolloverBaseMinor ?? 0) } }
        set {
            rolloverSince = newValue?.since
            rolloverBaseMinor = newValue?.baseMinor
        }
    }

    init(id: UUID, workspaceId: UUID = Workspace.defaultId,
         categoryId: UUID, limitMinor: Int, currencyCode: String, currencyExponent: Int,
         rollover: Budget.Rollover? = nil) {
        self.id = id
        self.workspaceId = workspaceId
        self.categoryId = categoryId
        self.limitMinor = limitMinor
        self.currencyCode = currencyCode
        self.currencyExponent = currencyExponent
        self.rollover = rollover
    }
}

@Model
final class ExchangeRateRecord {
    var fromCode: String = ""
    var toCode: String = ""
    var rateString: String = "1"

    init(fromCode: String, toCode: String, rateString: String) {
        self.fromCode = fromCode
        self.toCode = toCode
        self.rateString = rateString
    }
}

/// Synced tombstone so a seed category deleted on one device stays deleted on the others.
@Model
final class DeletedSeedCategoryRecord {
    var id: UUID = UUID()

    init(id: UUID) {
        self.id = id
    }
}

@Model final class SubscriptionRecord {
    var id: UUID = UUID()
    var workspaceId: UUID = Workspace.defaultId
    var name: String = ""
    var amountMinor: Int = 0
    var currencyCode: String = "PLN"
    var currencyExponent: Int = 2
    var cadence: String = "monthly"
    var nextChargeDate: Date = Date(timeIntervalSince1970: 0)
    var colorHex: Int = 0
    @Attribute(.externalStorage) var imageData: Data?
    init(id: UUID, workspaceId: UUID, name: String, amountMinor: Int, currencyCode: String,
         currencyExponent: Int, cadence: String, nextChargeDate: Date, colorHex: Int, imageData: Data?) {
        self.id = id; self.workspaceId = workspaceId; self.name = name; self.amountMinor = amountMinor
        self.currencyCode = currencyCode; self.currencyExponent = currencyExponent
        self.cadence = cadence; self.nextChargeDate = nextChargeDate; self.colorHex = colorHex; self.imageData = imageData
    }
}

@Model final class GoalRecord {
    var id: UUID = UUID()
    var workspaceId: UUID = Workspace.defaultId
    var name: String = ""
    var icon: String = "star.fill"
    var colorHex: Int = 0x8E8E93
    var targetMinor: Int = 0
    var currencyCode: String = "PLN"
    var currencyExponent: Int = 2
    var deadline: Date?
    var monthlyMinor: Int?
    var reminderDay: Int?
    var createdAt: Date = Date(timeIntervalSince1970: 0)

    init(id: UUID, workspaceId: UUID, createdAt: Date) {
        self.id = id
        self.workspaceId = workspaceId
        self.createdAt = createdAt
    }
}

@Model final class GoalEntryRecord {
    var id: UUID = UUID()
    var goalId: UUID = UUID()
    var workspaceId: UUID = Workspace.defaultId
    var amountMinor: Int = 0
    var date: Date = Date(timeIntervalSince1970: 0)

    init(id: UUID, goalId: UUID, workspaceId: UUID, amountMinor: Int, date: Date) {
        self.id = id
        self.goalId = goalId
        self.workspaceId = workspaceId
        self.amountMinor = amountMinor
        self.date = date
    }
}

@Model final class QuickTemplateRecord {
    var id: UUID = UUID()
    var workspaceId: UUID = Workspace.defaultId
    var name: String = ""
    var amountMinor: Int = 0
    var currencyCode: String = "PLN"
    var currencyExponent: Int = 2
    var accountId: UUID = UUID()
    var categoryId: UUID = Category.uncategorizedId
    var subcategoryId: UUID?
    var createdAt: Date = Date(timeIntervalSince1970: 0)

    init(id: UUID, workspaceId: UUID, createdAt: Date) {
        self.id = id
        self.workspaceId = workspaceId
        self.createdAt = createdAt
    }
}

enum RolynSchema {
    static let models: [any PersistentModel.Type] = [
        WorkspaceRecord.self, SharedMigrationRecord.self, SubscriptionRecord.self,
        AccountRecord.self, CategoryRecord.self, TransactionRecord.self,
        RecurringRuleRecord.self, DailySummaryRecord.self, ExchangeRateRecord.self,
        BudgetRecord.self, GoalRecord.self, GoalEntryRecord.self, QuickTemplateRecord.self,
        MerchantRecord.self, MerchantCategoryRuleRecord.self,
        DeletedSeedCategoryRecord.self,
    ]
}

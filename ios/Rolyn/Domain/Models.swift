import Foundation

struct Account: Identifiable, Hashable, Sendable {
    let id: UUID
    var workspaceId: UUID
    var name: String
    var iconAsset: String
    var iconColorHex: UInt32
    var imageData: Data?
    var currency: Currency
    var initialBalance: Money
    var sortOrder: Int
    var includeInBalance: Bool
    var isMain: Bool

    init(
        id: UUID,
        workspaceId: UUID = Workspace.defaultId,
        name: String,
        iconAsset: String,
        iconColorHex: UInt32 = 0x2FA84C,
        imageData: Data? = nil,
        currency: Currency,
        initialBalance: Money,
        sortOrder: Int,
        includeInBalance: Bool = true,
        isMain: Bool = false
    ) {
        self.id = id
        self.workspaceId = workspaceId
        self.name = name
        self.iconAsset = iconAsset
        self.iconColorHex = iconColorHex
        self.imageData = imageData
        self.currency = currency
        self.initialBalance = initialBalance
        self.sortOrder = sortOrder
        self.includeInBalance = includeInBalance
        self.isMain = isMain
    }

    /// Stable Cash account for the default workspace so two fresh devices seed the same row.
    static let defaultCashId = UUID(uuidString: "00000000-0000-0000-0000-0000000000C1")!

    static func draft(after existing: [Account], workspaceId: UUID) -> Account {
        let currency = existing.first?.currency ?? .pln
        return Account(
            id: UUID(),
            workspaceId: workspaceId,
            name: "",
            iconAsset: CatalogPresets.accountIcons.first ?? "creditcard.fill",
            iconColorHex: CatalogPresets.colors.first ?? 0x2FA84C,
            currency: currency,
            initialBalance: Money(amountMinor: 0, currency: currency),
            sortOrder: (existing.map(\.sortOrder).max() ?? -1) + 1,
            includeInBalance: true
        )
    }
}

enum CategoryKind: Int, Hashable, Sendable, CaseIterable, Identifiable {
    case expense = 0
    case income = 1
    case both = 2

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .expense: "Expense"
        case .income: "Income"
        case .both: "Both"
        }
    }

    func matches(_ breakdown: StatsAggregator.BreakdownKind) -> Bool {
        switch self {
        case .both: true
        case .expense: breakdown == .expense
        case .income: breakdown == .income
        }
    }
}

struct Category: Identifiable, Hashable, Sendable {
    let id: UUID
    var workspaceId: UUID?
    /// Stable localization/configuration key. The display name can change independently.
    var key: String
    var name: String
    var icon: String
    var colorHex: UInt32
    var parentId: UUID?
    var sortOrder: Int
    var isSystem: Bool          // Uncategorized
    var kind: CategoryKind
    var imageData: Data?
    var group: CategoryGroup?

    static let uncategorizedId = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!

    init(
        id: UUID,
        workspaceId: UUID? = nil,
        name: String,
        icon: String,
        colorHex: UInt32,
        parentId: UUID? = nil,
        key: String? = nil,
        sortOrder: Int = 0,
        isSystem: Bool = false,
        kind: CategoryKind = .expense,
        imageData: Data? = nil,
        group: CategoryGroup? = nil
    ) {
        self.id = id
        self.workspaceId = workspaceId
        self.key = key ?? "custom.\(id.uuidString.lowercased())"
        self.name = name
        self.icon = icon
        self.colorHex = colorHex
        self.parentId = parentId
        self.sortOrder = sortOrder
        self.isSystem = isSystem
        self.kind = kind
        self.imageData = imageData
        self.group = group
    }
}

enum TransactionKind: Hashable, Sendable {
    case expense
    case income
    case transfer(toAccountId: UUID)
    case adjustment
}

enum CategorizationSource: String, Hashable, Sendable, Codable {
    case userTransactionOverride
    case userMerchantRule
    case merchantDatabase
    case mcc
    case keyword
    case automatic
    case fallback
}

enum CategorizationConfidence: Int, Hashable, Sendable, Codable, Comparable {
    case low = 0
    case medium = 1
    case high = 2

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

struct Transaction: Identifiable, Hashable, Sendable {
    var id: UUID
    var money: Money
    var kind: TransactionKind
    var date: Date
    var accountId: UUID
    /// Top-level category. `subcategoryId` is either nil or a direct child of it.
    var categoryId: UUID?
    var subcategoryId: UUID?
    var merchantId: UUID?
    /// Bank-provided text retained for audit/debugging and future re-categorization.
    var originalMerchantName: String?
    var categorizationSource: CategorizationSource
    var categorizationConfidence: CategorizationConfidence
    var comment: String
    var needsReview: Bool
    var recurringRuleId: UUID?
    var importKey: String?
    var received: Money?

    init(
        id: UUID,
        money: Money,
        kind: TransactionKind,
        date: Date,
        accountId: UUID,
        categoryId: UUID?,
        subcategoryId: UUID? = nil,
        merchantId: UUID? = nil,
        originalMerchantName: String? = nil,
        categorizationSource: CategorizationSource = .fallback,
        categorizationConfidence: CategorizationConfidence = .low,
        comment: String,
        needsReview: Bool,
        recurringRuleId: UUID?,
        importKey: String? = nil,
        received: Money? = nil
    ) {
        self.id = id
        self.money = money
        self.kind = kind
        self.date = date
        self.accountId = accountId
        self.categoryId = categoryId
        self.subcategoryId = subcategoryId
        self.merchantId = merchantId
        self.originalMerchantName = originalMerchantName
        self.categorizationSource = categorizationSource
        self.categorizationConfidence = categorizationConfidence
        self.comment = comment
        self.needsReview = needsReview
        self.recurringRuleId = recurringRuleId
        self.importKey = importKey
        self.received = received
    }

    var arrivingMoney: Money { received ?? money }

    var effectiveCategoryId: UUID? { subcategoryId ?? categoryId }
}

struct Merchant: Identifiable, Hashable, Sendable {
    let id: UUID
    var canonicalName: String
    var aliases: [String]
}

struct MerchantCategoryRule: Identifiable, Hashable, Sendable {
    let id: UUID
    var merchantId: UUID
    var categoryId: UUID
    var subcategoryId: UUID?
    var source: CategorizationSource
    var createdAt: Date
}

struct TransactionCategorizationInput: Hashable, Sendable {
    var rawMerchantDescription: String?
    var kind: TransactionKind
    var mcc: Int? = nil
    var transactionOverrideCategoryId: UUID? = nil
    var transactionOverrideSubcategoryId: UUID? = nil
}

struct CategorizationResult: Hashable, Sendable {
    var merchant: Merchant?
    var categoryId: UUID
    var subcategoryId: UUID?
    var source: CategorizationSource
    var confidence: CategorizationConfidence
}

struct RecurringRule: Identifiable, Hashable, Sendable {
    enum Schedule: Hashable, Sendable {
        case monthly(day: Int)
        case yearly(month: Int, day: Int)
    }

    let id: UUID
    var name: String
    var money: Money
    var kind: TransactionKind
    var accountId: UUID
    var categoryId: UUID?
    var comment: String
    var schedule: Schedule
    var nextFireDate: Date
}

struct DailySummary: Hashable, Sendable {
    var day: Date               // startOfDay
    var accountId: UUID
    var currency: Currency
    var incomeMinor: Int
    var expenseMinor: Int
    var transferMinor: Int = 0
}

struct ReviewSummary: Hashable, Sendable {
    var count: Int
    var totalsByCurrency: [String: Int]
}

protocol Clock: Sendable {
    var now: Date { get }
}

struct SystemClock: Clock {
    var now: Date { Date() }
}


extension Transaction {
    func withIdentity(_ id: UUID) -> Transaction {
        Transaction(id: id, money: money, kind: kind, date: date, accountId: accountId,
                    categoryId: categoryId, subcategoryId: subcategoryId, merchantId: merchantId,
                    originalMerchantName: originalMerchantName, categorizationSource: categorizationSource,
                    categorizationConfidence: categorizationConfidence, comment: comment,
                    needsReview: needsReview, recurringRuleId: recurringRuleId, importKey: importKey,
                    received: received)
    }
}

extension Account {
    // Matches what DataStore seeds as a fresh install's "Cash".
    var isUntouchedPlaceholder: Bool {
        id == Account.defaultCashId && workspaceId == Workspace.defaultId && sortOrder == 0 && name == "Cash" && currency.code == "PLN"
            && initialBalance.amountMinor == 0 && iconAsset == "banknote.fill" && iconColorHex == 0x2FA84C
            && imageData == nil && includeInBalance && isMain
    }
}

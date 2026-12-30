import Foundation

struct BackupArchive: Codable, Equatable, Sendable {
    static let formatIdentifier = "com.ostinos.rolyn.backup"
    static let currentVersion = 2
    static let maximumEncodedBytes = 256 * 1_048_576

    var format = BackupArchive.formatIdentifier
    var version = BackupArchive.currentVersion
    var createdAt: Date
    var workspaces: [WorkspaceEntry] = []
    var accounts: [AccountEntry] = []
    var categories: [CategoryEntry] = []
    var transactions: [TransactionEntry] = []
    var recurringRules: [RecurringRuleEntry] = []
    var budgets: [BudgetEntry] = []
    var subscriptions: [SubscriptionEntry] = []
    var merchants: [MerchantEntry] = []
    var merchantRules: [MerchantRuleEntry] = []
    var deletedSeedCategoryIds: [UUID] = []
    var goals: [GoalValue]?
    var goalEntries: [GoalEntryValue]?
    var quickTemplates: [QuickTemplateValue]?

    struct WorkspaceEntry: Codable, Equatable, Identifiable, Sendable {
        var id: UUID
        var name: String
        var icon: String
        var colorHex: Int
        var sortOrder: Int
    }

    struct AccountEntry: Codable, Equatable, Identifiable, Sendable {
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
    }

    struct CategoryEntry: Codable, Equatable, Identifiable, Sendable {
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

        var group: CategoryGroup? {
            guard let groupId, let groupName else { return nil }
            return CategoryGroup(id: groupId, name: groupName, icon: groupIcon ?? "folder.fill",
                                 colorHex: UInt32(exactly: groupColorHex ?? 0x8E8E93) ?? 0x8E8E93)
        }
    }

    struct TransactionEntry: Codable, Equatable, Identifiable, Sendable {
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
    }

    struct RecurringRuleEntry: Codable, Equatable, Identifiable, Sendable {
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
    }

    struct BudgetEntry: Codable, Equatable, Identifiable, Sendable {
        var id: UUID
        var workspaceId: UUID
        var categoryId: UUID
        var limitMinor: Int
        var currencyCode: String
        var currencyExponent: Int
        var rolloverSince: Date?
        var rolloverBaseMinor: Int?
    }

    struct SubscriptionEntry: Codable, Equatable, Identifiable, Sendable {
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
    }

    struct MerchantEntry: Codable, Equatable, Identifiable, Sendable {
        var id: UUID
        var canonicalName: String
        var aliases: [String]
    }

    struct MerchantRuleEntry: Codable, Equatable, Identifiable, Sendable {
        var id: UUID
        var merchantId: UUID
        var categoryId: UUID
        var subcategoryId: UUID?
        var sourceRaw: String
        var createdAt: Date
    }
}

struct BackupSummary: Equatable, Sendable {
    var createdAt: Date
    var accounts: Int
    var operations: Int
}

enum BackupArchiveError: Error, LocalizedError, Equatable {
    case notABackup
    case newerVersion
    case damaged

    var errorDescription: String? {
        switch self {
        case .notABackup: "This file isn't a Rolyn backup."
        case .newerVersion: "This backup comes from a newer Rolyn. Update the app to restore it."
        case .damaged: "This backup is damaged and can't be restored."
        }
    }
}

extension BackupArchive {
    var usesVersion2: Bool {
        transactions.contains { ($0.kindRaw == 2 && $0.transferToAccountId == nil) || $0.receivedMinor != nil }
            || categories.contains { $0.groupId != nil }
            || budgets.contains { $0.rolloverSince != nil }
            || goals != nil || goalEntries != nil || quickTemplates != nil
    }

    func stampedWithOldestReadableVersion() -> BackupArchive {
        var copy = self
        copy.version = usesVersion2 ? 2 : 1
        return copy
    }

    var summary: BackupSummary {
        BackupSummary(createdAt: createdAt, accounts: accounts.count, operations: transactions.count)
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(self)
        guard data.count <= Self.maximumEncodedBytes else {
            throw ImportResourceError.fileTooLarge(kind: "backup", maximumBytes: Self.maximumEncodedBytes)
        }
        return data
    }

    /// Validate the complete archive before restoration can replace any rows.
    /// Optional category references may outlive a deleted category in existing
    /// databases; preserving them also preserves the original backup exactly.
    func validate() throws {
        guard format == Self.formatIdentifier else { throw BackupArchiveError.notABackup }
        guard version <= Self.currentVersion else { throw BackupArchiveError.newerVersion }
        guard version > 0, createdAt.timeIntervalSinceReferenceDate.isFinite else {
            throw BackupArchiveError.damaged
        }

        func uniqueIDs<T: Identifiable>(_ entries: [T]) throws -> Set<UUID> where T.ID == UUID {
            let ids = Set(entries.map(\.id))
            guard ids.count == entries.count else { throw BackupArchiveError.damaged }
            return ids
        }
        func require(_ valid: Bool) throws {
            guard valid else { throw BackupArchiveError.damaged }
        }
        func validateMoney(_ amount: Int, code: String, exponent: Int) throws {
            // Imported and legacy accounts can use currencies outside the
            // picker catalog. Keep those codes, including three-decimal units,
            // while rejecting exponents that cannot be safely formatted.
            try require(code.utf8.count == 3 && code.utf8.allSatisfy {
                (65...90).contains($0) || (97...122).contains($0)
            })
            try require((0...3).contains(exponent) && amount != Int.min)
        }
        func validateColor(_ color: Int) throws {
            try require(UInt32(exactly: color) != nil)
        }

        let workspaceIDs = try uniqueIDs(workspaces)
        let accountIDs = try uniqueIDs(accounts)
        _ = try uniqueIDs(categories)
        _ = try uniqueIDs(transactions)
        _ = try uniqueIDs(recurringRules)
        _ = try uniqueIDs(budgets)
        _ = try uniqueIDs(subscriptions)
        let merchantIDs = try uniqueIDs(merchants)
        _ = try uniqueIDs(merchantRules)
        try require(Set(deletedSeedCategoryIds).count == deletedSeedCategoryIds.count)

        func validateKind(_ raw: Int, source: UUID, destination: UUID?, allowsAdjustment: Bool) throws {
            try require((0...2).contains(raw) && accountIDs.contains(source))
            if raw == 2 {
                guard let destination else { return try require(allowsAdjustment) }
                try require(accountIDs.contains(destination))
            } else {
                try require(destination == nil)
            }
        }

        for entry in workspaces { try validateColor(entry.colorHex) }
        for entry in accounts {
            try require(workspaceIDs.contains(entry.workspaceId))
            try validateColor(entry.iconColorHex)
            try validateMoney(entry.initialBalanceMinor, code: entry.currencyCode, exponent: entry.currencyExponent)
        }
        for entry in categories {
            if let workspaceId = entry.workspaceId { try require(workspaceIDs.contains(workspaceId)) }
            try require(CategoryKind(rawValue: entry.kindRaw) != nil)
            try validateColor(entry.colorHex)
            if entry.groupId != nil {
                try require(version >= 2 && entry.parentId == nil && entry.groupName?.isEmpty == false)
                try validateColor(entry.groupColorHex ?? 0)
            }
        }
        for entry in transactions {
            try validateMoney(entry.amountMinor, code: entry.currencyCode, exponent: entry.currencyExponent)
            try validateKind(entry.kindRaw, source: entry.accountId, destination: entry.transferToAccountId, allowsAdjustment: version >= 2)
            try require(entry.date.timeIntervalSinceReferenceDate.isFinite)
            try require(CategorizationSource(rawValue: entry.categorizationSourceRaw) != nil)
            try require(CategorizationConfidence(rawValue: entry.categorizationConfidenceRaw) != nil)
            if let received = entry.receivedMinor {
                guard let code = entry.receivedCurrencyCode, let exponent = entry.receivedCurrencyExponent else {
                    throw BackupArchiveError.damaged
                }
                try require(version >= 2 && entry.transferToAccountId != nil)
                try validateMoney(received, code: code, exponent: exponent)
            }
        }
        for entry in recurringRules {
            try validateMoney(entry.amountMinor, code: entry.currencyCode, exponent: entry.currencyExponent)
            try validateKind(entry.kindRaw, source: entry.accountId, destination: entry.transferToAccountId, allowsAdjustment: false)
            try require(entry.nextFireDate.timeIntervalSinceReferenceDate.isFinite)
            try require((0...1).contains(entry.scheduleKindRaw) && (1...31).contains(entry.monthlyDay))
            if entry.scheduleKindRaw == 1 { try require((1...12).contains(entry.scheduleMonth)) }
        }
        for entry in budgets {
            try require(workspaceIDs.contains(entry.workspaceId))
            try validateMoney(entry.limitMinor, code: entry.currencyCode, exponent: entry.currencyExponent)
            if let since = entry.rolloverSince {
                try require(version >= 2 && since.timeIntervalSinceReferenceDate.isFinite && (entry.rolloverBaseMinor ?? 0) >= 0)
            }
        }
        for entry in subscriptions {
            try require(workspaceIDs.contains(entry.workspaceId))
            try validateMoney(entry.amountMinor, code: entry.currencyCode, exponent: entry.currencyExponent)
            try require(Subscription.Cadence(rawValue: entry.cadence) != nil)
            try require(entry.nextChargeDate.timeIntervalSinceReferenceDate.isFinite)
            try validateColor(entry.colorHex)
        }
        let goalIDs = try uniqueIDs(goals ?? [])
        for goal in goals ?? [] {
            try require(version >= 2 && workspaceIDs.contains(goal.workspaceId) && goal.targetMinor > 0)
            try validateMoney(goal.targetMinor, code: goal.currencyCode, exponent: goal.currencyExponent)
            try validateColor(goal.colorHex)
            try require((goal.monthlyMinor ?? 1) > 0 && (1...28).contains(goal.reminderDay ?? 1))
            try require((goal.deadline ?? goal.createdAt).timeIntervalSinceReferenceDate.isFinite)
            try require(goal.createdAt.timeIntervalSinceReferenceDate.isFinite)
        }
        _ = try uniqueIDs(quickTemplates ?? [])
        for template in quickTemplates ?? [] {
            try require(version >= 2 && template.amountMinor > 0 && accountIDs.contains(template.accountId))
            try validateMoney(template.amountMinor, code: template.currencyCode, exponent: template.currencyExponent)
            try require(template.createdAt.timeIntervalSinceReferenceDate.isFinite)
        }
        _ = try uniqueIDs(goalEntries ?? [])
        for entry in goalEntries ?? [] {
            try require(version >= 2 && goalIDs.contains(entry.goalId) && entry.amountMinor != Int.min)
            try require(entry.date.timeIntervalSinceReferenceDate.isFinite)
        }
        for entry in merchantRules {
            try require(merchantIDs.contains(entry.merchantId))
            try require(CategorizationSource(rawValue: entry.sourceRaw) != nil)
            try require(entry.createdAt.timeIntervalSinceReferenceDate.isFinite)
        }
    }

    static func decode(_ data: Data) throws -> BackupArchive {
        guard data.count <= maximumEncodedBytes else {
            throw ImportResourceError.fileTooLarge(kind: "backup", maximumBytes: maximumEncodedBytes)
        }
        struct Header: Decodable {
            let format: String
            let version: Int
        }
        // Some document providers prepend the UTF-8 signature when copying JSON.
        let json = data.starts(with: [0xEF, 0xBB, 0xBF]) ? Data(data.dropFirst(3)) : data
        guard let header = try? JSONDecoder().decode(Header.self, from: json),
              header.format == formatIdentifier else { throw BackupArchiveError.notABackup }
        guard header.version <= currentVersion else { throw BackupArchiveError.newerVersion }
        guard let archive = try? JSONDecoder().decode(BackupArchive.self, from: json) else {
            throw BackupArchiveError.damaged
        }
        try archive.validate()
        return archive
    }
}

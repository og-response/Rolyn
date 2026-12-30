import Foundation

/// Builds the transaction an Apple Pay automation logs: the amount lands on the
/// chosen account, the merchant becomes the comment, and the category comes from
/// a category the user named after the shop → user merchant rules → the user's
/// own past picks for this merchant → known merchants → MCC → keywords.
///
/// Pure on purpose — no SwiftData, no notifications, no I/O — so the mapping is
/// unit-tested in isolation. The App Intent does the fetching and saving around it.
enum ApplePayEntry {
    struct Draft {
        let transaction: Transaction
        /// Resolved leaf category name for the "logged" notification, or `nil`
        /// when the purchase stayed uncategorized.
        let categoryName: String?
    }

    static func makeDraft(
        amount: Decimal,
        merchant rawMerchant: String,
        account: Account,
        categories: [Category],
        rules: [MerchantCategoryRule],
        now: Date,
        presetCategory: (categoryId: UUID, subcategoryId: UUID?)? = nil,
        history: [Transaction] = []
    ) -> Draft? {
        guard let money = Money(validating: amount, currency: account.currency),
              money.amountMinor > 0 else { return nil }

        let merchant = rawMerchant.trimmingCharacters(in: .whitespacesAndNewlines)
        let byId = Dictionary(categories.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        var categoryId = Category.uncategorizedId
        var subcategoryId: UUID?
        var merchantId: UUID?
        var confidence = CategorizationConfidence.high
        var needsReview = true

        if let preset = presetCategory,
           isValidCategory(preset.categoryId, subcategoryId: preset.subcategoryId,
                           in: byId, workspaceId: account.workspaceId) {
            // A card→category rule wins outright: the user chose it for this card.
            categoryId = preset.categoryId
            subcategoryId = preset.subcategoryId
            needsReview = false
        } else {
            let result = TransactionCategorizer.Rolyn(userRules: rules, categories: categories).categorize(
                transaction: TransactionCategorizationInput(rawMerchantDescription: merchant, kind: .expense)
            )
            merchantId = result.merchant?.id
            confidence = result.confidence
            if let named = categoryMatchingMerchant(merchant, in: categories, workspaceId: account.workspaceId) {
                categoryId = named.parentId ?? named.id
                subcategoryId = named.parentId == nil ? nil : named.id
                confidence = .high
                needsReview = false
            } else if result.source == .userMerchantRule,
                      isValidCategory(result.categoryId, subcategoryId: result.subcategoryId,
                                      in: byId, workspaceId: account.workspaceId) {
                categoryId = result.categoryId
                subcategoryId = result.subcategoryId
                needsReview = false
            } else if let learned = MerchantCategoryHistory.learned(for: merchant, from: history, categories: categories),
                      isValidCategory(learned.categoryId, subcategoryId: learned.subcategoryId,
                                      in: byId, workspaceId: account.workspaceId) {
                categoryId = learned.categoryId
                subcategoryId = learned.subcategoryId
                confidence = learned.isSettled ? .high : .medium
                needsReview = !learned.isSettled
            } else if result.source != .fallback,
                      isValidCategory(result.categoryId, subcategoryId: result.subcategoryId,
                                      in: byId, workspaceId: account.workspaceId) {
                categoryId = result.categoryId
                subcategoryId = result.subcategoryId
            }
        }

        let leafId = subcategoryId ?? categoryId
        let categoryName = leafId == Category.uncategorizedId ? nil : byId[leafId]?.name

        let transaction = Transaction(
            id: UUID(),
            money: money,
            kind: .expense,
            date: now,
            accountId: account.id,
            categoryId: categoryId,
            subcategoryId: subcategoryId,
            merchantId: merchantId,
            originalMerchantName: merchant.isEmpty ? nil : merchant,
            categorizationSource: .automatic,
            categorizationConfidence: confidence,
            comment: merchant,
            needsReview: needsReview,
            recurringRuleId: nil,
            importKey: nil
        )
        return Draft(transaction: transaction, categoryName: categoryName)
    }

    static func guessed(_ draft: Draft, as category: Category) -> Draft {
        var transaction = draft.transaction
        transaction.categoryId = category.parentId ?? category.id
        transaction.subcategoryId = category.parentId == nil ? nil : category.id
        transaction.categorizationConfidence = .low
        transaction.needsReview = true
        return Draft(transaction: transaction, categoryName: category.name)
    }

    /// Review updates the original purchase, never creates a second charge.
    static func categorized(
        _ transaction: Transaction,
        categoryId: UUID,
        subcategoryId: UUID?,
        categories: [Category]
    ) -> Transaction? {
        let byId = Dictionary(categories.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        guard case .expense = transaction.kind,
              isValidCategory(categoryId, subcategoryId: subcategoryId, in: byId) else { return nil }
        var updated = transaction
        updated.categoryId = categoryId
        updated.subcategoryId = subcategoryId
        updated.categorizationSource = .userTransactionOverride
        updated.categorizationConfidence = .high
        updated.needsReview = false
        return updated
    }

    private static func isValidCategory(
        _ categoryId: UUID, subcategoryId: UUID?, in categories: [UUID: Category], workspaceId: UUID? = nil
    ) -> Bool {
        guard let root = categories[categoryId], root.parentId == nil,
              root.kind == .expense || root.kind == .both || root.isSystem else { return false }
        if let workspaceId, let rootWorkspaceId = root.workspaceId, rootWorkspaceId != workspaceId { return false }
        if let subcategoryId {
            guard let child = categories[subcategoryId], child.parentId == root.id,
                  root.workspaceId == nil || child.workspaceId == root.workspaceId,
                  child.kind == .expense || child.kind == .both else { return false }
            if let workspaceId, let childWorkspaceId = child.workspaceId, childWorkspaceId != workspaceId { return false }
        }
        return true
    }

    /// A non-system category the user named after this shop — the branch that
    /// also carries the brand logo. Mirrors AddTransactionViewModel's lookup.
    private static func categoryMatchingMerchant(_ merchant: String, in categories: [Category], workspaceId: UUID) -> Category? {
        let normalizer = MerchantNormalizer()
        let needle = normalizer.normalize(merchant)
        guard !needle.isEmpty else { return nil }
        let byId = Dictionary(categories.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let matches = categories.filter {
            !$0.isSystem && normalizer.normalize($0.name) == needle
                && isValidCategory($0.parentId ?? $0.id, subcategoryId: $0.parentId == nil ? nil : $0.id,
                                   in: byId, workspaceId: workspaceId)
        }
        return matches.first { $0.parentId != nil } ?? matches.first
    }
}

/// One deterministic account-selection policy for both the immediate App
/// Intent path and the deferred queue drain. Keeping this pure prevents a
/// locked-phone retry from choosing a different account for the same payment.
enum ApplePayAccountSelector {
    static func select(
        from accounts: [Account],
        workspaceId: UUID?,
        preferredAccountId: UUID?,
        currencyCode: String?
    ) -> Account? {
        let workspacePool = workspaceId.map { id in
            accounts.filter { $0.workspaceId == id }
        } ?? accounts
        guard !workspacePool.isEmpty else { return nil }

        let normalizedCurrency = currencyCode?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let pool: [Account]
        if let normalizedCurrency, !normalizedCurrency.isEmpty {
            pool = workspacePool.filter {
                $0.currency.code.caseInsensitiveCompare(normalizedCurrency) == .orderedSame
            }
            // A Wallet amount is denominated in the currency it reports. Using
            // an arbitrary account here would silently turn (for example)
            // USD 100 into PLN 100. Keep the entry queued until a compatible
            // account exists instead.
            guard !pool.isEmpty else { return nil }
        } else {
            // Older queued entries didn't record a currency, so preserve their
            // previous preferred/main-account behavior during migration.
            pool = workspacePool
        }

        if let preferredAccountId,
           let preferred = pool.first(where: { $0.id == preferredAccountId }) {
            return preferred
        }
        return pool.first(where: \.isMain) ?? pool.first
    }
}

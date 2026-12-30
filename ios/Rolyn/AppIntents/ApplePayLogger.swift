import Foundation

/// Shared, pure Apple Pay routing for both the instant intent and the queued
/// drain: resolve the card rule + pick a currency-compatible account, then build
/// the draft with that rule's preset. Fetching and saving stay with the caller.
enum ApplePayLogger {
    static func migratedRouting(
        _ captured: ApplePayRoutingSnapshot, accounts: [Account], migrations descriptors: [SharedWorkspaceDescriptor]
    ) -> ApplePayRoutingSnapshot {
        var routing = captured
        let migrations = descriptors.filter { $0.ready && !$0.revoked }
        func mapped(_ id: UUID?) -> UUID? {
            guard let id, !accounts.contains(where: { $0.id == id }) else { return id }
            return migrations.lazy.map { SharedIdentity.uuid("\($0.id):\(id)") }
                .first(where: { candidate in accounts.contains { $0.id == candidate } }) ?? id
        }
        let originalWorkspace = routing.preferences.walletDestination?.workspaceId ?? routing.preferences.workspaceId
        let migration = migrations.first { $0.sourceID == originalWorkspace }
        routing.preferences.selectedAccountId = mapped(routing.preferences.selectedAccountId)
        if var destination = routing.preferences.walletDestination {
            destination.workspaceId = migration?.id ?? destination.workspaceId
            destination.accountId = mapped(destination.accountId)
            routing.preferences.walletDestination = destination
        } else {
            routing.preferences.workspaceId = migration?.id ?? routing.preferences.workspaceId
        }
        if var rule = routing.cardRule {
            let originalAccount = rule.accountId
            rule.accountId = mapped(originalAccount)
            let cardMigration: SharedWorkspaceDescriptor?
            if let originalAccount, originalAccount != rule.accountId {
                cardMigration = migrations.first {
                    SharedIdentity.uuid("\($0.id):\(originalAccount)") == rule.accountId
                }
            } else {
                // A rule already pointing at a shared account carries shared
                // categories as well. Mapping them again would break its preset.
                cardMigration = originalAccount == nil ? migration : nil
            }
            if let cardMigration, routing.categoryNamespace != cardMigration.id {
                func category(_ id: UUID?) -> UUID? {
                    id.map { $0 == Category.uncategorizedId ? $0 : SharedIdentity.uuid("\(cardMigration.id):\($0)") }
                }
                rule.categoryId = category(rule.categoryId)
                rule.subcategoryId = category(rule.subcategoryId)
                routing.categoryNamespace = cardMigration.id
            }
            routing.cardRule = rule
        }
        return routing
    }

    /// The account to charge plus its card rule (for the draft's preset), or nil
    /// when no currency-compatible account exists in the workspace.
    static func resolveAccount(
        currencyCode: String?,
        card: String,
        accounts: [Account],
        workspaceId: UUID?,
        preferredAccountId: UUID?
    ) -> (account: Account, cardRule: CardRule?)? {
        var routing = ApplePayRoutingSnapshot(
            preferences: ApplePayRoutingPreferences(workspaceId: workspaceId, selectedAccountId: preferredAccountId),
            cardRule: nil
        )
        do { routing.cardRule = try CardRuleStore.ruleThrowing(for: card) }
        catch { routing.cardRuleLookupPending = true }
        return resolveAccount(currencyCode: currencyCode, accounts: accounts, routing: routing)
    }

    static func resolveAccount(
        currencyCode: String?, accounts: [Account], routing: ApplePayRoutingSnapshot
    ) -> (account: Account, cardRule: CardRule?)? {
        guard routing.cardRuleLookupPending != true,
              routing.preferences.walletDestinationLookupPending != true else { return nil }
        let cardRule = routing.cardRule
        if let explicitId = cardRule?.accountId {
            guard let account = accounts.first(where: { $0.id == explicitId }) else { return nil }
            let currency = currencyCode?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard currency.isEmpty || account.currency.code.caseInsensitiveCompare(currency) == .orderedSame else {
                return nil
            }
            return (account, cardRule)
        }
        let destination = routing.preferences.walletDestination
        if let destination, let preferredId = destination.accountId,
           !accounts.contains(where: { $0.id == preferredId && $0.workspaceId == destination.workspaceId }) {
            return nil
        }
        let workspaceId = destination?.workspaceId ?? routing.preferences.workspaceId
        let preferredId = destination.map(\.accountId) ?? routing.preferences.selectedAccountId
        guard let account = ApplePayAccountSelector.select(
            from: accounts,
            workspaceId: workspaceId,
            preferredAccountId: preferredId,
            currencyCode: currencyCode
        ) else { return nil }
        return (account, cardRule)
    }

    /// The draft for a resolved account, applying the card rule's preset category.
    /// Nil for an unparseable or zero amount.
    static func draft(
        amount: Decimal,
        merchant: String,
        date: Date,
        account: Account,
        cardRule: CardRule?,
        categories: [Category],
        rules: [MerchantCategoryRule],
        history: [Transaction],
        guesser: MerchantCategoryGuesser
    ) async -> ApplePayEntry.Draft? {
        guard let draft = ApplePayEntry.makeDraft(
            amount: amount,
            merchant: merchant,
            account: account,
            categories: categories,
            rules: rules,
            now: date,
            presetCategory: cardRule?.presetCategory(in: categories),
            history: history
        ) else { return nil }
        guard draft.transaction.categoryId == Category.uncategorizedId,
              let guess = await guesser.guess(merchant, categories) else { return draft }
        return ApplePayEntry.guessed(draft, as: guess)
    }

    static func history(
        from transactions: any TransactionStore, accounts: [Account], workspaceId: UUID?
    ) async -> [Transaction] {
        let ids = accounts.filter { $0.workspaceId == workspaceId }.map(\.id)
        guard !ids.isEmpty else { return [] }
        return (try? await transactions.recent(limit: MerchantCategoryHistory.depth, accountIds: ids)) ?? []
    }
}

import Foundation
import AppIntents
import WidgetKit

/// Appends a digit to the shared keypad draft. WidgetKit reloads the widget
/// after the intent runs, so the view re-reads the new amount on its own.
struct AppendDigitIntent: AppIntent {
    static let title: LocalizedStringResource = "Type a digit"
    static let isDiscoverable = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @Parameter(title: "Digit") var digit: Int

    init() {}
    init(digit: Int) { self.digit = digit }

    func perform() async throws -> some IntentResult {
        var draft = QuickDraftStore.load()
        draft.amountMinor = QuickDraft.appendingDigit(digit, to: draft.amountMinor)
        QuickDraftStore.save(draft)
        return .result()
    }
}

struct DeleteDigitIntent: AppIntent {
    static let title: LocalizedStringResource = "Delete a digit"
    static let isDiscoverable = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    func perform() async throws -> some IntentResult {
        var draft = QuickDraftStore.load()
        draft.amountMinor = QuickDraft.deletingDigit(from: draft.amountMinor)
        QuickDraftStore.save(draft)
        return .result()
    }
}

struct PickCategoryIntent: AppIntent {
    static let title: LocalizedStringResource = "Pick a category"
    static let isDiscoverable = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @Parameter(title: "Category") var categoryId: String
    @Parameter(title: "Workspace") var workspaceId: String?
    @Parameter(title: "Account") var accountId: String?
    @Parameter(title: "Currency") var currencyCode: String?
    @Parameter(title: "Currency precision") var currencyExponent: Int?
    @Parameter(title: "Currency symbol") var currencySymbol: String?

    init() {}
    init(categoryId: String, target: QuickExpenseTarget?) {
        self.categoryId = categoryId
        self.workspaceId = target?.workspaceId.uuidString
        self.accountId = target?.accountId.uuidString
        self.currencyCode = target?.currencyCode
        self.currencyExponent = target?.currencyExponent
        self.currencySymbol = target?.currencySymbol
    }

    func perform() async throws -> some IntentResult {
        var draft = QuickDraftStore.load()
        draft.categoryId = UUID(uuidString: categoryId)
        draft.target = QuickExpenseTarget(
            workspaceId: workspaceId.flatMap(UUID.init(uuidString:)),
            accountId: accountId.flatMap(UUID.init(uuidString:)),
            currencyCode: currencyCode,
            currencyExponent: currencyExponent,
            currencySymbol: currencySymbol
        )
        QuickDraftStore.save(draft)
        return .result()
    }
}

struct ClearDraftIntent: AppIntent {
    static let title: LocalizedStringResource = "Clear"
    static let isDiscoverable = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    func perform() async throws -> some IntentResult {
        QuickDraftStore.clear()
        return .result()
    }
}

/// Commits the draft: enqueues a pending expense for the app's ModelActor to
/// persist, then clears the keypad and refreshes every widget.
struct SaveQuickExpenseIntent: AppIntent {
    static let title: LocalizedStringResource = "Save expense"
    static let isDiscoverable = false
    // Draft editing is harmless, but committing a financial record must prove
    // local device ownership even when invoked outside the app UI.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @Parameter(title: "Workspace") var workspaceId: String?
    @Parameter(title: "Account") var accountId: String?
    @Parameter(title: "Currency") var currencyCode: String?
    @Parameter(title: "Currency precision") var currencyExponent: Int?

    init() {}
    init(target: QuickExpenseTarget?) {
        self.workspaceId = target?.workspaceId.uuidString
        self.accountId = target?.accountId.uuidString
        self.currencyCode = target?.currencyCode
        self.currencyExponent = target?.currencyExponent
    }

    func perform() async throws -> some IntentResult {
        let draft = QuickDraftStore.load()
        guard let categoryId = draft.categoryId, draft.amountMinor > 0 else {
            return .result()
        }
        guard let target = QuickExpenseTarget(
            workspaceId: workspaceId.flatMap(UUID.init(uuidString:)),
            accountId: accountId.flatMap(UUID.init(uuidString:)),
            currencyCode: currencyCode,
            currencyExponent: currencyExponent
        ) ?? draft.target else {
            throw QuickLogIntentError.destinationUnavailable
        }
        guard QuickExpenseQueue.enqueue(
            PendingExpense(
                id: UUID(),
                categoryId: categoryId,
                amountMinor: draft.amountMinor,
                at: Date(),
                workspaceId: target.workspaceId,
                accountId: target.accountId,
                currencyCode: target.currencyCode,
                currencyExponent: target.currencyExponent
            )
        ) else {
            throw QuickLogIntentError.queueUnavailable
        }
        QuickDraftStore.clear()
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

private enum QuickLogIntentError: Error, LocalizedError {
    case queueUnavailable
    case destinationUnavailable

    var errorDescription: String? {
        switch self {
        case .queueUnavailable:
            "Couldn't save the expense. Your Quick Log draft was kept so you can try again."
        case .destinationUnavailable:
            "Open Rolyn to choose an account before saving this Quick Log expense."
        }
    }
}

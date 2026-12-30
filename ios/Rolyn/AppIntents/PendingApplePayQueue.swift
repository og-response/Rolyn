import Foundation

/// A purchase the automation captured but couldn't persist yet (usually the
/// device was locked). Waits in the App Group until the app next drains it.
struct PendingApplePayEntry: Codable, Sendable {
    /// Decimal, string-encoded so no binary-float rounding sneaks in.
    let amount: String
    /// Optional for backward-compatible decoding of older entries.
    var currencyCode: String?
    let merchant: String
    /// The Apple Pay card, so the drain can still apply its card→category rule.
    var card: String = ""
    let date: Date
    var id: UUID?
    var workspaceId: UUID?
    var accountId: UUID?
    var routing: ApplePayRoutingSnapshot?
    var source: ApplePayCaptureSource?
}

/// Tiny FIFO in App Group defaults — only recent unsaved entries, at the App
/// Group's weaker protection (the price of being writable while locked).
@MainActor
enum PendingApplePayQueue {
    private static let key = "applepay.pending.v1"
    static let maxEntries = 100
    static func append(
        amount: Decimal,
        currencyCode: String,
        merchant: String,
        card: String,
        date: Date,
        routing: ApplePayRoutingSnapshot? = nil,
        source: ApplePayCaptureSource? = nil,
        defaults: UserDefaults = AppGroup.defaults
    ) throws {
        var items = try load(defaults: defaults)
        guard items.count < maxEntries else { throw QueueError.capacityExceeded }
        let workspaceId: UUID?
        let accountId: UUID?
        if let routing {
            workspaceId = routing.preferences.walletDestination?.workspaceId ?? routing.preferences.workspaceId
            accountId = routing.cardRule?.accountId
                ?? (routing.preferences.walletDestination.map(\.accountId) ?? routing.preferences.selectedAccountId)
        } else {
            workspaceId = AppSettings.shared.selectedWorkspaceId
            accountId = AppSettings.shared.selectedAccountId
        }
        items.append(PendingApplePayEntry(
            amount: "\(amount)",
            currencyCode: currencyCode,
            merchant: merchant,
            card: card,
            date: date,
            id: UUID(),
            workspaceId: workspaceId,
            accountId: accountId,
            routing: routing,
            source: source
        ))
        try save(items, defaults: defaults)
    }

    static func load(defaults: UserDefaults = AppGroup.defaults) throws -> [PendingApplePayEntry] {
        try SecureStorage.getEncryptedThrowing(
            [PendingApplePayEntry].self,
            forKey: key,
            defaults: defaults
        ) ?? []
    }

    static func save(_ items: [PendingApplePayEntry], defaults: UserDefaults = AppGroup.defaults) throws {
        guard !items.isEmpty else { defaults.removeObject(forKey: key); return }
        guard items.count <= maxEntries else { throw QueueError.capacityExceeded }
        try SecureStorage.setEncryptedThrowing(items, forKey: key, defaults: defaults)
    }

    /// Only remove acknowledged identities from the latest queue. Saving a
    /// drain's earlier snapshot would erase captures added during its awaits.
    static func acknowledge(ids: Set<UUID>, defaults: UserDefaults = AppGroup.defaults) throws {
        guard !ids.isEmpty else { return }
        let latest = try load(defaults: defaults)
        try save(latest.filter { $0.id.map(ids.contains) != true }, defaults: defaults)
    }

    static func updateRouting(_ updates: [UUID: ApplePayRoutingSnapshot], defaults: UserDefaults = AppGroup.defaults) throws {
        guard !updates.isEmpty else { return }
        var latest = try load(defaults: defaults)
        for index in latest.indices {
            guard let id = latest[index].id, let routing = updates[id] else { continue }
            latest[index].routing = routing
        }
        try save(latest, defaults: defaults)
    }

    enum QueueError: Error, Equatable {
        case capacityExceeded
    }
}

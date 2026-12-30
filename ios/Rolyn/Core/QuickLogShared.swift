import Foundation

/// A category the Quick Log widget can log against. Carried in the snapshot so
/// the widget shows real names and icons without reaching into the store.
struct QuickCategory: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var name: String
    var iconSymbol: String
    var colorHex: UInt32
}

/// Immutable monetary destination captured when a category is selected in the
/// widget. Keeping it in the draft avoids pairing an old category/amount with a
/// newer workspace snapshot if the app changes scope before Save is tapped.
struct QuickExpenseTarget: Codable, Equatable, Sendable {
    var workspaceId: UUID
    var accountId: UUID
    var currencyCode: String
    var currencyExponent: Int
    var currencySymbol: String? = nil

    init?(
        workspaceId: UUID?,
        accountId: UUID?,
        currencyCode: String?,
        currencyExponent: Int?,
        currencySymbol: String? = nil
    ) {
        guard let workspaceId, let accountId,
              let currencyCode, !currencyCode.isEmpty,
              let currencyExponent, (0...3).contains(currencyExponent) else { return nil }
        self.workspaceId = workspaceId
        self.accountId = accountId
        self.currencyCode = currencyCode
        self.currencyExponent = currencyExponent
        self.currencySymbol = currencySymbol
    }
}

enum QuickAmountText {
    static func format(minor: Int, symbol: String, exponent rawExponent: Int) -> String {
        let exponent = max(0, min(3, rawExponent))
        let scale = (0..<exponent).reduce(1) { value, _ in value * 10 }
        let whole = minor / scale
        let fraction = minor % scale
        let grouped = grouped(whole)
        let number = exponent == 0
            ? grouped
            : "\(grouped),\(String(format: "%0*d", exponent, fraction))"
        return symbol.isEmpty ? number : "\(number) \(symbol)"
    }

    private static func grouped(_ value: Int) -> String {
        let digits = String(value)
        guard digits.count > 3 else { return digits }
        var result = ""
        for (offset, character) in digits.reversed().enumerated() {
            if offset > 0, offset.isMultiple(of: 3) { result.append("\u{00A0}") }
            result.append(character)
        }
        return String(result.reversed())
    }
}

/// The live keypad state shared between the Quick Log widget view and its App
/// Intents — a tapped digit lands here and the view re-renders from it.
struct QuickDraft: Codable, Equatable, Sendable {
    var categoryId: UUID?
    var amountMinor: Int
    var target: QuickExpenseTarget? = nil

    static let empty = QuickDraft(categoryId: nil, amountMinor: 0)

    /// Guarded so a stuck finger can't overflow the amount (~999,999.99).
    static func appendingDigit(_ digit: Int, to amountMinor: Int) -> Int {
        guard (0...9).contains(digit) else { return amountMinor }
        let next = amountMinor * 10 + digit
        return min(next, 99_999_999)
    }

    static func deletingDigit(from amountMinor: Int) -> Int { amountMinor / 10 }
}

enum QuickDraftStore {
    static let key = "quickDraft.v1"

    static var sharedDefaults: UserDefaults { AppGroup.defaults }

    static func load(defaults: UserDefaults = sharedDefaults) -> QuickDraft {
        guard let data = defaults.data(forKey: key),
              let draft = try? JSONDecoder().decode(QuickDraft.self, from: data) else { return .empty }
        return draft
    }

    static func save(_ draft: QuickDraft, defaults: UserDefaults = sharedDefaults) {
        guard let data = try? JSONEncoder().encode(draft) else { return }
        defaults.set(data, forKey: key)
    }

    static func clear(defaults: UserDefaults = sharedDefaults) {
        defaults.removeObject(forKey: key)
    }
}

/// A tap-logged expense waiting for the app's ModelActor to commit it. Writes
/// and aggregate maintenance run on `RolynStore`; the widget only enqueues here
/// and the app drains it into a real transaction on its next foreground refresh.
struct PendingExpense: Codable, Equatable, Sendable {
    var id: UUID
    var categoryId: UUID
    var amountMinor: Int
    var at: Date
    var workspaceId: UUID? = nil
    var accountId: UUID? = nil
    var currencyCode: String? = nil
    var currencyExponent: Int? = nil
    var subcategoryId: UUID? = nil
    var comment: String? = nil
}

struct QuickTemplateTile: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var name: String
    var icon: String
    var colorHex: UInt32
    var amountText: String
    var amountMinor: Int
    var currencyCode: String
    var currencyExponent: Int
    var workspaceId: UUID
    var accountId: UUID
    var categoryId: UUID
    var subcategoryId: UUID?
}

struct QuickTemplateTap: Codable, Equatable, Sendable {
    static let undoWindow: TimeInterval = 6
    private static let repeatGuard: TimeInterval = 1.5
    private static let key = "quickTemplateTap.v1"

    var templateId: UUID
    var expenseId: UUID
    var at: Date

    static func latest(defaults: UserDefaults = AppGroup.defaults) -> QuickTemplateTap? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(QuickTemplateTap.self, from: $0) }
    }

    static func clear(defaults: UserDefaults = AppGroup.defaults) { defaults.removeObject(forKey: key) }

    static func undoable(now: Date, pending: [PendingExpense], defaults: UserDefaults = AppGroup.defaults) -> QuickTemplateTap? {
        guard let tap = latest(defaults: defaults), (0..<undoWindow).contains(now.timeIntervalSince(tap.at)),
              pending.contains(where: { $0.id == tap.expenseId }) else { return nil }
        return tap
    }

    static func log(
        _ tile: QuickTemplateTile, now: Date, defaults: UserDefaults = AppGroup.defaults,
        enqueue: (PendingExpense) -> Bool = { QuickExpenseQueue.enqueue($0) }
    ) -> Bool {
        if let last = latest(defaults: defaults), last.templateId == tile.id,
           (0..<repeatGuard).contains(now.timeIntervalSince(last.at)) { return true }
        let expense = PendingExpense(
            id: UUID(), categoryId: tile.categoryId, amountMinor: tile.amountMinor, at: now,
            workspaceId: tile.workspaceId, accountId: tile.accountId,
            currencyCode: tile.currencyCode, currencyExponent: tile.currencyExponent,
            subcategoryId: tile.subcategoryId, comment: tile.name
        )
        guard enqueue(expense) else { return false }
        let tap = QuickTemplateTap(templateId: tile.id, expenseId: expense.id, at: now)
        if let data = try? JSONEncoder().encode(tap) { defaults.set(data, forKey: key) }
        return true
    }
}

enum QuickExpenseQueue {
    static let key = "quickExpenseQueue.v1"
    static let maxEntries = 100
    private static let fileName = "quickExpenseQueue.v2.json"

    static var sharedDefaults: UserDefaults { AppGroup.defaults }

    /// Production app/widget access is coordinated through a shared file. Unlike
    /// UserDefaults read-modify-write, NSFileCoordinator serializes writers from
    /// the app and extension and lets the app acknowledge only processed IDs.
    static func load() -> [PendingExpense] {
        guard let fileURL = sharedFileURL else { return load(defaults: sharedDefaults) }
        migrateLegacyQueueIfNeeded()
        return load(fileURL: fileURL)
    }

    static func load(defaults: UserDefaults) -> [PendingExpense] {
        guard let data = defaults.data(forKey: key),
              let items = try? JSONDecoder().decode([PendingExpense].self, from: data) else { return [] }
        return items
    }

    @discardableResult
    static func enqueue(_ expense: PendingExpense) -> Bool {
        guard let fileURL = sharedFileURL else {
            return enqueue(expense, defaults: sharedDefaults)
        }
        migrateLegacyQueueIfNeeded()
        return enqueue(expense, fileURL: fileURL)
    }

    @discardableResult
    static func enqueue(_ expense: PendingExpense, fileURL: URL) -> Bool {
        var accepted = false
        let wrote = updateShared(at: fileURL) { items in
            if items.contains(where: { $0.id == expense.id }) {
                accepted = true
                return
            }
            guard items.count < maxEntries else { return }
            items.append(expense)
            accepted = true
        }
        return wrote && accepted
    }

    @discardableResult
    static func enqueue(_ expense: PendingExpense, defaults: UserDefaults) -> Bool {
        var items = load(defaults: defaults)
        guard !items.contains(where: { $0.id == expense.id }) else { return true }
        guard items.count < maxEntries else { return false }
        items.append(expense)
        guard let data = try? JSONEncoder().encode(items) else { return false }
        defaults.set(data, forKey: key)
        return true
    }

    @discardableResult
    static func acknowledge(ids: Set<UUID>) -> Bool {
        guard !ids.isEmpty else { return true }
        guard let fileURL = sharedFileURL else {
            return acknowledge(ids: ids, defaults: sharedDefaults)
        }
        return acknowledge(ids: ids, fileURL: fileURL)
    }

    @discardableResult
    static func acknowledge(ids: Set<UUID>, fileURL: URL) -> Bool {
        guard !ids.isEmpty else { return true }
        return updateShared(at: fileURL) { items in
            items.removeAll { ids.contains($0.id) }
        }
    }

    @discardableResult
    static func acknowledge(ids: Set<UUID>, defaults: UserDefaults) -> Bool {
        guard !ids.isEmpty else { return true }
        var items = load(defaults: defaults)
        items.removeAll { ids.contains($0.id) }
        guard let data = try? JSONEncoder().encode(items) else { return false }
        defaults.set(data, forKey: key)
        return true
    }

    @discardableResult
    static func clear() -> Bool {
        guard let fileURL = sharedFileURL else {
            return clear(defaults: sharedDefaults)
        }
        let cleared = clear(fileURL: fileURL)
        guard cleared else { return false }
        sharedDefaults.removeObject(forKey: key)
        return true
    }

    @discardableResult
    static func clear(fileURL: URL) -> Bool {
        updateShared(at: fileURL) { $0.removeAll() }
    }

    @discardableResult
    static func clear(defaults: UserDefaults) -> Bool {
        defaults.removeObject(forKey: key)
        return true
    }

    private static var sharedFileURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: AppGroup.identifier)?
            .appendingPathComponent(fileName, isDirectory: false)
    }

    private static func migrateLegacyQueueIfNeeded() {
        let legacy = load(defaults: sharedDefaults)
        guard !legacy.isEmpty else { return }
        guard let fileURL = sharedFileURL else { return }
        let migrated = updateShared(at: fileURL) { items in
            let known = Set(items.map(\.id))
            let available = max(0, maxEntries - items.count)
            items.append(contentsOf: legacy.filter { !known.contains($0.id) }.prefix(available))
        }
        if migrated { sharedDefaults.removeObject(forKey: key) }
    }

    static func load(fileURL url: URL) -> [PendingExpense] {
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        var result: [PendingExpense] = []
        coordinator.coordinate(
            readingItemAt: url,
            options: .withoutChanges,
            error: &coordinationError
        ) { coordinatedURL in
            guard let data = try? Data(contentsOf: coordinatedURL),
                  let decoded = try? JSONDecoder().decode([PendingExpense].self, from: data)
            else { return }
            result = decoded
        }
        return coordinationError == nil ? result : []
    }

    @discardableResult
    private static func updateShared(
        at url: URL,
        _ update: (inout [PendingExpense]) -> Void
    ) -> Bool {
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        var wrote = false
        coordinator.coordinate(
            writingItemAt: url,
            options: .forMerging,
            error: &coordinationError
        ) { coordinatedURL in
            var items: [PendingExpense] = []
            if FileManager.default.fileExists(atPath: coordinatedURL.path) {
                guard let data = try? Data(contentsOf: coordinatedURL) else { return }
                if !data.isEmpty {
                    guard let decoded = try? JSONDecoder().decode([PendingExpense].self, from: data)
                    else { return }
                    items = decoded
                }
            }
            update(&items)
            guard let data = try? JSONEncoder().encode(items) else { return }
            do {
                // Encrypt the pending-expense amounts at rest. UnlessOpen so the
                // widget's post-auth (unlocked) read-modify-write still works.
                try data.write(to: coordinatedURL, options: [.atomic, .completeFileProtectionUnlessOpen])
                wrote = true
            } catch {
                wrote = false
            }
        }
        return coordinationError == nil && wrote
    }
}

import Foundation
import UIKit

struct TransactionChange: Equatable, Sendable {
    var before: [Transaction]
    var after: [Transaction]

    var inverse: TransactionChange { TransactionChange(before: after, after: before) }
    var removed: Set<UUID> { Set(before.map(\.id)).subtracting(after.map(\.id)) }
}

@MainActor
final class TransactionEdits {
    private unowned let deps: AppDependencies
    private var pending: Task<Void, Never>?
    private var renewedIDs: [UUID: UUID] = [:]
    var undoManager: () -> UndoManager? = {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }?
            .keyWindow?.undoManager
    }

    init(deps: AppDependencies) { self.deps = deps }

    func save(_ transactions: [Transaction]) async throws {
        let before = try await deps.transactions.transactions(ids: Set(transactions.map(\.id)))
        try await deps.transactions.save(transactions)
        register(
            TransactionChange(before: before, after: transactions),
            name: Self.name(before.isEmpty ? "Add" : "Edit", count: transactions.count)
        )
    }

    func delete(_ ids: Set<UUID>) async throws {
        let before = try await deps.transactions.transactions(ids: ids)
        guard !before.isEmpty else { return }
        try await deps.transactions.replace(deleting: ids, saving: [])
        register(TransactionChange(before: before, after: []), name: Self.name("Delete", count: before.count))
    }

    func restore(_ transactions: [Transaction]) async throws {
        try await replace(deleting: [], saving: transactions)
    }

    func settled() async { await pending?.value }

    func forget() { undoManager()?.removeAllActions(withTarget: self) }

    private func register(_ change: TransactionChange, name: String) {
        guard change.before != change.after, let manager = undoManager() else { return }
        manager.registerUndo(withTarget: self) { edits in
            MainActor.assumeIsolated { edits.revert(change, name: name) }
        }
        manager.setActionName(name)
    }

    private func revert(_ change: TransactionChange, name: String) {
        register(change.inverse, name: name)
        pending = Task { [pending] in
            await pending?.value
            await apply(change.inverse)
        }
    }

    private func apply(_ change: TransactionChange) async {
        do {
            let accounts = Set(try await deps.accounts.all(workspaceId: nil).map(\.id))
            let categories = Set(try await deps.categories.all(workspaceId: nil).map(\.id))
            let restored = change.after.filter { accounts.contains($0.accountId) }.map { transaction in
                var transaction = transaction
                if let category = transaction.categoryId, !categories.contains(category) {
                    transaction.categoryId = Category.uncategorizedId
                    transaction.subcategoryId = nil
                } else if let subcategory = transaction.subcategoryId, !categories.contains(subcategory) {
                    transaction.subcategoryId = nil
                }
                return transaction
            }
            try await replace(deleting: change.removed, saving: restored)
            deps.noteDataChanged()
        } catch {
            forget()
            HapticsEngine.shared.keyTap()
        }
    }

    private func replace(deleting ids: Set<UUID>, saving transactions: [Transaction]) async throws {
        let renewed = try await deps.transactions.replace(
            deleting: Set(ids.map(currentID)),
            saving: transactions.map { transaction in
                var copy = transaction
                copy.id = currentID(transaction.id)
                return copy
            }
        )
        renewedIDs.merge(renewed) { _, latest in latest }
    }

    private func currentID(_ id: UUID) -> UUID {
        var id = id
        while let renewed = renewedIDs[id] { id = renewed }
        return id
    }

    private static func name(_ action: String, count: Int) -> String {
        count == 1 ? "\(action) Operation" : "\(action) \(count) Operations"
    }
}

import Foundation

struct QuickTemplate: Identifiable, Hashable, Sendable {
    static let limit = 4

    let id: UUID
    var workspaceId: UUID
    var name: String
    var money: Money
    var accountId: UUID
    var categoryId: UUID
    var subcategoryId: UUID?
    var createdAt: Date

    var effectiveCategoryId: UUID { subcategoryId ?? categoryId }
}

import Foundation

struct Budget: Identifiable, Hashable, Sendable {
    let id: UUID
    var workspaceId: UUID
    var categoryId: UUID
    var limit: Money
    var rollover: Rollover?
    var carriedMinor = 0

    struct Rollover: Hashable, Sendable {
        var since: Date
        var baseMinor = 0
    }

    init(id: UUID, workspaceId: UUID = Workspace.defaultId, categoryId: UUID, limit: Money, rollover: Rollover? = nil) {
        self.id = id
        self.workspaceId = workspaceId
        self.categoryId = categoryId
        self.limit = limit
        self.rollover = rollover
    }

    var spendableMinor: Int { Money.saturatedAdd(limit.amountMinor, carriedMinor) }

    func edited(categoryId: UUID, limit: Money, rollsOver: Bool, monthStart: Date) -> Budget {
        var copy = self
        copy.categoryId = categoryId
        copy.limit = limit
        copy.carriedMinor = 0
        guard rollsOver else {
            copy.rollover = nil
            return copy
        }
        if rollover == nil || categoryId != self.categoryId || limit.currency != self.limit.currency {
            copy.rollover = Rollover(since: monthStart)
        } else if limit != self.limit {
            copy.rollover = Rollover(since: monthStart, baseMinor: carriedMinor)
        }
        return copy
    }
}

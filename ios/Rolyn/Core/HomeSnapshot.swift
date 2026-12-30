import Foundation

struct HomeSnapshot: Codable, Sendable {
    var workspaceId: UUID?
    var accountId: UUID?
    var balanceText: String
    var chartValues: [Int]
    var chartStartDay: Date
    var updatedAt: Date
    var freeToSpend: FreeToSpendCard?
}

enum HomeSnapshotCache {
    private static let key = "homeSnapshot.v1"

    static func load() -> HomeSnapshot? {
        SecureStorage.getEncrypted(HomeSnapshot.self, forKey: key)
    }

    static func save(_ snapshot: HomeSnapshot) {
        SecureStorage.setEncrypted(snapshot, forKey: key)
    }

    static func clear() {
        SecureStorage.remove(forKey: key)
        WidgetSnapshotStore.clear()
    }
}

import Foundation

struct Workspace: Identifiable, Hashable, Sendable {
    let id: UUID
    var name: String
    var icon: String
    var colorHex: UInt32
    var sortOrder: Int

    static let defaultId = UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!
    static let defaultName = "Personal"

    init(
        id: UUID,
        name: String,
        icon: String = "person.fill",
        colorHex: UInt32 = 0x2FA84C,
        sortOrder: Int = 0
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.colorHex = colorHex
        self.sortOrder = sortOrder
    }

    static func draft(after existing: [Workspace]) -> Workspace {
        Workspace(
            id: UUID(),
            name: "",
            icon: CatalogPresets.workspaceIcons.first ?? "person.fill",
            colorHex: CatalogPresets.colors.first ?? 0x2FA84C,
            sortOrder: (existing.map(\.sortOrder).max() ?? -1) + 1
        )
    }
}

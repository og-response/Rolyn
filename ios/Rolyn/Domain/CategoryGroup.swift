import Foundation

struct CategoryGroup: Identifiable, Hashable, Sendable {
    let id: UUID
    var name: String
    var icon: String
    var colorHex: UInt32

    static func all(in categories: [Category]) -> [CategoryGroup] {
        let members = categories
            .filter { $0.parentId == nil && $0.group != nil }
            .sorted { $0.id.uuidString < $1.id.uuidString }
        return Dictionary(keepingFirst: members.compactMap(\.group).map { ($0.id, $0) }).values
            .sorted {
                let order = $0.name.localizedCaseInsensitiveCompare($1.name)
                return order == .orderedSame ? $0.id.uuidString < $1.id.uuidString : order == .orderedAscending
            }
    }
}

struct BudgetTarget: Identifiable, Hashable, Sendable {
    let id: UUID
    var name: String
    var icon: String
    var colorHex: UInt32
    var imageData: Data?
    var isGroup = false

    init(_ category: Category) {
        id = category.id
        name = category.name
        icon = category.icon
        colorHex = category.colorHex
        imageData = category.imageData
    }

    init(_ group: CategoryGroup) {
        id = group.id
        name = group.name
        icon = group.icon
        colorHex = group.colorHex
        isGroup = true
    }

    static func index(_ categories: [Category]) -> [UUID: BudgetTarget] {
        Dictionary(keepingFirst: (categories.map(BudgetTarget.init) + CategoryGroup.all(in: categories).map(BudgetTarget.init)).map { ($0.id, $0) })
    }

    static func choices(in categories: [Category], taken: Set<UUID>) -> [BudgetTarget] {
        let single = categories
            .filter { !$0.isSystem && ($0.kind == .expense || $0.kind == .both) }
            .map(BudgetTarget.init)
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let spending = Set(categories.filter { $0.kind != .income }.compactMap { $0.parentId == nil ? $0.group?.id : nil })
        let groups = CategoryGroup.all(in: categories).filter { spending.contains($0.id) }.map(BudgetTarget.init)
        return (groups + single).filter { !taken.contains($0.id) }
    }
}

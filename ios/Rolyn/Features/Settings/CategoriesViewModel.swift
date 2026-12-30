import Foundation
import Observation

@MainActor
@Observable
final class CategoriesViewModel {

    struct Row: Identifiable, Hashable {
        let id: UUID
        var name: String
        var icon: String
        var colorHex: UInt32
        var parentId: UUID?
        var isSystem: Bool
        var kind: CategoryKind
        var imageData: Data?
    }

    struct Group: Identifiable, Hashable {
        var id: UUID { parent.id }
        var parent: Row
        var children: [Row]
    }

    struct Folder: Identifiable, Hashable {
        var id: UUID { group.id }
        var group: CategoryGroup
        var categories: [Group]
    }

    private(set) var rows: [Row] = []
    private(set) var isLoaded = false

    private(set) var editingGroup: CategoryGroup?
    var showGroupForm = false

    var editing: Category?
    var showForm = false
    var pendingDelete: (category: Category, affected: Int)?
    var showDeleteConfirmation = false
    var errorMessage: String?
    var searchText = ""
    var selectedKind: CategoryKind = .expense
    var expandedParentIds: Set<UUID> = []

    // "Add existing" multi-select: pick current top-level categories to nest.
    var showMoveSheet = false
    private(set) var moveTargetParent: Category?
    var moveSelection: Set<UUID> = []

    private var categories: [Category] = []
    private var groupIds: [UUID: UUID] = [:]
    private var workspaceId: UUID?
    /// The parent a new child is being created under, so `makeDraft` nests it.
    private var pendingParent: Category?
    private let deps: AppDependencies

    init(deps: AppDependencies) {
        self.deps = deps
    }

    var availableTemplates: [CatalogPresets.CategoryTemplate] {
        CatalogPresets.categoryTemplates.filter { template in
            !categories.contains { category in
                category.name.caseInsensitiveCompare(template.name) == .orderedSame
                    && category.kind == template.kind
            }
        }
    }

    var possibleParents: [Category] {
        if let editing, categories.contains(where: { $0.parentId == editing.id }) { return [] }
        let requiredKind = editing?.kind ?? selectedKind
        return categories
            .filter {
                !$0.isSystem && $0.parentId == nil && $0.id != editing?.id
                    && kindsAreCompatible(parent: $0.kind, child: requiredKind)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Parent rows with their children. Search keeps a matching Parent visible when only its child matched.
    var visibleGroups: [Group] {
        let query = normalizedSearch
        let childRows = Dictionary(grouping: rows.filter { $0.parentId != nil }, by: \Row.parentId)

        return rows
            .filter { $0.parentId == nil && matchesSelectedKind($0.kind) }
            .compactMap { parent -> Group? in
                let allChildren = (childRows[parent.id] ?? [])
                    .filter { matchesSelectedKind($0.kind) }
                    .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
                guard query.isEmpty
                        || parent.name.lowercased().contains(query)
                        || allChildren.contains(where: { $0.name.lowercased().contains(query) })
                else { return nil }

                let children = query.isEmpty
                    ? allChildren
                    : allChildren.filter {
                        parent.name.lowercased().contains(query) || $0.name.lowercased().contains(query)
                    }
                return Group(parent: parent, children: children)
            }
            .sorted { lhs, rhs in
                if lhs.parent.isSystem != rhs.parent.isSystem { return !lhs.parent.isSystem }
                return lhs.parent.name.localizedCaseInsensitiveCompare(rhs.parent.name) == .orderedAscending
            }
    }

    var folders: [Folder] {
        let byGroup = Dictionary(grouping: visibleGroups) { groupIds[$0.id] }
        return CategoryGroup.all(in: categories).compactMap { group in
            byGroup[group.id].map { Folder(group: group, categories: $0) }
        }
    }

    var ungrouped: [Group] {
        visibleGroups.filter { groupIds[$0.id] == nil }
    }

    var groupCandidates: [Category] {
        categories
            .filter { !$0.isSystem && $0.parentId == nil && matchesSelectedKind($0.kind) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var editingGroupMembers: Set<UUID> {
        guard let editingGroup else { return [] }
        return Set(categories.filter { $0.parentId == nil && $0.group?.id == editingGroup.id }.map(\.id))
    }

    func startCreateGroup() {
        editingGroup = nil
        showGroupForm = true
    }

    func startEditGroup(_ group: CategoryGroup) {
        editingGroup = group
        showGroupForm = true
    }

    func saveGroup(_ group: CategoryGroup, members: Set<UUID>) async {
        guard let workspaceId else { return }
        do {
            try await deps.categories.saveGroup(group, members: members, workspaceId: workspaceId)
            deps.noteDataChanged()
            await load()
        } catch {
            errorMessage = "Couldn't save the group"
        }
    }

    var hasSearch: Bool { !normalizedSearch.isEmpty }

    func isExpanded(_ id: UUID) -> Bool {
        hasSearch || expandedParentIds.contains(id)
    }

    func toggleExpanded(_ id: UUID) {
        guard !hasSearch else { return }
        if expandedParentIds.contains(id) {
            expandedParentIds.remove(id)
        } else {
            expandedParentIds.insert(id)
        }
    }

    func load() async {
        do {
            let scope = try await deps.activeScope()
            workspaceId = scope.workspace.id
            let all = try await deps.categories.all(workspaceId: scope.workspace.id)
            categories = all
            groupIds = Dictionary(keepingFirst: all.compactMap { category in category.group.map { (category.id, $0.id) } })
            rows = all.map {
                Row(id: $0.id, name: $0.name, icon: $0.icon, colorHex: $0.colorHex,
                    parentId: $0.parentId, isSystem: $0.isSystem,
                    kind: $0.kind, imageData: $0.imageData)
            }
            isLoaded = true
        } catch {
            errorMessage = "Couldn't load categories"
        }
    }

    func startCreate() {
        pendingParent = nil
        editing = nil
        showForm = true
    }

    /// Opens the form to add a subcategory under a specific parent, with its
    /// parent (and matching kind) pre-filled.
    func startCreateChild(under parentId: UUID) {
        guard let parent = categories.first(where: {
            $0.id == parentId && !$0.isSystem && $0.parentId == nil
        }) else { return }
        pendingParent = parent
        editing = nil
        showForm = true
    }

    func startEdit(id: UUID) {
        guard let category = categories.first(where: { $0.id == id }), !category.isSystem else { return }
        pendingParent = nil
        editing = category
        showForm = true
    }

    func save(_ category: Category) async {
        do {
            try await deps.categories.save(category)
            deps.invalidateTransactionEntryData()
            await load()
        } catch StoreError.categoryDepth {
            errorMessage = "Use only two levels: a category and its subcategories. A category with subcategories cannot have a parent."
        } catch {
            errorMessage = "Couldn't save category"
        }
    }

    func startAddExisting(to parentId: UUID) {
        guard let parent = categories.first(where: {
            $0.id == parentId && !$0.isSystem && $0.parentId == nil
        }) else { return }
        moveTargetParent = parent
        moveSelection = []
        showMoveSheet = true
    }

    /// Top-level categories without their own subcategories (to keep two levels)
    /// that can be nested under the current target parent.
    var nestCandidates: [Category] {
        guard let parent = moveTargetParent else { return [] }
        let parentsWithChildren = Set(categories.compactMap(\.parentId))
        return categories
            .filter {
                !$0.isSystem
                    && $0.parentId == nil
                    && $0.id != parent.id
                    && !parentsWithChildren.contains($0.id)
                    && kindsAreCompatible(parent: parent.kind, child: $0.kind)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func toggleMoveSelection(_ id: UUID) {
        if moveSelection.contains(id) {
            moveSelection.remove(id)
        } else {
            moveSelection.insert(id)
        }
    }

    func confirmMove() async {
        guard let parent = moveTargetParent, !moveSelection.isEmpty else {
            showMoveSheet = false
            return
        }
        let ids = moveSelection.intersection(Set(nestCandidates.map(\.id)))
        showMoveSheet = false
        do {
            for id in ids {
                guard var category = categories.first(where: { $0.id == id }) else { continue }
                category.parentId = parent.id
                try await deps.categories.save(category)
            }
            expandedParentIds.insert(parent.id)
            deps.invalidateTransactionEntryData()
            await load()
        } catch {
            errorMessage = "Couldn't move categories"
        }
        moveSelection = []
        moveTargetParent = nil
    }

    /// Delete triggered from the edit form. The form runs its own confirmation,
    /// so this deletes directly — no cross-sheet alert that can drop on dismiss.
    func deleteEditing() async {
        guard let category = editing, !category.isSystem else { return }
        showForm = false
        do {
            try await deps.categories.deleteCategory(id: category.id)
            deps.invalidateTransactionEntryData()
            expandedParentIds.remove(category.id)
            editing = nil
            await load()
        } catch StoreError.systemCategory {
            errorMessage = "This category can't be removed"
        } catch {
            errorMessage = "Couldn't delete category"
        }
    }

    func requestDelete(id: UUID) async {
        guard let category = categories.first(where: { $0.id == id }) else { return }
        guard !category.isSystem else {
            errorMessage = "This category can't be removed"
            return
        }
        let affected: Int
        do {
            affected = try await deps.categories.transactionCount(categoryId: id)
        } catch {
            errorMessage = "Couldn't check this category's operations. Please try again."
            return
        }
        pendingDelete = (category, affected)
        showDeleteConfirmation = true
    }

    func cancelDelete() {
        showDeleteConfirmation = false
        pendingDelete = nil
    }

    func confirmDelete() async {
        guard let target = pendingDelete?.category else { return }
        showDeleteConfirmation = false
        do {
            try await deps.categories.deleteCategory(id: target.id)
            deps.invalidateTransactionEntryData()
            pendingDelete = nil
            expandedParentIds.remove(target.id)
            await load()
        } catch StoreError.systemCategory {
            pendingDelete = nil
            errorMessage = "This category can't be removed"
        } catch {
            pendingDelete = nil
            errorMessage = "Couldn't delete category"
        }
    }

    func makeDraft() -> Category {
        Category(
            id: UUID(), workspaceId: workspaceId,
            name: "",
            icon: CatalogPresets.categoryIcons.first ?? "tag.fill",
            colorHex: CatalogPresets.colors.first ?? 0xFFC432,
            parentId: pendingParent?.id,
            isSystem: false,
            kind: pendingParent.map { $0.kind == .both ? selectedKind : $0.kind } ?? selectedKind
        )
    }

    // MARK: - Helpers

    private var normalizedSearch: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func matchesSelectedKind(_ kind: CategoryKind) -> Bool {
        kind == .both || kind == selectedKind
    }

    private func kindsAreCompatible(parent: CategoryKind, child: CategoryKind) -> Bool {
        parent == .both || parent == child
    }

}

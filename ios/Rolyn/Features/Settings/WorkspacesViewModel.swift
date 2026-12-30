import Foundation
import Observation

@MainActor
@Observable
final class WorkspacesViewModel {

    struct Row: Identifiable, Hashable {
        let id: UUID
        var name: String
        var icon: String
        var colorHex: UInt32
        var accountsText: String
        var isSelected: Bool
    }

    struct SharingPresentation: Equatable {
        var role: String
        var status: String?
        var isShared: Bool
        var action: String
    }

    private(set) var rows: [Row] = []
    private(set) var isLoaded = false

    var editing: Workspace?
    var showForm = false
    var pendingDelete: (workspace: Workspace, accounts: Int, transactions: Int)?
    var showDeleteConfirmation = false
    var errorMessage: String?

    private var workspaces: [Workspace] = []
    private var formDraft: Workspace?
    private let deps: AppDependencies
    private let settings: AppSettings

    init(deps: AppDependencies, settings injectedSettings: AppSettings? = nil) {
        self.deps = deps
        self.settings = injectedSettings ?? .shared
    }

    var canDelete: Bool { workspaces.count > 1 }

    var deleteMessage: String {
        guard let pendingDelete else { return "" }
        let accounts = "\(pendingDelete.accounts) account\(pendingDelete.accounts == 1 ? "" : "s")"
        let operations = pendingDelete.transactions == 0
            ? ""
            : " and \(pendingDelete.transactions) operation\(pendingDelete.transactions == 1 ? "" : "s")"
        return "“\(pendingDelete.workspace.name)” with its \(accounts)\(operations) "
            + "will be permanently deleted. Budgets and its own categories go with it."
    }

    func load() async {
        do {
            try await reload()
        } catch {
            errorMessage = "Couldn't load workspaces. \(String(describing: error))"
        }
    }

    private func reload() async throws {
        try await deps.bootstrap()
        let all = try await deps.workspaces.all()
        let accounts = try await deps.accounts.all()
        let selectedId = try await deps.activeScope(settings: settings).workspace.id
        workspaces = all
        rows = all.map { workspace in
            let count = accounts.count { $0.workspaceId == workspace.id }
            return Row(
                id: workspace.id, name: workspace.name, icon: workspace.icon,
                colorHex: workspace.colorHex,
                accountsText: "\(count) account\(count == 1 ? "" : "s")",
                isSelected: workspace.id == selectedId
            )
        }
        isLoaded = true
        errorMessage = nil
    }

    func refreshCollaboration() async {
        guard let service = deps.sharing else { return }
        for descriptor in service.descriptors where descriptor.ready && !descriptor.revoked {
            await service.refreshCollaboration(workspaceID: descriptor.id)
        }
    }

    func workspaceName(for id: UUID) -> String {
        if let workspace = workspaces.first(where: { $0.id == id }) { return workspace.name }
        guard let service = deps.sharing,
              let descriptor = service.descriptors.first(where: { $0.id == id || $0.sourceID == id })
        else { return "Shared workspace" }
        return service.collaboration[descriptor.id]?.workspaceName
            ?? workspaces.first(where: { $0.id == descriptor.sourceID })?.name
            ?? "Shared workspace"
    }

    func sharingPresentation(for id: UUID) -> SharingPresentation {
        let descriptor = deps.sharing?.descriptors.first { $0.id == id || $0.sourceID == id }
        return Self.sharingPresentation(descriptor: descriptor,
            collaboration: descriptor.flatMap { deps.sharing?.collaboration[$0.id] })
    }

    static func sharingPresentation(descriptor: SharedWorkspaceDescriptor?,
                                    collaboration: WorkspaceCollaboration?) -> SharingPresentation {
        guard let descriptor else {
            return SharingPresentation(role: "Personal", status: nil, isShared: false, action: "Share workspace")
        }
        if descriptor.revoked {
            return SharingPresentation(role: "Access removed", status: "Recovery available", isShared: false,
                                       action: "Recovery")
        }
        guard descriptor.ready else {
            return SharingPresentation(role: "Sharing setup", status: "Finish setup to invite someone", isShared: true,
                                       action: "Continue sharing")
        }
        let role = descriptor.isOwner ? "Shared · Owner" : "Shared · Member"
        guard let collaboration else {
            return SharingPresentation(role: role, status: "Participants not loaded", isShared: true,
                                       action: "Shared access")
        }
        let accepted = collaboration.acceptedMembers
        let pending = collaboration.pendingMembers
        let status: String
        if accepted == 0 {
            status = pending == 0 ? "No one invited yet" : "\(pending) invitation\(pending == 1 ? "" : "s") pending"
        } else {
            let members = "\(accepted + 1) people"
            status = pending == 0 ? members : "\(members) · \(pending) pending"
        }
        return SharingPresentation(role: role, status: status, isShared: true,
                                   action: descriptor.isOwner ? "Invite & manage" : "View participants")
    }

    var showsPaywall = false

    @discardableResult
    func startCreate() -> Bool {
        guard FreeTier.isPro() || workspaces.count < FreeTier.workspaces else {
            showsPaywall = true
            return false
        }
        editing = nil
        formDraft = .draft(after: workspaces)
        showForm = true
        return true
    }

    func startEdit(id: UUID) {
        guard let workspace = workspaces.first(where: { $0.id == id }) else { return }
        editing = workspace
        formDraft = nil
        showForm = true
    }

    func select(id: UUID) async {
        guard workspaces.contains(where: { $0.id == id }), settings.selectedWorkspaceId != id else {
            return
        }
        settings.selectedWorkspaceId = id
        settings.selectedAccountId = nil
        deps.invalidateTransactionEntryData()
        HomeSnapshotCache.clear()
        await load()
    }

    func save(_ workspace: Workspace) async throws {
        let isNew = !workspaces.contains { $0.id == workspace.id }
        try await deps.workspaces.save(workspace)
        if isNew {
            settings.selectedWorkspaceId = workspace.id
            settings.selectedAccountId = nil
            deps.invalidateTransactionEntryData()
            HomeSnapshotCache.clear()
        }
        try await reload()
    }

    func requestDelete(id: UUID) async {
        guard let workspace = workspaces.first(where: { $0.id == id }) else { return }
        // Abort rather than under-count: a failed query would otherwise present
        // a reassuringly small total for a destructive, cascading delete.
        do {
            let accounts = try await deps.accounts.all(workspaceId: id)
            var transactions = 0
            for account in accounts {
                transactions += try await deps.accounts.transactionCount(accountId: account.id)
            }
            pendingDelete = (workspace, accounts.count, transactions)
            showDeleteConfirmation = true
        } catch {
            errorMessage = "Couldn't check this workspace's contents. Please try again."
        }
    }

    func cancelDelete() {
        showDeleteConfirmation = false
        pendingDelete = nil
    }

    func confirmDelete() async {
        guard let target = pendingDelete?.workspace else { return }
        showDeleteConfirmation = false
        pendingDelete = nil
        do {
            try await deps.workspaces.deleteWorkspace(id: target.id)
            if settings.selectedWorkspaceId == target.id {
                settings.selectedWorkspaceId = nil
                settings.selectedAccountId = nil
                deps.invalidateTransactionEntryData()
                HomeSnapshotCache.clear()
            }
            await load()
        } catch StoreError.lastWorkspace {
            errorMessage = "The last workspace can't be removed"
        } catch {
            errorMessage = "Couldn't delete workspace"
        }
    }

    func makeDraft() -> Workspace { formDraft ?? .draft(after: workspaces) }
}

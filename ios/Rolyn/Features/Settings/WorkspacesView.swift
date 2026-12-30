import SwiftUI

struct WorkspacesView: View {
    @State private var viewModel: WorkspacesViewModel
    @State private var openSwipeRow: UUID?
    @State private var sharingWorkspaceID: UUID?
    @State private var choosesWorkspaceToShare = false
    @State private var sharesAfterSave = false
    @State private var pendingSharingID: UUID?
    private let deps: AppDependencies
    @Environment(\.dismiss) private var dismiss
    private let showsDoneButton: Bool

    init(deps: AppDependencies, showsDoneButton: Bool = false) {
        self.deps = deps
        self.showsDoneButton = showsDoneButton
        _viewModel = State(initialValue: WorkspacesViewModel(deps: deps))
    }

    var body: some View {
        ZStack {
            AuraBackground()
            ScrollView {
                VStack(spacing: 10) {
                    if canOfferSharing { sharingIntroduction }
                    if !viewModel.isLoaded { ProgressView("Loading workspaces…").padding() }
                    ForEach(viewModel.rows) { row in
                        if viewModel.canDelete && !isShared(row.id) {
                            SwipeToDeleteRow(
                                rowID: row.id,
                                openRow: $openSwipeRow,
                                onDelete: {
                                    await viewModel.requestDelete(id: row.id)
                                    return false
                                }
                            ) {
                                workspaceRow(row)
                            }
                        } else {
                            workspaceRow(row)
                        }
                    }
                    if let service = deps.sharing {
                        ForEach(service.descriptors.filter { !$0.ready || $0.revoked }) { descriptor in
                            let id = descriptor.sourceID ?? descriptor.id
                            Button {
                                sharingWorkspaceID = id
                            } label: {
                                Label("\(viewModel.workspaceName(for: id)): \(descriptor.revoked ? "Recovery" : "Continue sharing")",
                                      systemImage: descriptor.revoked ? "arrow.counterclockwise" : "person.2")
                                    .font(DS.Font.system(size: 14, weight: .semibold))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(16)
                                    .dsSurfaceCard(cornerRadius: DS.Radius.card)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    addButton
                }
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.top, 12)
            }
            .scrollIndicators(.hidden)
        }
        .navigationTitle("Workspaces")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsDoneButton {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .tint(DS.Colors.accent)
                }
            }
        }
        .task {
            await viewModel.load()
            await viewModel.refreshCollaboration()
        }
        .onChange(of: deps.dataRevision) { _, _ in Task { await viewModel.load() } }
        .sheet(isPresented: Binding(
            get: { viewModel.showsPaywall },
            set: { viewModel.showsPaywall = $0 }
        )) { ProPaywallView() }
        .sheet(isPresented: Binding(get: { sharingWorkspaceID != nil }, set: { if !$0 { sharingWorkspaceID = nil } })) {
            if let id = sharingWorkspaceID, let service = deps.sharing {
                NavigationStack {
                    WorkspaceSharingView(service: service, workspaceID: id,
                                         workspaceName: viewModel.workspaceName(for: id)).sheetCloseButton()
                }
            }
        }
        .sheet(isPresented: Binding(
            get: { viewModel.showForm },
            set: { viewModel.showForm = $0 }
        ), onDismiss: {
            sharesAfterSave = false
            if let id = pendingSharingID {
                pendingSharingID = nil
                sharingWorkspaceID = id
            }
        }) {
            WorkspaceFormView(
                workspace: viewModel.editing,
                draft: viewModel.makeDraft()
            ) { workspace in
                try await viewModel.save(workspace)
                if sharesAfterSave { pendingSharingID = workspace.id }
            }
        }
        .confirmationDialog("Choose a workspace to share", isPresented: $choosesWorkspaceToShare,
                            titleVisibility: .visible) {
            ForEach(viewModel.rows.filter { canShare($0.id) }) { row in
                Button(row.name) { sharingWorkspaceID = row.id }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog(
            "Delete workspace?",
            isPresented: Binding(
                get: { viewModel.showDeleteConfirmation },
                set: { viewModel.showDeleteConfirmation = $0 }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) { Task { await viewModel.confirmDelete() } }
            Button("Cancel", role: .cancel) { viewModel.cancelDelete() }
        } message: {
            Text(viewModel.deleteMessage)
        }
        .alert(
            "Something went wrong",
            isPresented: Binding(
                get: { viewModel.errorMessage != nil },
                set: { if !$0 { viewModel.errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { viewModel.errorMessage = nil }
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
    }

    private func workspaceRow(_ row: WorkspacesViewModel.Row) -> some View {
        let sharing = viewModel.sharingPresentation(for: row.id)
        return VStack(spacing: 0) {
            Button {
                Task {
                    await viewModel.select(id: row.id)
                    if showsDoneButton { dismiss() }
                }
            } label: {
                HStack(spacing: 14) {
                    CategoryAvatar(imageData: nil, icon: row.icon, colorHex: row.colorHex,
                                   size: 44)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.name)
                            .font(DS.Font.system(size: 16.5, weight: .semibold))
                            .foregroundStyle(DS.Colors.textPrimary)
                            .lineLimit(1)
                        Text("\(sharing.role) · \(row.accountsText)")
                            .font(DS.Font.system(size: 13))
                            .foregroundStyle(DS.Colors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let status = sharing.status {
                            Text(status)
                                .font(DS.Font.system(size: 12.5))
                                .foregroundStyle(DS.Colors.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 4)
                    if row.isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(DS.Font.system(size: 21, weight: .semibold))
                            .foregroundStyle(DS.Colors.accent)
                    } else {
                        Text("Open")
                            .font(DS.Font.system(size: 13, weight: .semibold))
                            .foregroundStyle(DS.Colors.accent)
                    }
                }
                    .padding(16)
                    .frame(maxWidth: .infinity, minHeight: 78, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(row.isSelected ? "Current workspace: \(row.name)" : "Open \(row.name)")
            .accessibilityValue("\(sharing.role), \(row.accountsText)\(sharing.status.map { ", \($0)" } ?? "")")
            DS.Colors.separator.frame(height: 1).padding(.horizontal, 16)
            HStack(spacing: 16) {
                Button { startEdit(id: row.id) } label: { Label("Edit", systemImage: "pencil") }
                Spacer()
                if canShare(row.id) {
                    Button { sharingWorkspaceID = row.id } label: {
                        Label(sharing.action, systemImage: "person.2")
                    }
                    .accessibilityLabel("\(sharing.action): \(row.name)")
                }
            }
            .font(DS.Font.system(size: 13.5, weight: .semibold))
            .foregroundStyle(DS.Colors.accent)
            .buttonStyle(.plain)
            .frame(minHeight: 44)
            .padding(.horizontal, 16)
        }
        .dsSurfaceCard(cornerRadius: DS.Radius.card)
        .accessibilityElement(children: .contain)
        .contextMenu {
            Button("Edit") { startEdit(id: row.id) }
            if canShare(row.id) { Button(sharing.action, systemImage: "person.2") { sharingWorkspaceID = row.id } }
            if !row.isSelected {
                Button("Switch to this workspace") { Task { await viewModel.select(id: row.id) } }
            }
            if viewModel.canDelete && !isShared(row.id) {
                Button("Delete", role: .destructive) {
                    Task { await viewModel.requestDelete(id: row.id) }
                }
            }
        }
    }

    private func isShared(_ id: UUID) -> Bool {
        viewModel.sharingPresentation(for: id).isShared
    }

    private func canShare(_ id: UUID) -> Bool {
        deps.sharing != nil && (WorkspaceSharingService.isEnabled || deps.sharing?.descriptors.contains { $0.id == id || $0.sourceID == id } == true)
    }

    private var canOfferSharing: Bool {
        deps.sharing != nil && WorkspaceSharingService.isEnabled
    }

    private func startEdit(id: UUID) {
        sharesAfterSave = false
        viewModel.startEdit(id: id)
    }

    private var sharingIntroduction: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Shared workspaces", systemImage: "person.2.fill")
                .font(DS.Font.system(size: 17, weight: .semibold))
                .foregroundStyle(DS.Colors.textPrimary)
            Text("Track household, trip or business expenses together. Invite people to the same accounts and transactions. Everyone needs Rolyn and an iCloud account.")
                .font(DS.Font.system(size: 14))
                .foregroundStyle(DS.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Create shared workspace") {
                sharesAfterSave = viewModel.startCreate()
            }
            .buttonStyle(.dsPrimary)
            .disabled(!viewModel.isLoaded)
            Button("Share an existing workspace") { choosesWorkspaceToShare = true }
                .font(DS.Font.system(size: 14, weight: .semibold))
                .foregroundStyle(DS.Colors.accent)
                .frame(maxWidth: .infinity, minHeight: 44)
                .buttonStyle(.plain)
                .disabled(viewModel.rows.isEmpty)
        }
        .padding(16)
        .dsSurfaceCard(cornerRadius: DS.Radius.card)
        .padding(.bottom, 6)
    }

    private var addButton: some View {
        Button {
            sharesAfterSave = false
            viewModel.startCreate()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "plus")
                    .font(DS.Font.system(size: 16, weight: .bold))
                Text("Add workspace")
                    .font(DS.Font.system(size: 16.5, weight: .semibold))
            }
            .foregroundStyle(DS.Colors.accent)
            .frame(maxWidth: .infinity)
            .frame(height: DS.Size.primaryButton)
            .dsGlass(
                in: RoundedRectangle(cornerRadius: DS.Radius.pill, style: .continuous),
                interactive: true,
                tint: DS.Colors.leafSoft
            )
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.pill)
                    .strokeBorder(
                        DS.Colors.accent.opacity(0.45),
                        style: StrokeStyle(lineWidth: 1, dash: [6, 4])
                    )
            )
        }
        .buttonStyle(.plain)
        .disabled(!viewModel.isLoaded)
        .padding(.top, 4)
    }
}

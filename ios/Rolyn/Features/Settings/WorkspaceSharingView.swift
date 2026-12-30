import SwiftUI
import CloudKit
import UIKit
import UniformTypeIdentifiers

struct WorkspaceSharingView: View {
    let service: WorkspaceSharingService
    let workspaceID: UUID
    var workspaceName = "Shared workspace"
    @State private var inviteLink: InviteLink?
    @State private var errorMessage: String?
    @State private var confirmRemoval = false
    @State private var preparing = false
    @State private var recovery: SharingRecoveryDocument?
    @State private var showRecoveryExport = false
    @State private var archiveRecovery: ArchivedWorkspaceRecoverySummary?
    @State private var refreshingParticipants = false
    @State private var memberToRemove: WorkspaceMember?
    @Environment(\.dismiss) private var dismiss

    private var descriptor: SharedWorkspaceDescriptor? {
        service.descriptors.first { $0.id == workspaceID || $0.sourceID == workspaceID }
    }

    private var collaboration: WorkspaceCollaboration? {
        service.collaboration[descriptor?.id ?? workspaceID]
    }

    private var displayedName: String { collaboration?.workspaceName ?? workspaceName }

    private var sharingPresentation: WorkspacesViewModel.SharingPresentation {
        WorkspacesViewModel.sharingPresentation(descriptor: descriptor, collaboration: collaboration)
    }

    private static var invitesSupported: Bool {
        guard #available(iOS 26.0, *) else { return false }
        return true
    }

    private var canInvite: Bool { descriptor.map { !$0.ready || $0.isOwner } ?? true }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(displayedName)
                        .font(DS.Font.system(size: 23, weight: .semibold))
                        .foregroundStyle(DS.Colors.textPrimary)
                    Label(sharingPresentation.role, systemImage: sharingPresentation.isShared ? "person.2.fill" : "person.fill")
                        .font(DS.Font.system(size: 14, weight: .medium))
                        .foregroundStyle(DS.Colors.textSecondary)
                    if let status = sharingPresentation.status {
                        Text(status).font(DS.Font.system(size: 14)).foregroundStyle(DS.Colors.textSecondary)
                    }
                }
                .padding(.vertical, 4)
                Text("Everyone you invite can view, add, edit and delete accounts, expenses, categories and budgets in this workspace. Your other workspaces stay separate.")
                    .font(DS.Font.system(size: 14))
                    .foregroundStyle(DS.Colors.textSecondary)
                if descriptor == nil {
                    Text("Each person needs Rolyn and an iCloud account. Update Rolyn on your devices before sharing. You'll choose recipients in the next screen.")
                        .font(DS.Font.system(size: 14))
                        .foregroundStyle(DS.Colors.textSecondary)
                }
                if canInvite, !Self.invitesSupported {
                    Text(WorkspaceSharingError.inviteNeedsNewerSystem.localizedDescription)
                        .font(DS.Font.system(size: 14)).foregroundStyle(DS.Colors.textSecondary)
                } else if canInvite {
                    Button("Invite someone") {
                        preparing = true
                        Task {
                            defer { preparing = false }
                            do {
                                let id = descriptor?.ready == true ? descriptor!.id : descriptor?.sourceID ?? workspaceID
                                _ = try await service.share(workspaceID: id)
                                let sharedID = self.descriptor?.id ?? id
                                inviteLink = InviteLink(url: try await service.inviteLink(workspaceID: sharedID))
                            }
                            catch { errorMessage = error.localizedDescription }
                        }
                    }
                    .disabled(preparing || service.busy || descriptor?.revoked == true)
                    .accessibilityIdentifier("sharing.invite")
                    Text("Rolyn makes a one-time link. Send it in any messenger. The person who opens it first and signs in with iCloud joins this workspace.")
                        .font(DS.Font.system(size: 13)).foregroundStyle(DS.Colors.textSecondary)
                }
                if preparing { ProgressView("Preparing invitation…") }
            }
            .listRowBackground(DS.Colors.card)
            if let descriptor, descriptor.ready, !descriptor.revoked {
                Section("Participants") {
                    if let collaboration {
                        LabeledContent("People with access", value: "\(collaboration.acceptedMembers + 1)")
                        ForEach(collaboration.members) { member in
                            memberRow(member, canManage: descriptor.isOwner)
                        }
                        if collaboration.pendingMembers > 0 {
                            Text("An invitation gives access after the recipient accepts it.")
                                .font(DS.Font.system(size: 13)).foregroundStyle(DS.Colors.textSecondary)
                        } else if collaboration.acceptedMembers == 0 {
                            Text("Only you have access. Tap Invite someone to send a link.")
                                .font(DS.Font.system(size: 13)).foregroundStyle(DS.Colors.textSecondary)
                        }
                        Text(descriptor.isOwner ? "You own this workspace and can manage access." : "You are a member. The owner manages who has access.")
                            .font(DS.Font.system(size: 13)).foregroundStyle(DS.Colors.textSecondary)
                    } else {
                        Text("Participant details haven't loaded yet.")
                            .font(DS.Font.system(size: 14)).foregroundStyle(DS.Colors.textSecondary)
                    }
                    Button("Refresh participants") { Task { await refreshDetails() } }
                        .disabled(refreshingParticipants || preparing || service.busy)
                    if refreshingParticipants { ProgressView("Loading participants…") }
                }
                .listRowBackground(DS.Colors.card)
            }
            Section("Synchronization") {
                Text(service.sync.status)
                if let error = service.sync.errorMessage ?? service.errorMessage { Text(error).foregroundStyle(.secondary) }
                Button("Retry sync") {
                    Task {
                        await service.refresh()
                        await refreshDetails()
                    }
                }.disabled(preparing || service.busy)
                Text("Offline changes are saved on this device. iOS controls background delivery; opening Rolyn starts a sync.")
                    .font(DS.Font.system(size: 13)).foregroundStyle(DS.Colors.textSecondary)
            }
            .listRowBackground(DS.Colors.card)
            if let descriptor, descriptor.ready, !descriptor.revoked {
                Section {
                    Button(descriptor.isOwner ? "Delete shared workspace" : "Leave workspace", role: .destructive) { confirmRemoval = true }
                }
                .listRowBackground(DS.Colors.card)
            }
            if let descriptor, descriptor.sourceID != nil, descriptor.isOwner {
                Section("Recovery") {
                    if archiveRecovery?.hasChanges == true {
                        Text("Changes from another device were saved in the original personal workspace. Restore them as a separate personal copy.")
                            .font(DS.Font.system(size: 13)).foregroundStyle(DS.Colors.textSecondary)
                        Button("Restore latest original as a personal copy") {
                            preparing = true
                            Task {
                                defer { preparing = false }
                                do {
                                    _ = try await service.restoreLatestArchive(id: descriptor.id)
                                    dismiss()
                                } catch { errorMessage = error.localizedDescription }
                            }
                        }
                        .disabled(preparing || service.busy)
                    }
                    Button("Restore original as a personal copy") {
                        preparing = true
                        Task {
                            defer { preparing = false }
                            do { try await service.restoreOriginal(id: descriptor.id); dismiss() }
                            catch { errorMessage = error.localizedDescription }
                        }
                    }
                    .disabled(preparing || service.busy)
                    Text("Restores the snapshot from before sharing into a new personal workspace.")
                        .font(DS.Font.system(size: 13)).foregroundStyle(DS.Colors.textSecondary)
                }
                .listRowBackground(DS.Colors.card)
            }
            if let descriptor, descriptor.revoked {
                Section("Unsent changes") {
                    Button("Export recovery data") {
                        do { recovery = SharingRecoveryDocument(data: try service.recoveryData(id: descriptor.id)); showRecoveryExport = true }
                        catch { errorMessage = error.localizedDescription }
                    }
                }
                .listRowBackground(DS.Colors.card)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background { AuraBackground() }
        .tint(DS.Colors.accent)
        .listRowSeparatorTint(DS.Colors.separator)
        .fileExporter(isPresented: $showRecoveryExport, document: recovery, contentType: .json, defaultFilename: "Rolyn-recovery") { result in
            if case .failure(let error) = result { errorMessage = error.localizedDescription }
        }
        .navigationTitle("Shared access")
        .task(id: descriptor?.ready) { await refreshDetails() }
        .sheet(item: $inviteLink, onDismiss: {
            Task { await refreshDetails() }
        }) { item in
            InviteShareSheet(items: ["Join my budget “\(displayedName)” in Rolyn: \(item.url.absoluteString)"]) { inviteLink = nil }
                .presentationDetents([.medium, .large])
        }
        .confirmationDialog(descriptor?.isOwner == true ? "Delete this workspace for everyone?" : "Leave this workspace?", isPresented: $confirmRemoval, titleVisibility: .visible) {
            Button(descriptor?.isOwner == true ? "Delete for everyone" : "Leave", role: .destructive) {
                Task {
                    do {
                        if let descriptor { try await service.leaveOrDelete(id: descriptor.id) }
                        dismiss()
                    } catch { errorMessage = error.localizedDescription }
                }
            }
        }
        .confirmationDialog(memberToRemove.map { $0.isPending ? "Cancel the invitation for \($0.title)?" : "Remove \($0.title) from this workspace?" } ?? "",
                            isPresented: Binding(get: { memberToRemove != nil }, set: { if !$0 { memberToRemove = nil } }),
                            titleVisibility: .visible, presenting: memberToRemove) { member in
            Button(member.isPending ? "Cancel invitation" : "Remove access", role: .destructive) {
                Task {
                    do { try await service.removeMember(member.id, workspaceID: descriptor?.id ?? workspaceID) }
                    catch { errorMessage = error.localizedDescription }
                }
            }
        } message: { member in
            Text(member.isPending ? "The link they received stops working." : "They lose access to this workspace on all their devices.")
        }
        .alert("Shared access", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
    }

    private func memberRow(_ member: WorkspaceMember, canManage: Bool) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(member.title).font(DS.Font.system(size: 16)).foregroundStyle(DS.Colors.textPrimary)
                Text([member.detail, member.isPending ? "Invited · not joined yet" : "Joined"].compactMap { $0 }.joined(separator: " · "))
                    .font(DS.Font.system(size: 13)).foregroundStyle(DS.Colors.textSecondary)
            }
            Spacer(minLength: 8)
            if canManage {
                Button(member.isPending ? "Cancel" : "Remove", role: .destructive) { memberToRemove = member }
                    .buttonStyle(.borderless)
                    .disabled(service.busy)
                    .accessibilityIdentifier("sharing.member.remove")
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func refreshDetails() async {
        guard let descriptor else { return }
        if descriptor.ready, !descriptor.revoked, !refreshingParticipants {
            refreshingParticipants = true
            await service.refreshCollaboration(workspaceID: descriptor.id)
            refreshingParticipants = false
        }
        if descriptor.isOwner, descriptor.sourceID != nil {
            do { archiveRecovery = try await service.recoverySummary(id: descriptor.id) }
            catch { errorMessage = error.localizedDescription }
        }
    }
}

private struct InviteLink: Identifiable {
    let id = UUID()
    let url: URL
}

private struct InviteShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    let onDone: () -> Void
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in
            Task { @MainActor in onDone() }
        }
        return controller
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

private struct SharingRecoveryDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

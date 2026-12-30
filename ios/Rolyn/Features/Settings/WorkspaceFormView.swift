import SwiftUI

struct WorkspaceFormView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var icon: String
    @State private var colorHex: UInt32
    @State private var isSaving = false
    @State private var errorMessage: String?

    private let original: Workspace
    private let isNew: Bool
    private let onSave: (Workspace) async throws -> Void

    init(workspace: Workspace?, draft: Workspace, onSave: @escaping (Workspace) async throws -> Void) {
        let source = workspace ?? draft
        self.original = source
        self.isNew = workspace == nil
        self.onSave = onSave
        _name = State(initialValue: source.name)
        _icon = State(initialValue: source.icon)
        _colorHex = State(initialValue: source.colorHex)
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private var canSave: Bool { !trimmedName.isEmpty && !isSaving }

    var body: some View {
        NavigationStack {
            ZStack {
                AuraBackground()
                ScrollView {
                    VStack(spacing: 0) {
                        CategoryAvatar(
                            imageData: nil,
                            icon: icon,
                            colorHex: colorHex,
                            size: 76,
                            cornerRadius: DS.Radius.card
                        )
                        .padding(.top, 20)

                        nameField
                            .padding(.top, 24)

                        Text("Keep accounts, expenses and budgets together for your household, business or trip. You can invite people to this workspace after saving.")
                            .font(DS.Font.system(size: 14))
                            .foregroundStyle(DS.Colors.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.top, 12)

                        IconColorPicker(icon: $icon, colorHex: $colorHex, icons: CatalogPresets.workspaceIcons)
                            .padding(.top, 28)
                    }
                    .padding(.horizontal, DS.Spacing.margin)
                    .padding(.bottom, 32)
                }
                .scrollIndicators(.hidden)
                .disabled(isSaving)
            }
            .navigationTitle(isNew ? "New workspace" : "Edit workspace")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: {
                        toolbarGlyph("xmark", tint: DS.Colors.textPrimary)
                    }
                    .buttonStyle(.plain)
                    .disabled(isSaving)
                    .accessibilityLabel("Close")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { commit() } label: {
                        if isSaving { ProgressView() }
                        else {
                            toolbarGlyph("checkmark", tint: canSave ? DS.Colors.textPrimary : DS.Colors.textDisabled)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSave)
                    .accessibilityLabel("Save")
                }
            }
        }
        .interactiveDismissDisabled(isSaving)
        .alert("Couldn't save workspace", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
    }

    private var nameField: some View {
        TextField(
            "",
            text: $name,
            prompt: Text("Workspace name").foregroundStyle(DS.Colors.textSecondary)
        )
        .font(DS.Font.system(size: 17))
        .foregroundStyle(DS.Colors.textPrimary)
        .autocorrectionDisabled()
        .padding(.horizontal, 18)
        .frame(height: 46)
        .dsGlass(
            in: RoundedRectangle(cornerRadius: DS.Radius.pill, style: .continuous),
            interactive: true
        )
    }

    private func toolbarGlyph(_ systemName: String, tint: Color) -> some View {
        Image(systemName: systemName)
            .font(DS.Font.system(size: 16, weight: .semibold))
            .foregroundStyle(tint)
    }

    private func commit() {
        guard canSave else { return }
        let workspace = Workspace(
            id: original.id,
            name: trimmedName,
            icon: icon,
            colorHex: colorHex,
            sortOrder: original.sortOrder
        )
        isSaving = true
        Task {
            do {
                try await onSave(workspace)
                isSaving = false
                HapticsEngine.shared.saved()
                dismiss()
            } catch {
                isSaving = false
                errorMessage = (error as? WorkspaceSharingError)?.errorDescription
                    ?? "Your changes couldn't be saved. Try again; your entries are still here."
            }
        }
    }
}

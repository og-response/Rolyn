import SwiftUI

struct CategoryGroupFormView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var icon: String
    @State private var colorHex: UInt32
    @State private var members: Set<UUID>
    @State private var confirmsUngroup = false

    private let id: UUID
    private let isNew: Bool
    private let candidates: [Category]
    private let onSave: (CategoryGroup, Set<UUID>) -> Void

    init(
        group: CategoryGroup?, members: Set<UUID>, candidates: [Category],
        onSave: @escaping (CategoryGroup, Set<UUID>) -> Void
    ) {
        id = group?.id ?? UUID()
        isNew = group == nil
        self.candidates = candidates
        self.onSave = onSave
        _name = State(initialValue: group?.name ?? "")
        _icon = State(initialValue: group?.icon ?? CatalogPresets.groupIcons[0])
        _colorHex = State(initialValue: group?.colorHex ?? CatalogPresets.colors.first ?? 0xFFC432)
        _members = State(initialValue: members)
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool { !trimmedName.isEmpty && !members.isEmpty }

    var body: some View {
        NavigationStack {
            ZStack {
                AuraBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        HStack(spacing: 14) {
                            CategoryAvatar(imageData: nil, icon: icon, colorHex: colorHex, size: 52)
                            nameField
                        }
                        memberList
                        IconColorPicker(icon: $icon, colorHex: $colorHex, icons: CatalogPresets.groupIcons)
                        if !isNew {
                            Button { confirmsUngroup = true } label: {
                                Text("Ungroup")
                                    .font(DS.Font.system(size: 15, weight: .medium))
                                    .foregroundStyle(DS.Colors.spent)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: DS.Size.iconButton)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("group.ungroup")
                        }
                    }
                    .padding(.horizontal, DS.Spacing.margin)
                    .padding(.top, 16)
                    .padding(.bottom, 32)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle(isNew ? "New group" : "Edit group")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(!canSave)
                        .accessibilityIdentifier("group.save")
                }
            }
            .alert("Ungroup these categories?", isPresented: $confirmsUngroup) {
                Button("Ungroup", role: .destructive) { finish(members: []) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Your categories and operations stay. The group and its budget are removed.")
            }
        }
    }

    private var nameField: some View {
        TextField("", text: $name, prompt: Text("Group name").foregroundStyle(DS.Colors.textSecondary))
            .font(DS.Font.system(size: 17))
            .foregroundStyle(DS.Colors.textPrimary)
            .autocorrectionDisabled()
            .padding(.horizontal, 18)
            .frame(height: DS.Size.secondaryButton)
            .dsSurfaceCard(cornerRadius: DS.Radius.field)
            .accessibilityIdentifier("group.name")
    }

    private var memberList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Categories in this group")
                .font(DS.Font.system(size: 14))
                .foregroundStyle(DS.Colors.textSecondary)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(Array(candidates.enumerated()), id: \.element.id) { index, category in
                    if index > 0 { RowSeparator(leadingInset: 62) }
                    memberRow(category)
                }
            }
            .dsSurfaceCard(cornerRadius: DS.Radius.card)
        }
    }

    private func memberRow(_ category: Category) -> some View {
        let selected = members.contains(category.id)
        return Button {
            HapticsEngine.shared.keyTap()
            members.formSymmetricDifference([category.id])
        } label: {
            HStack(spacing: 12) {
                CategoryAvatar(imageData: category.imageData, icon: category.icon, colorHex: category.colorHex, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(category.name)
                        .font(DS.Font.system(size: 16, weight: .medium))
                        .foregroundStyle(DS.Colors.textPrimary)
                        .lineLimit(1)
                    if let other = category.group, other.id != id {
                        Text(selected ? "Moves from \(other.name)" : "In \(other.name)")
                            .font(DS.Font.system(size: 12.5))
                            .foregroundStyle(DS.Colors.textTertiary)
                    }
                }
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(DS.Font.system(size: 20, weight: .semibold))
                    .foregroundStyle(selected ? DS.Colors.accent : DS.Colors.textDisabled)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func save() {
        HapticsEngine.shared.saved()
        finish(members: members)
    }

    private func finish(members: Set<UUID>) {
        onSave(CategoryGroup(id: id, name: trimmedName, icon: icon, colorHex: colorHex), members)
        dismiss()
    }
}

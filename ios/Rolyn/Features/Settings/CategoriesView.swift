import SwiftUI

struct CategoriesView: View {
    @State private var viewModel: CategoriesViewModel
    private let deps: AppDependencies

    init(deps: AppDependencies) {
        self.deps = deps
        _viewModel = State(initialValue: CategoriesViewModel(deps: deps))
    }

    var body: some View {
        ZStack {
            AuraBackground()
            ScrollView {
                VStack(spacing: 14) {
                    searchField
                    kindPicker
                    VStack(spacing: 0) {
                        createRow("New category", icon: "plus") { viewModel.startCreate() }
                        if !viewModel.groupCandidates.isEmpty {
                            RowSeparator(leadingInset: 58)
                            createRow("New group", icon: "folder.badge.plus") { viewModel.startCreateGroup() }
                                .accessibilityIdentifier("categories.newGroup")
                        }
                    }
                    .dsSurfaceCard(cornerRadius: DS.Radius.card)

                    ForEach(viewModel.folders) { folder in
                        section(folder.categories) { folderHeader(folder.group) }
                    }
                    if !viewModel.ungrouped.isEmpty {
                        section(viewModel.ungrouped) {
                            sectionTitle(viewModel.folders.isEmpty ? "Your categories" : "Without a group")
                        }
                    }
                }
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.top, 12)
                .padding(.bottom, 28)
            }
            .scrollIndicators(.hidden)
        }
        .navigationTitle("Categories")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: deps.dataRevision) { await viewModel.load() }
        .sheet(isPresented: Binding(
            get: { viewModel.showForm },
            set: { viewModel.showForm = $0 }
        )) {
            CategoryFormView(
                category: viewModel.editing,
                draft: viewModel.makeDraft(),
                templates: viewModel.availableTemplates,
                parents: viewModel.possibleParents,
                logos: deps.logoProvider(),
                iconSuggester: deps.iconSuggester(),
                onDelete: (viewModel.editing.map { !$0.isSystem } ?? false)
                    ? { Task { await viewModel.deleteEditing() } }
                    : nil
            ) { category in
                Task { await viewModel.save(category) }
            }
        }
        .sheet(isPresented: Binding(
            get: { viewModel.showMoveSheet },
            set: { viewModel.showMoveSheet = $0 }
        )) {
            moveSheet
        }
        .sheet(isPresented: Binding(
            get: { viewModel.showGroupForm },
            set: { viewModel.showGroupForm = $0 }
        )) {
            CategoryGroupFormView(
                group: viewModel.editingGroup,
                members: viewModel.editingGroupMembers,
                candidates: viewModel.groupCandidates
            ) { group, members in
                Task { await viewModel.saveGroup(group, members: members) }
            }
        }
        .alert(
            "Delete category?",
            isPresented: Binding(
                get: { viewModel.showDeleteConfirmation },
                set: { viewModel.showDeleteConfirmation = $0 }
            )
        ) {
            Button("Delete", role: .destructive) { Task { await viewModel.confirmDelete() } }
            Button("Cancel", role: .cancel) { viewModel.cancelDelete() }
        } message: {
            if let pending = viewModel.pendingDelete {
                Text(deleteMessage(for: pending))
            }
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

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(DS.Font.system(size: 15, weight: .semibold))
                .foregroundStyle(DS.Colors.textTertiary)
            TextField("", text: Binding(
                get: { viewModel.searchText },
                set: { viewModel.searchText = $0 }
            ), prompt: Text("Search").foregroundStyle(DS.Colors.textSecondary))
                .font(DS.Font.system(size: 16))
                .foregroundStyle(DS.Colors.textPrimary)
        }
        .padding(.horizontal, 14)
        .frame(height: 42)
        .dsSurfaceCard(cornerRadius: DS.Radius.field)
    }

    private var kindPicker: some View {
        Picker("Category type", selection: Binding(
            get: { viewModel.selectedKind },
            set: { viewModel.selectedKind = $0 }
        )) {
            Text("Expense").tag(CategoryKind.expense)
            Text("Income").tag(CategoryKind.income)
        }
        .pickerStyle(.segmented)
    }

    private func createRow(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button {
            HapticsEngine.shared.keyTap()
            action()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(DS.Font.system(size: 16, weight: .bold))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .frame(width: 34, height: 34)
                    .dsGlass(in: Circle(), interactive: false)
                Text(title)
                    .font(DS.Font.system(size: 16.5, weight: .medium))
                    .foregroundStyle(DS.Colors.textPrimary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(DS.Font.system(size: 12, weight: .semibold))
                    .foregroundStyle(DS.Colors.textDisabled)
            }
            .padding(.horizontal, 12)
            .frame(height: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(DS.Font.system(size: 13, weight: .semibold))
            .foregroundStyle(DS.Colors.textSecondary)
            .padding(.horizontal, 6)
            .accessibilityAddTraits(.isHeader)
    }

    private func folderHeader(_ group: CategoryGroup) -> some View {
        Button {
            HapticsEngine.shared.keyTap()
            viewModel.startEditGroup(group)
        } label: {
            HStack(spacing: 8) {
                CategoryAvatar(imageData: nil, icon: group.icon, colorHex: group.colorHex, size: 26)
                Text(group.name)
                    .font(DS.Font.system(size: 16, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .lineLimit(1)
                Spacer()
                Text("Edit")
                    .font(DS.Font.system(size: 14, weight: .medium))
                    .foregroundStyle(DS.Colors.accent)
            }
            .padding(.horizontal, 6)
            .frame(minHeight: DS.Size.iconButton)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Edit group") { viewModel.startEditGroup(group) }
            Button("Ungroup") { Task { await viewModel.saveGroup(group, members: []) } }
        }
        .accessibilityLabel("\(group.name) group")
        .accessibilityHint("Edits the group")
    }

    private func section<Header: View>(
        _ groups: [CategoriesViewModel.Group], @ViewBuilder header: () -> Header
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            header()

            VStack(spacing: 0) {
                ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                    if index > 0 {
                        DS.Colors.separator
                            .frame(height: 1)
                            .padding(.leading, 58)
                    }
                    categoryGroup(group)
                }
            }
            .dsSurfaceCard(cornerRadius: DS.Radius.card)
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.card))
        }
    }

    private func categoryGroup(_ group: CategoriesViewModel.Group) -> some View {
        let expanded = viewModel.isExpanded(group.id)
        return VStack(spacing: 0) {
            parentRow(group, expanded: expanded)

            if expanded {
                ForEach(group.children) { child in
                    DS.Colors.separator
                        .frame(height: 1)
                        .padding(.leading, 58)
                    childRow(child)
                }
                if !group.parent.isSystem {
                    DS.Colors.separator
                        .frame(height: 1)
                        .padding(.leading, 58)
                    addExistingRow(parentId: group.parent.id)
                    DS.Colors.separator
                        .frame(height: 1)
                        .padding(.leading, 58)
                    addSubcategoryRow(parentId: group.parent.id)
                }
            }
        }
        .animation(DS.Motion.snappy, value: expanded)
    }

    private func addExistingRow(parentId: UUID) -> some View {
        addActionRow(
            icon: "checklist",
            title: "Add existing",
            parentId: parentId
        ) {
            viewModel.startAddExisting(to: parentId)
        }
    }

    private func addSubcategoryRow(parentId: UUID) -> some View {
        addActionRow(
            icon: "plus",
            title: "New subcategory",
            parentId: parentId
        ) {
            viewModel.startCreateChild(under: parentId)
        }
    }

    private func addActionRow(
        icon: String,
        title: String,
        parentId: UUID,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            HapticsEngine.shared.keyTap()
            action()
        } label: {
            HStack(spacing: 12) {
                Color.clear.frame(width: 12)
                Image(systemName: icon)
                    .font(DS.Font.system(size: 15, weight: .bold))
                    .foregroundStyle(DS.Colors.accent)
                    .frame(width: 32, height: 32)
                    .background(
                        DS.Colors.leafSoft,
                        in: RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous)
                    )
                Text(title)
                    .font(DS.Font.system(size: 16, weight: .medium))
                    .foregroundStyle(DS.Colors.accent)
                Spacer()
            }
            .padding(.horizontal, 12)
            .frame(height: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func parentRow(_ group: CategoriesViewModel.Group, expanded: Bool) -> some View {
        HStack(spacing: 0) {
            Button {
                HapticsEngine.shared.keyTap()
                guard !group.parent.isSystem else { return }
                viewModel.startEdit(id: group.parent.id)
            } label: {
                HStack(spacing: 12) {
                    CategoryAvatar(
                        imageData: group.parent.imageData,
                        icon: group.parent.icon,
                        colorHex: group.parent.colorHex,
                        size: 38
                    )

                    VStack(alignment: .leading, spacing: 2) {
                        Text(group.parent.name)
                            .font(DS.Font.system(size: 16.5, weight: .semibold))
                            .foregroundStyle(DS.Colors.textPrimary)
                            .lineLimit(1)
                        if !group.parent.isSystem, !group.children.isEmpty {
                            Text(subcategoryLabel(group.children.count))
                                .font(DS.Font.system(size: 12.5))
                                .foregroundStyle(DS.Colors.textTertiary)
                        }
                    }

                    Spacer(minLength: 8)
                }
                .padding(.leading, 12)
                .frame(minHeight: 60)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !group.parent.isSystem {
                Button {
                    HapticsEngine.shared.keyTap()
                    viewModel.toggleExpanded(group.id)
                } label: {
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(DS.Font.system(size: 13, weight: .semibold))
                        .foregroundStyle(DS.Colors.textSecondary)
                        .frame(width: 48, height: 60)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.trailing, 6)
        .contextMenu {
            if !group.parent.isSystem {
                Button("Add existing") { viewModel.startAddExisting(to: group.parent.id) }
                Button("New subcategory") { viewModel.startCreateChild(under: group.parent.id) }
                Button("Edit") { viewModel.startEdit(id: group.parent.id) }
                Button("Delete", role: .destructive) {
                    Task { await viewModel.requestDelete(id: group.parent.id) }
                }
            }
        }
    }

    private func childRow(_ child: CategoriesViewModel.Row) -> some View {
        Button {
            HapticsEngine.shared.keyTap()
            viewModel.startEdit(id: child.id)
        } label: {
            HStack(spacing: 12) {
                Color.clear.frame(width: 12)
                CategoryAvatar(
                    imageData: child.imageData,
                    icon: child.icon,
                    colorHex: child.colorHex,
                    size: 32
                )
                Text(child.name)
                    .font(DS.Font.system(size: 16, weight: .medium))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .lineLimit(1)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(DS.Font.system(size: 11, weight: .semibold))
                    .foregroundStyle(DS.Colors.textDisabled)
                    .frame(width: 24, height: 32)
            }
            .padding(.horizontal, 12)
            .frame(height: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Edit") { viewModel.startEdit(id: child.id) }
            Button("Delete", role: .destructive) {
                Task { await viewModel.requestDelete(id: child.id) }
            }
        }
    }

    private var moveSheet: some View {
        NavigationStack {
            ZStack {
                AuraBackground()
                if viewModel.nestCandidates.isEmpty {
                    VStack(spacing: 8) {
                        Text("Nothing to add")
                            .font(DS.Font.system(size: 17, weight: .semibold))
                            .foregroundStyle(DS.Colors.textPrimary)
                        Text("Only top-level categories that have no subcategories of their own can be nested here.")
                            .font(DS.Font.system(size: 14))
                            .foregroundStyle(DS.Colors.textSecondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, 32)
                } else {
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(Array(viewModel.nestCandidates.enumerated()), id: \.element.id) { index, category in
                                if index > 0 {
                                    DS.Colors.separator.frame(height: 1).padding(.leading, 62)
                                }
                                moveRow(category)
                            }
                        }
                        .dsSurfaceCard(cornerRadius: DS.Radius.card)
                        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.card))
                        .padding(.horizontal, DS.Spacing.margin)
                        .padding(.top, 12)
                    }
                    .scrollIndicators(.hidden)
                }
            }
            .navigationTitle("Add to \(viewModel.moveTargetParent?.name ?? "category")")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { viewModel.showMoveSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(viewModel.moveSelection.isEmpty ? "Add" : "Add (\(viewModel.moveSelection.count))") {
                        Task { await viewModel.confirmMove() }
                    }
                    .disabled(viewModel.moveSelection.isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func moveRow(_ category: Category) -> some View {
        let selected = viewModel.moveSelection.contains(category.id)
        return Button {
            HapticsEngine.shared.keyTap()
            viewModel.toggleMoveSelection(category.id)
        } label: {
            HStack(spacing: 12) {
                CategoryAvatar(
                    imageData: category.imageData,
                    icon: category.icon,
                    colorHex: category.colorHex,
                    size: 36
                )
                Text(category.name)
                    .font(DS.Font.system(size: 16, weight: .medium))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .lineLimit(1)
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
    }

    private func subcategoryLabel(_ count: Int) -> String {
        "\(count) subcategor\(count == 1 ? "y" : "ies")"
    }

    private func deleteMessage(for pending: (category: Category, affected: Int)) -> String {
        if pending.affected == 0 {
            return "“\(pending.category.name)” will be removed. Its subcategories will become Parent categories."
        }
        return "\(pending.affected) operation\(pending.affected == 1 ? "" : "s") will move to Uncategorized. Its subcategories will become Parent categories."
    }
}

import SwiftUI

/// Two-level picker: a root Category followed by one optional direct Subcategory.
struct CategoryPickerSheet: View {
    let merchantName: String?
    @Binding var alwaysUseForMerchant: Bool
    let onCreate: (() -> Void)?
    let onPick: (_ categoryId: UUID, _ subcategoryId: UUID?) -> Void

    private let usable: [Category]
    private let roots: [Category]
    private let children: [UUID: [Category]]

    @State private var selectedRootId: UUID?
    @State private var selectedSubcategoryId: UUID?
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        categories: [Category],
        kind: CategoryKind,
        selectedCategoryId: UUID?,
        selectedSubcategoryId: UUID?,
        merchantName: String?,
        alwaysUseForMerchant: Binding<Bool>,
        onCreate: (() -> Void)? = nil,
        onPick: @escaping (_ categoryId: UUID, _ subcategoryId: UUID?) -> Void
    ) {
        self.merchantName = merchantName
        _alwaysUseForMerchant = alwaysUseForMerchant
        self.onCreate = onCreate
        self.onPick = onPick
        usable = categories.filter { $0.isSystem || $0.kind == .both || $0.kind == kind }
        roots = usable.filter { $0.parentId == nil }.sorted { lhs, rhs in
            if lhs.isSystem != rhs.isSystem { return !lhs.isSystem }
            return (lhs.sortOrder, lhs.name) < (rhs.sortOrder, rhs.name)
        }
        children = Dictionary(grouping: usable) { $0.parentId ?? $0.id }
            .mapValues { group in
                group.filter { $0.parentId != nil }.sorted { ($0.sortOrder, $0.name) < ($1.sortOrder, $1.name) }
            }
        _selectedRootId = State(initialValue: selectedCategoryId)
        _selectedSubcategoryId = State(initialValue: selectedSubcategoryId)
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isSearching: Bool { !trimmedQuery.isEmpty }

    private struct Match: Identifiable {
        let category: Category
        let parent: Category?
        var id: UUID { category.id }
    }

    private var matches: [Match] {
        let text = trimmedQuery.lowercased()
        let rootsById = Dictionary(roots.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return usable
            .filter { $0.name.lowercased().contains(text) }
            .map { Match(category: $0, parent: $0.parentId.flatMap { rootsById[$0] }) }
            .sorted { lhs, rhs in
                let lhsRank = Self.rank(lhs.category.name, query: text)
                let rhsRank = Self.rank(rhs.category.name, query: text)
                if lhsRank != rhsRank { return lhsRank < rhsRank }
                if (lhs.parent == nil) != (rhs.parent == nil) { return lhs.parent == nil }
                return lhs.category.name.localizedCaseInsensitiveCompare(rhs.category.name)
                    == .orderedAscending
            }
    }

    private static func rank(_ name: String, query: String) -> Int {
        let lowered = name.lowercased()
        if lowered == query { return 0 }
        if lowered.hasPrefix(query) { return 1 }
        return 2
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: DS.Spacing.m) {
                    searchField

                    if isSearching {
                        searchResults
                    } else {
                        categoryList
                        if let merchantName { merchantRule(merchantName) }
                    }
                }
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.vertical, DS.Spacing.s)
            }
            .scrollIndicators(.hidden)
            .scrollEdgeEffectStyle(.soft, for: .bottom)
            .scrollDismissesKeyboard(.immediately)
            .background { AuraBackground() }
            .safeAreaBar(edge: .bottom) {
                if !isSearching { doneButton }
            }
            .navigationTitle("Category")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let onCreate {
                    ToolbarItem(placement: .primaryAction) {
                        Button(action: onCreate) {
                            Image(systemName: "plus")
                                .font(DS.Font.system(size: DS.Size.iconGlyph, weight: .semibold))
                                .foregroundStyle(DS.Colors.textPrimary)
                        }
                        .accessibilityLabel("New category")
                        .accessibilityIdentifier("category.new")
                    }
                }
            }
            .sheetCloseButton()
        }
        .presentationDetents([.large])
    }

    private var doneButton: some View {
        Button("Done") {
            guard let selectedRootId else { return }
            onPick(selectedRootId, selectedSubcategoryId)
            dismiss()
        }
        .buttonStyle(.dsPrimary)
        .disabled(selectedRootId == nil)
        .padding(.horizontal, DS.Spacing.margin)
        .padding(.vertical, DS.Spacing.s)
        .accessibilityIdentifier("category.done")
    }

    private var searchField: some View {
        HStack(spacing: DS.Spacing.s) {
            Image(systemName: "magnifyingglass")
                .font(DS.Font.role(.label))
                .foregroundStyle(DS.Colors.textTertiary)

            TextField("", text: $query, prompt: Text("Search").foregroundStyle(DS.Colors.textTertiary))
                .font(DS.Font.role(.body))
                .foregroundStyle(DS.Colors.textPrimary)
                .focused($searchFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .accessibilityIdentifier("category.search")

            if !query.isEmpty {
                Button {
                    query = ""
                    searchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(DS.Font.role(.body))
                        .foregroundStyle(DS.Colors.textTertiary)
                        .frame(width: DS.Size.iconButton, height: DS.Size.iconButton)
                }
                .buttonStyle(.plain)
                .padding(.trailing, -DS.Spacing.m)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, DS.Spacing.m)
        .frame(height: DS.Size.secondaryButton)
        .background(DS.Colors.tray, in: Capsule())
    }

    private var categoryList: some View {
        VStack(spacing: 0) {
            ForEach(roots) { root in
                let isOpen = root.id == selectedRootId
                let inside = children[root.id] ?? []
                Button { select(root) } label: {
                    row(
                        root, detail: Self.detail(inside),
                        isSelected: isOpen && selectedSubcategoryId == nil
                    )
                }
                if isOpen, !inside.isEmpty {
                    childList(inside)
                        .transition(.opacity)
                }
            }
        }
        .buttonStyle(.dsRow)
        .padding(.vertical, DS.Spacing.s)
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
        .dsSurfaceCard()
    }

    private func childList(_ inside: [Category]) -> some View {
        VStack(spacing: 0) {
            ForEach(inside) { child in
                Button {
                    selectedSubcategoryId = selectedSubcategoryId == child.id ? nil : child.id
                    HapticsEngine.shared.keyTap()
                } label: {
                    row(child, detail: nil, isSelected: selectedSubcategoryId == child.id, isChild: true)
                }
            }
        }
        .padding(.bottom, DS.Spacing.s)
    }

    private func select(_ root: Category) {
        HapticsEngine.shared.keyTap()
        withAnimation(reduceMotion ? nil : DS.Motion.spring) {
            selectedRootId = root.id
            selectedSubcategoryId = nil
        }
    }

    private static func detail(_ inside: [Category]) -> String? {
        switch inside.count {
        case 0: nil
        case 1...2: inside.map(\.name).joined(separator: ", ")
        default: "\(inside.count) inside"
        }
    }

    private func row(
        _ category: Category, detail: String?, isSelected: Bool, isChild: Bool = false
    ) -> some View {
        HStack(spacing: DS.Spacing.m) {
            CategoryAvatar(
                imageData: BundledBrandLogos.data(for: category.name) ?? category.imageData,
                icon: category.operationIcon,
                colorHex: category.colorHex,
                size: isChild ? DS.Size.childIcon : DS.Size.rowIcon
            )
            VStack(alignment: .leading, spacing: 0) {
                Text(category.name)
                    .font(DS.Font.role(isChild ? .label : .headline))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .lineLimit(1)
                if let detail {
                    Text(detail)
                        .font(DS.Font.role(.caption))
                        .foregroundStyle(DS.Colors.textTertiary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if isSelected {
                Image(systemName: "checkmark")
                    .font(DS.Font.system(size: 12, weight: .bold))
                    .foregroundStyle(DS.Colors.onForest)
                    .frame(width: DS.Spacing.l, height: DS.Spacing.l)
                    .background(DS.Colors.forest, in: Circle())
            }
        }
        .padding(.leading, isChild ? DS.Spacing.m + DS.Size.rowIcon + DS.Spacing.m : DS.Spacing.m)
        .padding(.trailing, DS.Spacing.m)
        .frame(height: isChild ? DS.Size.secondaryButton : Self.rowHeight)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private static let rowHeight: CGFloat = 60

    @ViewBuilder
    private var searchResults: some View {
        let matches = matches
        if matches.isEmpty {
            VStack(spacing: DS.Spacing.xs) {
                Text("Nothing found")
                    .font(DS.Font.role(.headline))
                    .foregroundStyle(DS.Colors.textPrimary)
                Text("Try a different word")
                    .font(DS.Font.role(.caption))
                    .foregroundStyle(DS.Colors.textTertiary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, DS.Spacing.xl)
        } else {
            VStack(spacing: 0) {
                ForEach(matches) { match in
                    Button { pick(match) } label: {
                        row(match.category, detail: match.parent?.name, isSelected: false)
                    }
                    .buttonStyle(.dsRow)
                }
            }
            .padding(.vertical, DS.Spacing.s)
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
            .dsSurfaceCard()
        }
    }

    private func pick(_ match: Match) {
        HapticsEngine.shared.keyTap()
        if let parent = match.parent {
            onPick(parent.id, match.category.id)
        } else {
            onPick(match.category.id, nil)
        }
        dismiss()
    }

    private func merchantRule(_ name: String) -> some View {
        Toggle(isOn: $alwaysUseForMerchant) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Always use for \(name)")
                    .font(DS.Font.role(.headline))
                    .foregroundStyle(DS.Colors.textPrimary)
                Text("Future operations from this shop")
                    .font(DS.Font.role(.caption))
                    .foregroundStyle(DS.Colors.textTertiary)
            }
        }
        .tint(DS.Colors.green)
        .padding(DS.Spacing.m)
        .dsSurfaceCard()
    }
}

import SwiftUI

struct EntryCategoryRow: View {
    @Bindable var viewModel: AddTransactionViewModel
    let deps: AppDependencies
    let onError: (String) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dropTarget: DropTarget?
    @State private var createsAfterPicker = false

    private enum DropTarget: Equatable {
        case category(UUID)
        case topLevel
    }

    var body: some View {
        let openRoot = openRoot
        HStack(alignment: .top, spacing: DS.Spacing.xs) {
            if let openRoot {
                back
                children(of: openRoot)
                if !openRoot.isSystem { new(under: openRoot.id) }
            } else {
                new(under: nil)
                roots
                search
            }
        }
        .id(openRoot?.id)
        .transition(.opacity.combined(with: .scale(scale: reduceMotion ? 1 : 0.98)))
        .animation(motion, value: openRoot?.id)
        .modifier(CategorySheets(
            viewModel: viewModel, deps: deps, createsAfterPicker: $createsAfterPicker, onError: onError
        ))
    }

    private var motion: Animation? { reduceMotion ? nil : DS.Motion.spring }

    private var openRoot: Category? {
        viewModel.isShowingSubcategoryContext ? viewModel.categoryContextRoot : nil
    }

    private var roots: some View {
        CategoryWheel(
            categories: viewModel.visibleCategories,
            selectedId: viewModel.selectedRootCategory?.id,
            litId: litId,
            onFocus: { category in
                guard viewModel.selectedRootCategory?.id != category.id else { return }
                viewModel.focusRootCategory(category)
            },
            onTap: { viewModel.selectRootCategory($0) },
            onEdit: { viewModel.beginEditingCategory($0) },
            onDrop: { id, category in Task { await viewModel.nest(childId: id, under: category) } },
            onAim: { aim(.category($0.id), $1) }
        )
    }

    private func children(of root: Category) -> some View {
        CategoryWheel(
            categories: [root] + viewModel.selectedRootSubcategories,
            selectedId: viewModel.selectedCategoryId,
            litId: litId,
            onFocus: { category in
                guard viewModel.selectedCategoryId != category.id else { return }
                select(category, in: root)
            },
            onTap: { select($0, in: root) },
            onEdit: { viewModel.beginEditingCategory($0) },
            onDrop: { id, category in Task { await viewModel.reorderChild(id, onto: category) } },
            onAim: { aim(.category($0.id), $1) }
        )
    }

    private func select(_ category: Category, in root: Category) {
        if category.id == root.id {
            viewModel.selectRootWithinSubcategoryContext(root)
        } else {
            viewModel.selectSubcategory(category, under: root)
        }
    }

    private var litId: UUID? {
        guard case .category(let id) = dropTarget else { return nil }
        return id
    }

    private var back: some View {
        let isLit = dropTarget == .topLevel
        return RowControl(systemName: isLit ? "arrow.up.left" : "chevron.left", label: "Back to categories", isLit: isLit) {
            withAnimation(motion) { viewModel.leaveSubcategoryContext() }
        }
        .dropDestination(for: String.self) { items, _ in
            guard let id = items.first, !id.isEmpty else { return false }
            Task { await viewModel.makeTopLevel(childId: id) }
            return true
        } isTargeted: { aim(.topLevel, $0) }
    }

    private func new(under parentId: UUID?) -> some View {
        RowControl(systemName: "plus", label: "New category") {
            viewModel.beginCreatingCategory(under: parentId)
        }
        .accessibilityIdentifier("add.category.new")
    }

    private var search: some View {
        RowControl(systemName: "magnifyingglass", label: "Search categories") {
            viewModel.showCategorySearch = true
        }
        .accessibilityIdentifier("add.category.search")
    }

    private func aim(_ target: DropTarget, _ isTargeted: Bool) {
        withAnimation(DS.Motion.quick) {
            if isTargeted {
                dropTarget = target
            } else if dropTarget == target {
                dropTarget = nil
            }
        }
    }
}

private struct CategoryWheel: View {
    let categories: [Category]
    let selectedId: UUID?
    let litId: UUID?
    let onFocus: (Category) -> Void
    let onTap: (Category) -> Void
    let onEdit: (Category) -> Void
    let onDrop: (String, Category) -> Void
    let onAim: (Category, Bool) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isTouched = false
    @State private var isMoving = false
    @State private var middleIndex = 0
    @State private var shownList: [UUID]?

    private struct Goal: Equatable {
        let id: UUID?
        let list: [UUID]
    }

    var body: some View {
        let near = nearMiddle
        GeometryReader { space in
            ScrollViewReader { scroll in
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 0) {
                        ForEach(categories) { tile($0, isNearMiddle: near.contains($0.id)) }
                    }
                    .scrollTargetLayout()
                }
                .accessibilityIdentifier("add.category.wheel")
                .scrollIndicators(.hidden)
                .contentMargins(.horizontal, max(0, (space.size.width - DS.Size.wheelTile) / 2), for: .scrollContent)
                .scrollTargetBehavior(.viewAligned(limitBehavior: .always))
                .onScrollGeometryChange(for: Int.self, of: Self.middleIndex) { _, index in
                    middleIndex = index
                    guard isTouched else { return }
                    HapticsEngine.shared.keyTap()
                    focusMiddle()
                }
                .onScrollPhaseChange { _, phase in
                    isMoving = phase != .idle
                    if phase == .tracking || phase == .interacting {
                        isTouched = true
                    } else if phase == .idle, isTouched {
                        isTouched = false
                        focusMiddle()
                    }
                }
                .task(id: goal) { await reach(goal, with: scroll) }
            }
        }
        .gesture(KeepsScreenOpen())
        .mask(Self.edgeFade)
    }

    private var goal: Goal {
        Goal(id: selectedId, list: categories.map(\.id))
    }

    private func reach(_ goal: Goal, with scroll: ScrollViewProxy) async {
        guard !isTouched, !goal.list.isEmpty, let id = goal.id else { return }
        let glides = shownList == goal.list && !reduceMotion
        shownList = goal.list
        withAnimation(glides ? DS.Motion.spring : nil) { scroll.scrollTo(id, anchor: .center) }
        for _ in 0..<Self.arrivalChecks {
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled, !isTouched else { return }
            if isMoving { continue }
            if middle?.id == id { return }
            scroll.scrollTo(id, anchor: .center)
        }
    }

    private static let arrivalChecks = 20

    private static func middleIndex(_ geometry: ScrollGeometry) -> Int {
        Int(((geometry.contentOffset.x + geometry.contentInsets.leading) / DS.Size.wheelTile).rounded())
    }

    private var nearMiddle: Set<UUID> {
        let shown = categories.indices.filter { abs($0 - middleIndex) <= 1 }.map { categories[$0].id }
        return Set(shown + (selectedId.map { [$0] } ?? []))
    }

    private func tile(_ category: Category, isNearMiddle: Bool) -> some View {
        WheelTile(
            category: category,
            isSelected: category.id == selectedId,
            isLit: category.id == litId,
            isNearMiddle: isNearMiddle
        ) {
            HapticsEngine.shared.keyTap()
            isTouched = false
            onTap(category)
        }
        .contextMenu {
            if !category.isSystem {
                Button("Edit category", systemImage: "pencil") { onEdit(category) }
            }
        }
        .draggable(category.isSystem ? "" : category.id.uuidString) {
            WheelTile.avatar(category, isQuiet: false)
        }
        .dropDestination(for: String.self) { items, _ in
            guard let id = items.first, !id.isEmpty else { return false }
            onDrop(id, category)
            return true
        } isTargeted: { onAim(category, $0) }
    }

    private var middle: Category? {
        categories.indices.contains(middleIndex) ? categories[middleIndex] : nil
    }

    private func focusMiddle() {
        if let middle { onFocus(middle) }
    }

    private static let edgeFade = LinearGradient(
        stops: [
            .init(color: .clear, location: 0),
            .init(color: .black, location: 0.08),
            .init(color: .black, location: 0.92),
            .init(color: .clear, location: 1),
        ],
        startPoint: .leading,
        endPoint: .trailing
    )
}

private struct KeepsScreenOpen: UIGestureRecognizerRepresentable {
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        pan.cancelsTouchesInView = false
        return pan
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool {
            true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy other: UIGestureRecognizer
        ) -> Bool {
            other is UIPanGestureRecognizer && !(other.view is UIScrollView)
        }
    }
}

private struct WheelTile: View {
    let category: Category
    let isSelected: Bool
    let isLit: Bool
    let isNearMiddle: Bool
    let action: () -> Void

    private static let shrink = 1 - DS.Size.rowIcon / DS.Size.wheelTile
    private static let nameWidth: CGFloat = 128

    var body: some View {
        Button(action: action) {
            VStack(spacing: DS.Spacing.xs) {
                Self.avatar(category, isQuiet: true)
                    .overlay {
                        if isNearMiddle {
                            Self.avatar(category, isQuiet: false)
                                .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                                    content.opacity(1 - min(abs(phase.value), 1))
                                }
                        }
                    }
                    .overlay {
                        if isLit {
                            RoundedRectangle(cornerRadius: DS.Size.wheelTile * 0.32, style: .continuous)
                                .strokeBorder(DS.Colors.accent, lineWidth: 2)
                        }
                    }
                    .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                        content.scaleEffect(1 - min(abs(phase.value), 1) * Self.shrink)
                    }
                if isNearMiddle { name } else { Color.clear.frame(height: DS.Spacing.m) }
            }
            .frame(width: DS.Size.wheelTile)
            .contentShape(Rectangle())
        }
        .buttonStyle(.dsPressable)
        .accessibilityLabel(category.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var name: some View {
        Color.clear
            .frame(width: DS.Size.wheelTile, height: DS.Spacing.m)
            .overlay {
                Text(category.name)
                    .font(DS.Font.role(.tag))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .frame(width: Self.nameWidth)
            }
            .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                content.opacity(max(0, 1 - 2 * abs(phase.value)))
            }
    }

    static func avatar(_ category: Category, isQuiet: Bool) -> some View {
        CategoryAvatar(
            imageData: BundledBrandLogos.data(for: category.name) ?? category.imageData,
            icon: category.operationIcon,
            colorHex: category.colorHex,
            size: DS.Size.wheelTile,
            isQuiet: isQuiet
        )
    }
}

private struct RowControl: View {
    let systemName: String
    let label: String
    var isLit = false
    let action: () -> Void

    var body: some View {
        Button {
            HapticsEngine.shared.keyTap()
            action()
        } label: {
            Image(systemName: systemName)
                .font(DS.Font.role(.headline))
                .foregroundStyle(isLit ? DS.Colors.accent : DS.Colors.textPrimary)
                .frame(width: DS.Size.iconButton, height: DS.Size.iconButton)
                .background(DS.Colors.keypadOp, in: Circle())
                .frame(height: DS.Size.wheelTile)
                .contentShape(Rectangle())
        }
        .buttonStyle(.dsPressable)
        .accessibilityLabel(label)
    }
}

private struct CategorySheets: ViewModifier {
    @Bindable var viewModel: AddTransactionViewModel
    let deps: AppDependencies
    @Binding var createsAfterPicker: Bool
    let onError: (String) -> Void

    func body(content: Content) -> some View {
        content
            .sheet(
                isPresented: $viewModel.showCategoryForm,
                onDismiss: { viewModel.finishCreatingCategory() },
                content: { newCategoryForm }
            )
            .sheet(isPresented: $viewModel.showCategorySearch, onDismiss: startCreating) { picker }
            .sheet(item: $viewModel.categoryBeingEdited) { editForm($0) }
    }

    private func startCreating() {
        guard createsAfterPicker else { return }
        createsAfterPicker = false
        viewModel.beginCreatingCategory(under: nil)
    }

    private var picker: some View {
        CategoryPickerSheet(
            categories: viewModel.categoriesForCurrentKind,
            kind: viewModel.pickerCategoryKind,
            selectedCategoryId: viewModel.selectedRootCategory?.id,
            selectedSubcategoryId: viewModel.selectedSubcategory?.id,
            merchantName: viewModel.merchantName,
            alwaysUseForMerchant: $viewModel.alwaysUseForMerchant,
            onCreate: {
                createsAfterPicker = true
                viewModel.showCategorySearch = false
            },
            onPick: { categoryId, subcategoryId in
                withAnimation(DS.Motion.spring) {
                    viewModel.selectCategory(categoryId: categoryId, subcategoryId: subcategoryId)
                }
                viewModel.showCategorySearch = false
            }
        )
    }

    private var newCategoryForm: some View {
        CategoryFormView(
            category: nil,
            draft: viewModel.makeCategoryDraft(parentId: viewModel.categoryDraftParentId),
            templates: viewModel.categoryTemplatesForDraft,
            parents: viewModel.categoriesForCurrentKind.filter { !$0.isSystem && $0.parentId == nil },
            logos: deps.logoProvider(),
            iconSuggester: deps.iconSuggester()
        ) { category in
            run("Couldn't create the category.") { try await viewModel.createCategory(category) }
        }
    }

    private func editForm(_ category: Category) -> some View {
        CategoryFormView(
            category: category,
            draft: category,
            templates: [],
            parents: viewModel.parentOptions(forEditing: category),
            logos: deps.logoProvider(),
            iconSuggester: deps.iconSuggester(),
            onDelete: {
                run("Couldn't delete the category.") { try await viewModel.deleteCategory(category) }
            }
        ) { updated in
            run("Couldn't save the category.") { try await viewModel.updateCategory(updated) }
        }
    }

    private func run(_ failure: String, _ work: @escaping () async throws -> Void) {
        Task {
            do {
                try await work()
            } catch {
                onError((error as? LocalizedError)?.errorDescription ?? failure)
            }
        }
    }
}

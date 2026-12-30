import SwiftUI

struct OperationsListView: View {
    @State private var viewModel: OperationsListViewModel
    @State private var openSwipeRow: UUID?
    @State private var undoPrompt: UndoPrompt?
    @State private var isAdding = false
    @State private var showFilters = false
    @State private var confirmSkipAll = false
    @State private var weekExpanded = false
    @State private var showDateStrip = true
    @State private var picksCategory = false
    @State private var pressed = PressedModifiers()
    @State private var showsCursor = false
    @FocusState private var isSearching: Bool
    @Environment(\.dismiss) private var dismiss

    private let deps: AppDependencies
    private let showsDoneButton: Bool
    private let reviewOnly: Bool
    private let onChange: () -> Void

    init(
        deps: AppDependencies,
        filter: OperationsListViewModel.Filter = .all,
        restrictedTo restriction: ClosedRange<Date>? = nil,
        reviewOnly: Bool = false,
        showsDoneButton: Bool = true,
        onChange: @escaping () -> Void
    ) {
        self.deps = deps
        self.showsDoneButton = showsDoneButton
        self.reviewOnly = reviewOnly
        self.onChange = onChange
        _viewModel = State(initialValue: OperationsListViewModel(
            deps: deps,
            filter: filter,
            restrictedTo: restriction,
            reviewOnly: reviewOnly
        ))
    }

    var body: some View {
        ZStack {
            AuraBackground()

            VStack(spacing: 0) {
                topBar

                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        list
                    }
                    .gesture(ModifierReader(pressed: pressed))
                    .onChange(of: viewModel.selection.cursor) { _, row in
                        guard let row else { return }
                        proxy.scrollTo(row)
                    }
                }
                .modifier(DateStripScroll(show: $showDateStrip, enabled: !reviewOnly && !weekExpanded))
                .onChange(of: weekExpanded) { _, _ in showDateStrip = true }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.always, axes: .vertical)
                .scrollDismissesKeyboard(.interactively)
                .contentShape(Rectangle())
                .clipped()

                if viewModel.selection.isActive { selectionBar } else { bottomBar }
            }
        }
        .background { shortcuts }
        .undoToast($undoPrompt, bottomPadding: 88)
        .task { await viewModel.start() }
        .onChange(of: deps.dataRevision) { _, _ in
            Task { await viewModel.reloadFromScratch() }
        }
        .fullScreenCover(isPresented: Binding(
            get: { isAdding || viewModel.editing != nil },
            set: { presented in
                if !presented {
                    isAdding = false
                    viewModel.editing = nil
                }
            }
        )) {
            if let editing = viewModel.editing, editing.kind == .adjustment,
               let account = viewModel.account(id: editing.accountId) {
                AdjustBalanceView(deps: deps, account: account, editing: editing) { updated in
                    Task {
                        await viewModel.apply(saved: [updated])
                        onChange()
                    }
                } onDelete: { id in
                    Task { _ = await delete(id) }
                }
            } else {
                AddTransactionView(deps: deps, editing: viewModel.editing) { updated in
                    try await deps.edits.save(updated)
                    await viewModel.apply(saved: updated)
                    onChange()
                } onDelete: { id in
                    Task { _ = await delete(id) }
                }
            }
        }
        .confirmationDialog("Skip review for all operations in this account selection?", isPresented: $confirmSkipAll, titleVisibility: .visible) {
            Button("Skip all reviews") {
                Task { if await viewModel.skipReview() { onChange() } }
            }
        } message: {
            Text("Operations, amounts and categories stay unchanged. Only the review reminders are cleared.")
        }
        .sheet(isPresented: $showFilters) {
            filterSheet
        }
        .sheet(isPresented: $picksCategory) {
            CategoryPickerSheet(
                categories: viewModel.allCategories, kind: viewModel.selectionCategoryKind ?? .expense,
                selectedCategoryId: nil, selectedSubcategoryId: nil,
                merchantName: nil, alwaysUseForMerchant: .constant(false)
            ) { categoryId, subcategoryId in
                picksCategory = false
                Task {
                    if await viewModel.recategorizeSelection(categoryId, subcategoryId: subcategoryId) { onChange() }
                }
            }
        }
    }

    private var topBar: some View {
        VStack(spacing: 14) {
            header
            if !reviewOnly && showDateStrip {
                weekPanel
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    private var header: some View {
        HStack {
            if showsDoneButton {
                CircleIconButton(
                    systemName: "chevron.left",
                    size: 44,
                    iconSize: 16,
                    tint: DS.Colors.textPrimary,
                    usesGlass: false
                ) {
                    dismiss()
                }
                .accessibilityLabel("Back")
            } else {
                Color.clear.frame(width: 44, height: 44)
            }

            Text(viewModel.navTitle)
                .font(DS.Font.system(size: 17, weight: .semibold))
                .foregroundStyle(DS.Colors.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)

            if reviewOnly {
                Button("Skip all") { confirmSkipAll = true }
                    .font(DS.Font.system(size: 14, weight: .semibold))
                    .disabled(viewModel.isSkippingReview || viewModel.sections.isEmpty)
            } else {
                CircleIconButton(
                    systemName: "line.3.horizontal.decrease",
                    size: 44,
                    iconSize: 16,
                    tint: viewModel.filter == .all ? DS.Colors.textPrimary : DS.Colors.onForest,
                    background: viewModel.filter == .all ? nil : DS.Colors.forest,
                    usesGlass: false
                ) {
                    showFilters = true
                }
                .accessibilityLabel("Filters")
            }
        }
        .padding(.horizontal, DS.Spacing.margin)
    }

    private var weekPanel: some View {
        let days = viewModel.weekDays(expanded: weekExpanded)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)
        return VStack(spacing: 10) {
            if weekExpanded {
                HStack {
                    monthArrow("chevron.left", by: -1)
                    Spacer()
                    Text(viewModel.calendarMonthTitle)
                        .font(DS.Font.system(size: 16, weight: .semibold))
                        .foregroundStyle(DS.Colors.textPrimary)
                        .contentTransition(.opacity)
                    Spacer()
                    monthArrow("chevron.right", by: 1)
                }
                .transition(.opacity)
            }
            HStack(spacing: 0) {
                ForEach(Array(viewModel.weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                    Text(symbol.uppercased())
                        .font(DS.Font.system(size: 12, weight: .medium))
                        .foregroundStyle(DS.Colors.textSecondary)
                        .frame(maxWidth: .infinity)
                }
            }

            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(days, id: \.self) { day in
                    weekDayCell(day)
                }
            }

            Button {
                HapticsEngine.shared.keyTap()
                withAnimation(DS.Motion.snappy) { weekExpanded.toggle() }
            } label: {
                Capsule()
                    .fill(DS.Colors.textTertiary.opacity(0.62))
                    .frame(width: 42, height: 4)
                    .padding(.top, 2)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(weekExpanded ? "Collapse calendar" : "Expand calendar")
        }
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .padding(.bottom, 10)
        .dsSurfaceCard(cornerRadius: DS.Radius.card)
        .padding(.horizontal, DS.Spacing.margin)
        .gesture(
            DragGesture(minimumDistance: 24)
                .onEnded { value in
                    if abs(value.translation.width) > abs(value.translation.height) {
                        let step = value.translation.width < 0 ? 1 : -1
                        Task {
                            if weekExpanded {
                                await viewModel.shiftMonth(by: step)
                            } else {
                                await viewModel.shiftWeek(by: step)
                            }
                        }
                    } else {
                        let expand = value.translation.height > 0
                        guard expand != weekExpanded else { return }
                        HapticsEngine.shared.keyTap()
                        withAnimation(DS.Motion.snappy) { weekExpanded = expand }
                    }
                }
        )
    }

    private func monthArrow(_ symbol: String, by months: Int) -> some View {
        Button {
            HapticsEngine.shared.keyTap()
            Task { await viewModel.shiftMonth(by: months) }
        } label: {
            Image(systemName: symbol)
                .font(DS.Font.system(size: 14, weight: .semibold))
                .foregroundStyle(DS.Colors.textSecondary)
                .frame(width: DS.Size.iconButton, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(months < 0 ? "Previous month" : "Next month")
    }

    private func weekDayCell(_ day: Date) -> some View {
        let selected = viewModel.dayFilterActive && viewModel.isSelected(day)
        let isToday = Calendar.current.isDateInToday(day)
        let enabled = viewModel.isDayEnabled(day)
        let outsideMonth = weekExpanded && !viewModel.isInSelectedMonth(day)
        let number = Calendar.current.component(.day, from: day)
        return Button {
            guard enabled else { return }
            HapticsEngine.shared.keyTap()
            Task { await viewModel.selectDay(day) }
        } label: {
            Text("\(number)")
                .font(DS.Font.system(size: 17, weight: selected || isToday ? .semibold : .regular))
                .foregroundStyle(
                    enabled
                        ? (selected ? DS.Colors.textPrimary : isToday ? DS.Colors.accent : DS.Colors.textTertiary)
                        : DS.Colors.textDisabled
                )
                .opacity(outsideMonth ? 0.35 : 1)
                .frame(width: 36, height: 36)
                .overlay {
                    if selected {
                        Circle()
                            .strokeBorder(DS.Colors.textPrimary, lineWidth: 1.5)
                    }
                }
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(Formatters.dayMonthFull(day))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var filterSheet: some View {
        NavigationStack {
            ZStack {
                AuraBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Categories")
                            .font(DS.Font.system(size: 15))
                            .foregroundStyle(DS.Colors.textSecondary)
                            .padding(.horizontal, 4)
                        filters
                    }
                    .padding(.horizontal, DS.Spacing.margin)
                    .padding(.top, 12)
                    .padding(.bottom, 32)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showFilters = false }
                        .tint(DS.Colors.accent)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var isCovered: Bool {
        isAdding || viewModel.editing != nil || showFilters || picksCategory || confirmSkipAll
    }

    private func handle(_ key: ListKeys.Key) {
        guard !isCovered else { return }
        let order = viewModel.order
        showsCursor = true
        switch key {
        case .move(let step, let extends):
            viewModel.selection.move(by: step, in: order, extends: extends)
        case .open:
            guard let row = viewModel.selection.cursor else { return }
            viewModel.editing = viewModel.transaction(id: row)
        case .toggle:
            guard viewModel.selection.cursor != nil else { return }
            viewModel.selection.toggleCursor(in: order)
        case .delete:
            let rows = viewModel.selection.isActive ? viewModel.selection.ids : Set([viewModel.selection.cursor].compactMap(\.self))
            guard !rows.isEmpty else { return }
            Task { _ = await delete(rows) }
        case .cancel:
            if viewModel.selection.isActive { viewModel.selection.clear() }
            else if viewModel.selection.cursor != nil { viewModel.selection.reset() }
            else if showsDoneButton { dismiss() }
        case .selectAll:
            viewModel.selection.selectAll(order)
        }
    }

    private var shortcuts: some View {
        ZStack {
            ListKeys(isActive: !isSearching && !isCovered) { handle($0) }
            if !isCovered {
                Button("Search") { isSearching = true }
                    .keyboardShortcut("f")
                    .opacity(0)
            }
        }
        .accessibilityHidden(true)
    }

    private var selectionBar: some View {
        HStack(spacing: 10) {
            CircleIconButton(
                systemName: "xmark", size: DS.Size.iconButton, iconSize: 15,
                tint: DS.Colors.textPrimary, usesGlass: false
            ) { viewModel.selection.reset() }
                .accessibilityLabel("Cancel selection")
            Text(viewModel.selectionTitle)
                .font(DS.Font.system(size: 16, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(DS.Colors.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .accessibilityIdentifier("operations.selected")
            Spacer(minLength: 4)
            if viewModel.selectionCategoryKind != nil {
                CircleIconButton(
                    systemName: "tag", size: DS.Size.iconButton, iconSize: 16,
                    tint: DS.Colors.textPrimary, usesGlass: false
                ) { picksCategory = true }
                    .accessibilityLabel("Change category")
            }
            CircleIconButton(
                systemName: "trash", size: DS.Size.iconButton, iconSize: 16,
                tint: DS.Colors.spent, usesGlass: false
            ) {
                let rows = viewModel.selection.ids
                Task { _ = await delete(rows) }
            }
            .accessibilityLabel("Delete selected")
        }
        .padding(.horizontal, DS.Spacing.margin)
        .padding(.top, 12)
        .padding(.bottom, 14)
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            searchField
            addButton
        }
        .padding(.horizontal, DS.Spacing.margin)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    private var searchField: some View {
        ZStack {
            Capsule()
                .fill(Color.clear)
                .background(DS.Colors.card, in: Capsule())
                .overlay(Capsule().strokeBorder(DS.Colors.separator, lineWidth: 1))

            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(DS.Font.system(size: 16, weight: .medium))
                    .foregroundStyle(DS.Colors.textPrimary)

                ZStack(alignment: .leading) {
                    if viewModel.searchText.isEmpty {
                        Text("Search operations")
                            .font(DS.Font.system(size: 16, weight: .medium))
                            .foregroundStyle(DS.Colors.textSecondary)
                            .allowsHitTesting(false)
                    }

                    TextField(
                        "",
                        text: Binding(
                            get: { viewModel.searchText },
                            set: { viewModel.searchText = $0 }
                        )
                    )
                    .font(DS.Font.system(size: 16))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($isSearching)
                    .onSubmit { isSearching = false }
                    .accessibilityLabel("Search operations")
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if !viewModel.searchText.isEmpty {
                    Button {
                        viewModel.searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(DS.Font.system(size: 16))
                            .foregroundStyle(DS.Colors.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 18)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 52)
    }

    private var addButton: some View {
        Button {
            HapticsEngine.shared.action()
            viewModel.editing = nil
            isAdding = true
        } label: {
            Image(systemName: "plus")
                .font(DS.Font.system(size: 20, weight: .semibold))
                .foregroundStyle(DS.Colors.textPrimary)
                .frame(width: 52, height: 52)
                .background(DS.Colors.card, in: Circle())
                .overlay(Circle().strokeBorder(DS.Colors.separator, lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add transaction")
    }

    private var filters: some View {
        VStack(spacing: 0) {
            ForEach(Array(viewModel.filterOptions.enumerated()), id: \.element.id) { index, option in
                if index > 0 { filterSeparator }
                filterRow(option)
            }
        }
        .background(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous).fill(DS.Colors.card))
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                .strokeBorder(DS.Colors.separator.opacity(0.5), lineWidth: 1)
        )
    }

    private func filterRow(_ option: OperationsListViewModel.Filter) -> some View {
        let isActive = viewModel.filter == option
        let category = viewModel.category(for: option)
        return Button {
            viewModel.filter = option
            HapticsEngine.shared.keyTap()
        } label: {
            HStack(spacing: 12) {
                if let category {
                    CategoryAvatar(
                        imageData: category.imageData,
                        icon: category.icon,
                        colorHex: category.colorHex,
                        size: 30
                    )
                } else {
                    Image(systemName: "square.grid.2x2.fill")
                        .font(DS.Font.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(
                            DS.Colors.Icon.orange,
                            in: RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous)
                        )
                }
                Text(viewModel.title(for: option))
                    .font(DS.Font.system(size: 17))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                ZStack {
                    if isActive {
                        Circle().fill(DS.Colors.badge)
                        Image(systemName: "checkmark")
                            .font(DS.Font.system(size: 14, weight: .bold))
                            .foregroundStyle(DS.Colors.onBadge)
                    } else {
                        Circle().strokeBorder(DS.Colors.separator, lineWidth: 1.5)
                    }
                }
                .frame(width: 30, height: 30)
            }
            .padding(.horizontal, 20)
            .frame(height: 62)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var filterSeparator: some View {
        DS.Colors.separator
            .frame(height: 1)
            .padding(.leading, 62)
    }

    @ViewBuilder
    private var list: some View {
        if let errorText = viewModel.loadErrorText {
            loadErrorState(errorText)
        } else if viewModel.isEmpty {
            emptyState
        } else {
            LazyVStack(alignment: .leading, spacing: 18) {
                ForEach(viewModel.sections) { section in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(section.title)
                                .font(DS.Font.system(size: 15, weight: .semibold))
                                .foregroundStyle(DS.Colors.textSecondary)
                            Spacer()
                            if !section.totalText.isEmpty {
                                Text(section.totalText)
                                    .font(DS.Font.system(size: 15, weight: .semibold))
                                    .foregroundStyle(DS.Colors.textSecondary)
                            }
                        }
                        .padding(.horizontal, DS.Spacing.margin + 4)

                        VStack(spacing: 0) {
                            ForEach(Array(section.items.enumerated()), id: \.element.id) { index, item in
                                if index > 0 {
                                    DS.Colors.separator
                                        .frame(height: 1)
                                        .padding(.leading, 74)
                                        .opacity(dividerIsHidden(above: item, in: section, at: index) ? 0 : 1)
                                }
                                SwipeToDeleteRow(
                                    rowID: item.id,
                                    openRow: $openSwipeRow,
                                    lifts: true,
                                    onDelete: { await delete(item.id) }
                                ) {
                                    row(item)
                                }
                                .id(item.id)
                                .task { await viewModel.loadMoreIfNeeded(currentItem: item) }
                            }
                        }
                        .padding(.vertical, 6)
                        .dsSurfaceCard()
                        .padding(.horizontal, DS.Spacing.margin)
                    }
                }

                if viewModel.isLoading {
                    ProgressView()
                        .tint(DS.Colors.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
            }
        }
    }

    private func loadErrorState(_ text: String) -> some View {
        GlassSection {
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(DS.Font.system(size: 24, weight: .semibold))
                    .foregroundStyle(DS.Colors.spent)
                Text(text)
                    .font(DS.Font.system(size: 16, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .multilineTextAlignment(.center)
                Button("Retry") {
                    Task { await viewModel.reloadFromScratch() }
                }
                .font(DS.Font.system(size: 15, weight: .semibold))
                .buttonStyle(.plain)
                .foregroundStyle(DS.Colors.accent)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
        }
        .padding(.horizontal, DS.Spacing.margin)
        .padding(.top, 20)
    }

    private func delete(_ id: UUID) async -> Bool { await delete([id]) }

    private func delete(_ ids: Set<UUID>) async -> Bool {
        let snapshot = ids.compactMap { viewModel.transaction(id: $0) }
        guard await viewModel.delete(ids: ids) else { return false }
        onChange()
        if !snapshot.isEmpty {
            undoPrompt = UndoPrompt(
                title: snapshot.count == 1 ? "Operation deleted" : "\(snapshot.count) operations deleted"
            ) {
                await viewModel.restore(snapshot)
                onChange()
            }
        }
        return true
    }

    private func activate(_ id: UUID) {
        let modifiers = pressed.take()
        showsCursor = false
        guard modifiers.contains(.command) || modifiers.contains(.shift) || viewModel.selection.isActive else {
            viewModel.selection.reset()
            viewModel.editing = viewModel.transaction(id: id)
            return
        }
        HapticsEngine.shared.keyTap()
        isSearching = false
        viewModel.selection.click(id, in: viewModel.order, extends: modifiers.contains(.shift))
    }

    private func dividerIsHidden(
        above item: OperationsListViewModel.Item,
        in section: OperationsListViewModel.Section,
        at index: Int
    ) -> Bool {
        guard let openSwipeRow else { return false }
        return openSwipeRow == item.id || openSwipeRow == section.items[index - 1].id
    }

    private func row(_ item: OperationsListViewModel.Item) -> some View {
        let selection = viewModel.selection
        let isSelected = selection.ids.contains(item.id)
        return Button { activate(item.id) } label: {
            HStack(spacing: 14) {
                if selection.isActive {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(DS.Font.system(size: 20))
                        .foregroundStyle(isSelected ? DS.Colors.accent : DS.Colors.textTertiary)
                }
                CategoryAvatar(
                    imageData: item.imageData,
                    icon: item.icon,
                    colorHex: item.colorHex,
                    size: 46
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(DS.Font.system(size: 17, weight: .semibold))
                        .foregroundStyle(DS.Colors.textPrimary)
                        .lineLimit(selection.isActive ? 1 : 2)
                        .minimumScaleFactor(selection.isActive ? 0.8 : 1)
                    if !item.subtitle.isEmpty {
                        Text(item.subtitle)
                            .font(DS.Font.system(size: 13.5))
                            .foregroundStyle(DS.Colors.textTertiary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                Text(item.amountText)
                    .font(DS.Font.system(size: 17, weight: .semibold))
                    .foregroundStyle(
                        item.isTransfer
                            ? DS.Colors.accent
                            : (item.isIncome ? DS.Colors.green : DS.Colors.textPrimary)
                    )
                    .lineLimit(1)
            }
            .padding(.horizontal, 16)
            .frame(height: 72)
            .background {
                RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous)
                    .fill(isSelected ? DS.Colors.leafSoft : .clear)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
            }
            .overlay {
                if showsCursor, selection.cursor == item.id, !isSearching {
                    RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous)
                        .strokeBorder(DS.Colors.accent, lineWidth: 2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("operation.row.\(item.id)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .contextMenu {
            Button("Select", systemImage: "checkmark.circle") {
                viewModel.selection.click(item.id, in: viewModel.order, extends: false)
            }
            if reviewOnly {
                Button("Skip review", systemImage: "forward.end") {
                    Task { if await viewModel.skipReview(id: item.id) { onChange() } }
                }
                .disabled(viewModel.isSkippingReview)
            }
            Button("Edit") { viewModel.editing = viewModel.transaction(id: item.id) }
            Button("Delete", role: .destructive) {
                Task { _ = await delete(item.id) }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Text(viewModel.emptyTitle)
                .font(DS.Font.system(size: 17, weight: .semibold))
                .foregroundStyle(DS.Colors.textPrimary)
            Text(viewModel.emptyDetail)
                .font(DS.Font.system(size: 14))
                .foregroundStyle(DS.Colors.textTertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
    }
}

private struct DateStripScroll: ViewModifier {
    @Binding var show: Bool
    let enabled: Bool

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, scrolled in
                guard enabled else { return }
                if scrolled > 64, show {
                    withAnimation(DS.Motion.snappy) { show = false }
                } else if scrolled < 28, !show {
                    withAnimation(DS.Motion.snappy) { show = true }
                }
            }
        } else {
            content
        }
    }
}


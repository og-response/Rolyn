import SwiftUI

struct BudgetsView: View {
    @State private var viewModel: BudgetsViewModel
    private let deps: AppDependencies

    init(deps: AppDependencies) {
        self.deps = deps
        _viewModel = State(initialValue: BudgetsViewModel(deps: deps))
    }

    var body: some View {
        ZStack {
            AuraBackground()
            content
        }
        .navigationTitle("Budgets")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    viewModel.startCreate()
                    HapticsEngine.shared.keyTap()
                } label: {
                    Image(systemName: "plus")
                        .font(DS.Font.system(size: 16, weight: .semibold))
                        .foregroundStyle(DS.Colors.textPrimary)
                }
                .disabled(!viewModel.isLoaded)
            }
        }
        .sheet(isPresented: $viewModel.showForm) {
            BudgetFormView(
                targets: viewModel.availableTargets,
                currency: viewModel.currency,
                editing: viewModel.editing,
                onSave: { categoryId, limitMinor, rollsOver in
                    Task { await viewModel.save(categoryId: categoryId, limitMinor: limitMinor, rollsOver: rollsOver) }
                },
                onDelete: viewModel.editing.map { budget in
                    { Task { await viewModel.delete(id: budget.id) } }
                }
            )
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
        .task(id: deps.dataRevision) { await viewModel.load() }
    }

    @ViewBuilder
    private var content: some View {
        if viewModel.isEmpty {
            emptyState
        } else {
            ScrollView {
                VStack(spacing: 14) {
                    if viewModel.isLoaded {
                        summaryCard
                    }
                    ForEach(viewModel.rows) { row in
                        budgetCard(row)
                            .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    }
                }
                .animation(DS.Motion.spring, value: viewModel.rows.map(\.id))
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
        }
    }

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(viewModel.periodTitle)
                    .font(DS.Font.system(size: 13, weight: .medium))
                    .foregroundStyle(DS.Colors.textSecondary)
                Spacer()
                if viewModel.overCount > 0 {
                    Text("\(viewModel.overCount) over limit")
                        .font(DS.Font.system(size: 13, weight: .medium))
                        .foregroundStyle(DS.Colors.spent)
                }
            }

            HStack(alignment: .lastTextBaseline, spacing: 6) {
                Text(viewModel.totalSpentText)
                    .font(DS.Font.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundStyle(DS.Colors.textPrimary)
                Text("of \(viewModel.totalLimitText)")
                    .font(DS.Font.system(size: 15))
                    .foregroundStyle(DS.Colors.textSecondary)
            }

            BudgetProgressBar(ratio: viewModel.totalBarRatio, tint: DS.Colors.accent)

            Text(viewModel.totalRemainingText)
                .font(DS.Font.system(size: 14))
                .foregroundStyle(DS.Colors.textSecondary)
        }
        .padding(DS.Spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsSurfaceCard(cornerRadius: DS.Radius.card)
    }

    private func budgetCard(_ row: BudgetsViewModel.Row) -> some View {
        NavigationLink {
            BudgetDetailView(budgetId: row.id, deps: deps)
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    CategoryAvatar(
                        imageData: row.imageData,
                        icon: row.icon,
                        colorHex: row.colorHex,
                        size: 38,
                        cornerRadius: nil
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.name)
                            .font(DS.Font.system(size: 16.5, weight: .medium))
                            .foregroundStyle(DS.Colors.textPrimary)
                            .lineLimit(1)
                        Text("\(row.spentText) of \(row.limitText)")
                            .font(DS.Font.system(size: 13))
                            .foregroundStyle(DS.Colors.textSecondary)
                    }
                    Spacer()
                    statusBadge(row)
                }

                BudgetProgressBar(ratio: row.barRatio, tint: tint(for: row.status))

                HStack {
                    Text(row.remainingText)
                        .font(DS.Font.system(size: 13))
                        .foregroundStyle(row.status == .over ? DS.Colors.spent : DS.Colors.textSecondary)
                    Spacer()
                    if row.status != .over {
                        Text(row.dailyAllowanceText)
                            .font(DS.Font.system(size: 13))
                            .foregroundStyle(DS.Colors.textTertiary)
                    }
                }
                if let carried = row.carriedText {
                    Text(carried)
                        .font(DS.Font.system(size: 13))
                        .foregroundStyle(DS.Colors.textSecondary)
                }
            }
            .padding(DS.Spacing.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dsSurfaceCard(cornerRadius: DS.Radius.card)
            .contentShape(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
        }
        .buttonStyle(.dsPressable)
        .contextMenu {
            Button("Edit") { viewModel.startEdit(id: row.id) }
            Button("Delete", role: .destructive) {
                Task { await viewModel.delete(id: row.id) }
            }
        }
    }

    @ViewBuilder
    private func statusBadge(_ row: BudgetsViewModel.Row) -> some View {
        if row.status == .over {
            badge("Over", color: DS.Colors.spent)
        } else if row.isAheadOfPace {
            badge("Fast", color: DS.Colors.orange)
        }
    }

    private func badge(_ title: String, color: Color) -> some View {
        Text(title)
            .font(DS.Font.system(size: 12, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .frame(height: 24)
            .dsGlassCapsule(interactive: false, tint: color.opacity(0.14))
    }

    private func tint(for status: BudgetEngine.Status) -> Color {
        switch status {
        case .onTrack: DS.Colors.leaf
        case .warning: DS.Colors.orange
        case .over: DS.Colors.spent
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "chart.pie")
                .font(DS.Font.system(size: 34, weight: .medium))
                .foregroundStyle(DS.Colors.accent)
                .frame(width: 84, height: 84)
                .dsSurfaceCircle()
            Text("Budgets")
                .font(DS.Font.system(size: 22, weight: .bold))
                .foregroundStyle(DS.Colors.textPrimary)
            Text("Set monthly limits per category or group and track how much is left.")
                .font(DS.Font.system(size: 15))
                .foregroundStyle(DS.Colors.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 48)

            Button {
                viewModel.startCreate()
                HapticsEngine.shared.keyTap()
            } label: {
                Text("Add budget")
            }
            .buttonStyle(.dsPrimaryCompact)
            .padding(.top, 4)
            .disabled(!viewModel.isLoaded)
        }
    }
}

struct BudgetFormView: View {
    let targets: [BudgetTarget]
    let currency: Currency
    let editing: Budget?
    let onSave: (UUID, Int, Bool) -> Void
    let onDelete: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var categoryId: UUID?
    @State private var rollsOver = false
    @State private var engine = CalculatorEngine()
    @State private var confirmsDelete = false

    private var selected: BudgetTarget? {
        targets.first { $0.id == categoryId }
    }

    private var limitMinor: Int {
        Money(validating: engine.committedValue, currency: currency)?.amountMinor ?? 0
    }

    private var canSave: Bool { categoryId != nil && limitMinor > 0 }

    var body: some View {
        NavigationStack {
            ZStack {
                AuraBackground()
                VStack(spacing: 18) {
                    categoryPicker
                    rolloverToggle
                    Spacer(minLength: 8)
                    amount
                    Spacer(minLength: 8)
                    NumberPad(engine: $engine, decimalSeparator: CalculatorEngine.decimalSeparator(for: currency))
                    Button("Save", action: save)
                        .buttonStyle(.dsPrimary)
                        .disabled(!canSave)
                    if onDelete != nil {
                        Button(role: .destructive) {
                            confirmsDelete = true
                        } label: {
                            Text("Delete budget")
                                .font(DS.Font.system(size: 15, weight: .medium))
                                .foregroundStyle(DS.Colors.spent)
                                .frame(maxWidth: .infinity)
                                .frame(height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.top, 12)
                .padding(.bottom, 12)
            }
            .navigationTitle(editing == nil ? "New budget" : "Edit budget")
            .navigationBarTitleDisplayMode(.inline)
            .sheetCloseButton()
            .onAppear(perform: restore)
            .alert("Delete this budget?", isPresented: $confirmsDelete) {
                Button("Delete", role: .destructive) {
                    onDelete?()
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Your operations stay; only the monthly limit is removed.")
            }
        }
    }

    private func save() {
        guard let categoryId else { return }
        HapticsEngine.shared.saved()
        onSave(categoryId, limitMinor, rollsOver)
        dismiss()
    }

    private var rolloverToggle: some View {
        Toggle(isOn: $rollsOver) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Carry over unspent money")
                    .font(DS.Font.system(size: 16, weight: .medium))
                    .foregroundStyle(DS.Colors.textPrimary)
                Text("What is left is added to next month's limit.")
                    .font(DS.Font.system(size: 13))
                    .foregroundStyle(DS.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .tint(DS.Colors.accent)
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .dsSurfaceCard(cornerRadius: DS.Radius.card)
        .accessibilityIdentifier("budget.rollover")
    }

    private var amount: some View {
        VStack(spacing: 6) {
            HStack(alignment: .lastTextBaseline, spacing: 8) {
                Text(engine.displayText(decimal: CalculatorEngine.decimalSeparator(for: currency)))
                    .font(DS.Font.system(size: 48, weight: .bold, design: .rounded))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .contentTransition(.numericText())
                Text(CurrencyCatalog.symbol(for: currency))
                    .font(DS.Font.system(size: 22, weight: .semibold, design: .rounded))
                    .foregroundStyle(DS.Colors.textDisabled)
            }
            Text("Limit for each month")
                .font(DS.Font.system(size: 14))
                .foregroundStyle(DS.Colors.textSecondary)
        }
    }

    private var categoryPicker: some View {
        Menu {
            let groups = targets.filter(\.isGroup)
            if !groups.isEmpty {
                Section("Groups") {
                    ForEach(groups) { group in
                        Button(group.name, systemImage: "folder") { categoryId = group.id }
                    }
                }
            }
            Section(groups.isEmpty ? "" : "Categories") {
                ForEach(targets.filter { !$0.isGroup }) { target in
                    Button(target.name) { categoryId = target.id }
                }
            }
        } label: {
            HStack(spacing: 12) {
                if let selected {
                    CategoryAvatar(
                        imageData: selected.imageData,
                        icon: selected.icon,
                        colorHex: selected.colorHex,
                        size: 34,
                        cornerRadius: nil
                    )
                }
                Text(selected?.name ?? "Choose category")
                    .font(DS.Font.system(size: 17))
                    .foregroundStyle(selected == nil ? DS.Colors.textSecondary : DS.Colors.textPrimary)
                    .lineLimit(1)
                Spacer()
                Image(systemName: "chevron.up.chevron.down")
                    .font(DS.Font.system(size: 12, weight: .semibold))
                    .foregroundStyle(DS.Colors.textSecondary)
            }
            .padding(.horizontal, 18)
            .frame(height: 62)
            .dsSurfaceCard(cornerRadius: DS.Radius.card)
        }
        .disabled(targets.isEmpty)
        .accessibilityLabel("Budget category")
        .accessibilityValue(selected?.name ?? "No category selected")
    }

    private func restore() {
        guard let editing else {
            categoryId = categoryId ?? targets.first { !$0.isGroup }?.id
            return
        }
        categoryId = editing.categoryId
        rollsOver = editing.rollover != nil
        engine = CalculatorEngine(magnitudeOf: editing.limit)
    }
}

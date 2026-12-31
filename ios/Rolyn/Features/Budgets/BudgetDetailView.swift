import SwiftUI

struct BudgetDetailView: View {
    let budgetId: UUID
    let deps: AppDependencies
    var periodOffset = 0

    var body: some View {
        BudgetDetailContent(budgetId: budgetId, deps: deps, periodOffset: periodOffset)
    }
}

private struct BudgetDetailContent: View {
    private let deps: AppDependencies
    @State private var viewModel: BudgetDetailViewModel
    @State private var isReading = false
    @Environment(\.dismiss) private var dismiss

    private enum Layout {
        static let titleTile: CGFloat = 28
    }

    init(budgetId: UUID, deps: AppDependencies, periodOffset: Int) {
        self.deps = deps
        _viewModel = State(initialValue: BudgetDetailViewModel(
            budgetId: budgetId, deps: deps, periodOffset: periodOffset
        ))
    }

    var body: some View {
        ZStack {
            AmbientLight(color: light)
            ScrollView {
                VStack(spacing: DS.Spacing.l) {
                    if viewModel.isLoaded {
                        BudgetDetailHero(viewModel: viewModel, isReading: $isReading, onShift: shift)
                        pastMonths
                        operations
                    } else if viewModel.didFail {
                        retry
                    }
                }
                .padding(.bottom, DS.Spacing.xl)
            }
            .scrollIndicators(.hidden)
            .scrollDisabled(isReading)
            .dsSoftScrollEdge(.top)
        }
        .navigationTitle(viewModel.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { header }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    viewModel.showForm = true
                    HapticsEngine.shared.keyTap()
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(DS.Font.system(size: DS.Size.iconGlyph, weight: .semibold))
                        .foregroundStyle(DS.Colors.textPrimary)
                }
                .disabled(viewModel.budget == nil)
                .accessibilityLabel("Edit budget")
                .accessibilityIdentifier("budget.edit")
            }
        }
        .sheet(isPresented: $viewModel.showForm) {
            BudgetFormView(
                deps: deps,
                targets: viewModel.editableTargets,
                currency: viewModel.currentCurrency,
                editing: viewModel.budget,
                onSave: { categoryId, limitMinor, rollsOver in
                    Task { await viewModel.save(categoryId: categoryId, limitMinor: limitMinor, rollsOver: rollsOver) }
                },
                onDelete: { Task { await viewModel.deleteBudget() } }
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
        .onChange(of: viewModel.isDeleted) { _, deleted in
            if deleted { dismiss() }
        }
        .task(id: deps.dataRevision) { await viewModel.load() }
    }

    private var light: Color {
        guard viewModel.isLoaded, !TileGloss.isNeutral(viewModel.colorHex) else { return DS.Colors.accent }
        return Color(hex: viewModel.colorHex)
    }

    @ViewBuilder
    private var header: some View {
        if viewModel.isLoaded {
            HStack(spacing: DS.Spacing.s) {
                CategoryAvatar(
                    imageData: viewModel.imageData,
                    icon: viewModel.icon,
                    colorHex: viewModel.colorHex,
                    size: Layout.titleTile
                )
                Text(viewModel.title)
                    .font(DS.Font.role(.headline))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(viewModel.title)
            .accessibilityAddTraits(.isHeader)
        }
    }

    @ViewBuilder
    private var pastMonths: some View {
        if let history = viewModel.history, history.hasBars {
            VStack(spacing: DS.Spacing.s) {
                HomeSectionHeader(title: "Past months", detail: history.note)
                LimitHistoryBars(
                    past: history, limitMinor: viewModel.historyLimitMinor, plotHeight: LimitHistoryCard.plot
                )
                .padding(DS.Spacing.m)
                .dsSurfaceCard()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(history.title)
                .accessibilityValue(history.spoken)
                .accessibilityIdentifier("budget.history")
            }
            .padding(.horizontal, DS.Spacing.margin)
        }
    }

    @ViewBuilder
    private var operations: some View {
        if viewModel.operations.isEmpty {
            Text("No spending in this period")
                .font(DS.Font.role(.caption))
                .foregroundStyle(DS.Colors.textSecondary)
        } else {
            VStack(spacing: DS.Spacing.s) {
                HomeSectionHeader(title: "Operations", detail: viewModel.operationsText)
                LazyVStack(spacing: 0) {
                    ForEach(viewModel.operations) { row in
                        ActivityRow(row: row)
                            .accessibilityElement(children: .combine)
                    }
                }
                .padding(.vertical, DS.Spacing.s)
                .dsSurfaceCard()
            }
            .padding(.horizontal, DS.Spacing.margin)
        }
    }

    private var retry: some View {
        Button("Try again") {
            Task { await viewModel.load() }
        }
        .buttonStyle(.dsPrimaryCompact)
        .padding(.top, DS.Spacing.xl)
    }

    private func shift(_ delta: Int) {
        HapticsEngine.shared.keyTap()
        Task { await viewModel.shiftPeriod(delta) }
    }
}

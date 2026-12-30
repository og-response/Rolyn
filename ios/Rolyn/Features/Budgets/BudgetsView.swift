import SwiftUI

struct BudgetsView: View {
    let deps: AppDependencies

    var body: some View {
        BudgetsContent(deps: deps)
    }
}

private struct BudgetsContent: View {
    @State private var viewModel: BudgetsViewModel
    private let deps: AppDependencies

    init(deps: AppDependencies) {
        self.deps = deps
        _viewModel = State(initialValue: BudgetsViewModel(deps: deps))
    }

    var body: some View {
        ZStack {
            AmbientLight(color: viewModel.overview?.isOver == true ? DS.Colors.spent : DS.Colors.accent)
            ScrollView {
                VStack(spacing: DS.Spacing.l) {
                    if viewModel.isEmpty {
                        empty
                    } else if let overview = viewModel.overview {
                        BudgetsHero(
                            overview: overview,
                            pace: viewModel.todayPace,
                            periodTitle: viewModel.periodTitle,
                            isCurrentPeriod: viewModel.isCurrentPeriod,
                            onShift: shift
                        )
                        ForEach(viewModel.sections, content: section)
                    } else if viewModel.didFail {
                        retry
                    }
                }
                .animation(DS.Motion.spring, value: viewModel.sections)
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.bottom, DS.Spacing.xl)
            }
            .scrollIndicators(.hidden)
            .dsSoftScrollEdge(.top)
        }
        .navigationTitle("Budgets")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(action: create) {
                    Image(systemName: "plus")
                        .font(DS.Font.system(size: DS.Size.iconGlyph, weight: .semibold))
                        .foregroundStyle(DS.Colors.textPrimary)
                }
                .disabled(!viewModel.isLoaded)
                .accessibilityLabel("New budget")
                .accessibilityIdentifier("budgets.add")
            }
        }
        .sheet(isPresented: $viewModel.showForm) {
            BudgetFormView(
                deps: deps,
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

    private func section(_ section: BudgetsViewModel.Section) -> some View {
        VStack(spacing: DS.Spacing.s) {
            HomeSectionHeader(title: section.title, detail: "\(section.rows.count)")
            VStack(spacing: 0) {
                ForEach(section.rows, content: link)
            }
            .padding(.vertical, DS.Spacing.s)
            .dsSurfaceCard()
        }
    }

    private func link(_ row: BudgetsViewModel.Row) -> some View {
        NavigationLink {
            BudgetDetailView(budgetId: row.id, deps: deps, periodOffset: viewModel.periodOffset)
        } label: {
            BudgetRow(row: row, pace: viewModel.todayPace)
        }
        .buttonStyle(.dsPressable)
        .contextMenu {
            Button("Edit", systemImage: "pencil") { viewModel.startEdit(id: row.id) }
            Button("Delete", systemImage: "trash", role: .destructive) {
                Task { await viewModel.delete(id: row.id) }
            }
        }
    }

    private var empty: some View {
        VStack(spacing: DS.Spacing.l) {
            BudgetRing(ratio: 0, overshoot: 0, dueRatio: 0, isOver: false, pace: nil)
                .frame(width: DS.Size.heroRing, height: DS.Size.heroRing)
                .overlay {
                    Image(systemName: "target")
                        .font(DS.Font.role(.gauge))
                        .foregroundStyle(DS.Colors.accent)
                        .accessibilityHidden(true)
                }
                .padding(.top, DS.Spacing.xl)
            VStack(spacing: DS.Spacing.s) {
                Text("No budgets yet")
                    .font(DS.Font.role(.title))
                    .foregroundStyle(DS.Colors.textPrimary)
                Text("Set a monthly limit for a category or a group and see what is left.")
                    .font(DS.Font.role(.label).weight(.regular))
                    .foregroundStyle(DS.Colors.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, DS.Spacing.xl)
            Button("Add budget", action: create)
                .buttonStyle(.dsPrimaryCompact)
        }
    }

    private var retry: some View {
        Button("Try again") {
            Task { await viewModel.load() }
        }
        .buttonStyle(.dsPrimaryCompact)
        .padding(.top, DS.Spacing.xl)
    }

    private func create() {
        HapticsEngine.shared.keyTap()
        viewModel.startCreate()
    }

    private func shift(_ delta: Int) {
        HapticsEngine.shared.keyTap()
        Task { await viewModel.shiftPeriod(delta) }
    }
}

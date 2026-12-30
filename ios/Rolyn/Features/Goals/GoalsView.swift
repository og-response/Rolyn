import SwiftUI

struct GoalsView: View {
    @State private var viewModel: GoalsViewModel
    @State private var draft: SavingsGoal?
    private let deps: AppDependencies

    init(deps: AppDependencies) {
        self.deps = deps
        _viewModel = State(initialValue: GoalsViewModel(deps: deps))
    }

    var body: some View {
        ZStack {
            AuraBackground()
            if viewModel.isLoaded, viewModel.goals.isEmpty {
                emptyState
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(viewModel.active) { card($0) }
                        if !viewModel.reached.isEmpty {
                            Text("Reached")
                                .font(DS.Font.system(size: 13, weight: .semibold))
                                .foregroundStyle(DS.Colors.textSecondary)
                                .padding(.leading, 6)
                                .padding(.top, viewModel.active.isEmpty ? 0 : 8)
                                .accessibilityAddTraits(.isHeader)
                            ForEach(viewModel.reached) { card($0) }
                        }
                    }
                    .animation(DS.Motion.spring, value: viewModel.goals.map(\.id))
                    .padding(.horizontal, DS.Spacing.margin)
                    .padding(.top, 12)
                    .padding(.bottom, 32)
                }
                .scrollIndicators(.hidden)
            }
        }
        .navigationTitle("Goals")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    HapticsEngine.shared.keyTap()
                    draft = viewModel.draft()
                } label: {
                    Image(systemName: "plus")
                        .font(DS.Font.system(size: 16, weight: .semibold))
                        .foregroundStyle(DS.Colors.textPrimary)
                }
                .disabled(!viewModel.isLoaded)
                .accessibilityLabel("New goal")
                .accessibilityIdentifier("goals.add")
            }
        }
        .sheet(item: $draft) { draft in
            GoalFormView(goal: draft, isNew: true) { goal in Task { await viewModel.save(goal) } }
        }
        .goalErrors(viewModel)
        .task(id: deps.dataRevision) { await viewModel.load() }
    }

    private func card(_ goal: SavingsGoal) -> some View {
        NavigationLink {
            GoalDetailView(goalId: goal.id, viewModel: viewModel)
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    CategoryAvatar(imageData: nil, icon: goal.icon, colorHex: goal.colorHex, size: 38, cornerRadius: nil)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(goal.name)
                            .font(DS.Font.system(size: 16.5, weight: .medium))
                            .foregroundStyle(DS.Colors.textPrimary)
                            .lineLimit(1)
                        Text(viewModel.savedText(goal))
                            .font(DS.Font.system(size: 13))
                            .monospacedDigit()
                            .foregroundStyle(DS.Colors.textSecondary)
                    }
                    Spacer(minLength: 8)
                    Text(viewModel.percentText(goal))
                        .font(DS.Font.system(size: 16.5, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(goal.isReached ? DS.Colors.green : DS.Colors.textPrimary)
                }
                BudgetProgressBar(ratio: goal.ratio, tint: goal.isReached ? DS.Colors.green : DS.Colors.leaf)
                Text(viewModel.outlookText(goal))
                    .font(DS.Font.system(size: 13))
                    .monospacedDigit()
                    .foregroundStyle(DS.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(DS.Spacing.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dsSurfaceCard(cornerRadius: DS.Radius.card)
            .contentShape(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
        }
        .buttonStyle(.dsPressable)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("goal.card")
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "flag.checkered")
                .font(DS.Font.system(size: 32, weight: .medium))
                .foregroundStyle(DS.Colors.accent)
                .frame(width: 84, height: 84)
                .dsSurfaceCircle()
            Text("Save for something")
                .font(DS.Font.system(size: 22, weight: .bold))
                .foregroundStyle(DS.Colors.textPrimary)
            Text("Set an amount and a date. Rolyn tells you how much to put aside each month.")
                .font(DS.Font.system(size: 15))
                .foregroundStyle(DS.Colors.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 48)
            Button("Add goal") {
                HapticsEngine.shared.keyTap()
                draft = viewModel.draft()
            }
            .buttonStyle(.dsPrimaryCompact)
            .padding(.top, 4)
            .accessibilityIdentifier("goals.addFirst")
        }
    }
}

extension View {
    func goalErrors(_ viewModel: GoalsViewModel) -> some View {
        alert(
            "Something went wrong",
            isPresented: Binding(get: { viewModel.errorMessage != nil }, set: { if !$0 { viewModel.errorMessage = nil } })
        ) {
            Button("OK", role: .cancel) { viewModel.errorMessage = nil }
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
    }
}

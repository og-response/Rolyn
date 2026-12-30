import SwiftUI

struct GoalDetailView: View {
    let goalId: UUID
    @Bindable var viewModel: GoalsViewModel

    @Environment(\.dismiss) private var dismiss
    @State private var move: Move?
    @State private var editing: SavingsGoal?
    @State private var openRow: UUID?

    private enum Move: String, Identifiable {
        case add, takeOut
        var id: String { rawValue }
    }

    var body: some View {
        ZStack {
            AuraBackground()
            if let goal = viewModel.goal(goalId) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        summary(goal)
                        actions(goal)
                        Text("Goals keep count of what you put aside. They don't move money between your accounts.")
                            .font(DS.Font.system(size: 13))
                            .foregroundStyle(DS.Colors.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 6)
                        history(goal)
                    }
                    .padding(.horizontal, DS.Spacing.margin)
                    .padding(.top, 12)
                    .padding(.bottom, 32)
                }
                .scrollIndicators(.hidden)
            }
        }
        .navigationTitle(viewModel.goal(goalId)?.name ?? "Goal")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    HapticsEngine.shared.keyTap()
                    editing = viewModel.goal(goalId)
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(DS.Font.system(size: 16, weight: .semibold))
                        .foregroundStyle(DS.Colors.textPrimary)
                }
                .accessibilityLabel("Edit goal")
                .accessibilityIdentifier("goal.edit")
            }
        }
        .sheet(item: $editing) { goal in
            GoalFormView(goal: goal, isNew: false, onDelete: {
                Task {
                    await viewModel.delete(id: goalId)
                    dismiss()
                }
            }) { goal in Task { await viewModel.save(goal) } }
        }
        .sheet(item: $move) { move in
            if let goal = viewModel.goal(goalId) {
                GoalAmountView(
                    title: move == .add ? "Add money" : "Take out",
                    currency: goal.target.currency,
                    limitMinor: move == .add ? nil : goal.savedMinor,
                    latestDay: viewModel.now
                ) { minor, date in
                    Task { await viewModel.record(move == .add ? minor : -minor, on: date, goalId: goalId) }
                }
            }
        }
        .goalErrors(viewModel)
    }

    private func summary(_ goal: SavingsGoal) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                CategoryAvatar(imageData: nil, icon: goal.icon, colorHex: goal.colorHex, size: 44)
                VStack(alignment: .leading, spacing: 0) {
                    Text(viewModel.money(goal.savedMinor, goal))
                        .font(DS.Font.system(size: 34, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(DS.Colors.textPrimary)
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                        .contentTransition(.numericText())
                    Text("of \(viewModel.money(goal.target.amountMinor, goal))")
                        .font(DS.Font.system(size: 14))
                        .monospacedDigit()
                        .foregroundStyle(DS.Colors.textSecondary)
                }
                Spacer(minLength: 0)
            }
            BudgetProgressBar(ratio: goal.ratio, tint: goal.isReached ? DS.Colors.green : DS.Colors.leaf)
            HStack(alignment: .top) {
                Text(viewModel.outlookText(goal))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Text(viewModel.percentText(goal))
            }
            .font(DS.Font.system(size: 14))
            .monospacedDigit()
            .foregroundStyle(DS.Colors.textSecondary)
        }
        .padding(DS.Spacing.cardPadding)
        .dsSurfaceCard(cornerRadius: DS.Radius.card)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("goal.summary")
    }

    private func actions(_ goal: SavingsGoal) -> some View {
        HStack(spacing: 12) {
            Button("Add money") {
                HapticsEngine.shared.keyTap()
                move = .add
            }
            .buttonStyle(.dsPrimary)
            .accessibilityIdentifier("goal.add")
            if goal.savedMinor > 0 {
                Button {
                    HapticsEngine.shared.keyTap()
                    move = .takeOut
                } label: {
                    Text("Take out")
                        .font(DS.Font.system(size: 17, weight: .semibold))
                        .foregroundStyle(DS.Colors.textPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(height: DS.Size.primaryButton)
                        .dsSurfaceCapsule(elevated: false)
                        .contentShape(Capsule())
                }
                .buttonStyle(.dsPressable)
                .accessibilityIdentifier("goal.takeOut")
            }
        }
    }

    @ViewBuilder
    private func history(_ goal: SavingsGoal) -> some View {
        if !goal.entries.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("History")
                    .font(DS.Font.system(size: 13, weight: .semibold))
                    .foregroundStyle(DS.Colors.textSecondary)
                    .padding(.leading, 6)
                    .accessibilityAddTraits(.isHeader)
                VStack(spacing: 0) {
                    ForEach(goal.entries) { entry in
                        if entry.id != goal.entries.first?.id { RowSeparator(leadingInset: 16) }
                        SwipeToDeleteRow(rowID: entry.id, openRow: $openRow) {
                            await viewModel.deleteEntry(entry.id, goalId: goalId)
                        } content: {
                            entryRow(entry, goal)
                        }
                    }
                }
                .dsSurfaceCard(cornerRadius: DS.Radius.card)
                .clipShape(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
            }
        }
    }

    private func entryRow(_ entry: SavingsGoal.Entry, _ goal: SavingsGoal) -> some View {
        HStack {
            Text(Formatters.shortDate(entry.date))
                .foregroundStyle(DS.Colors.textSecondary)
            Spacer()
            Text((entry.amountMinor < 0 ? "−" : "+") + viewModel.money(Money.saturatedMagnitude(entry.amountMinor), goal))
                .monospacedDigit()
                .foregroundStyle(entry.amountMinor < 0 ? DS.Colors.textPrimary : DS.Colors.green)
        }
        .font(DS.Font.system(size: 15.5))
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Delete") { Task { await viewModel.deleteEntry(entry.id, goalId: goalId) } }
    }
}

struct GoalAmountView: View {
    let title: String
    let currency: Currency
    let limitMinor: Int?
    let latestDay: Date
    let onSave: (Int, Date) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var engine = CalculatorEngine()
    @State private var day: Date

    init(title: String, currency: Currency, limitMinor: Int?, latestDay: Date, onSave: @escaping (Int, Date) -> Void) {
        self.title = title
        self.currency = currency
        self.limitMinor = limitMinor
        self.latestDay = latestDay
        self.onSave = onSave
        _day = State(initialValue: latestDay)
    }

    private var amountMinor: Int { Money(validating: engine.committedValue, currency: currency)?.amountMinor ?? 0 }
    private var isTooMuch: Bool { limitMinor.map { amountMinor > $0 } ?? false }

    var body: some View {
        NavigationStack {
            ZStack {
                AuraBackground()
                VStack(spacing: 16) {
                    DatePicker("Date", selection: $day, in: ...latestDay, displayedComponents: .date)
                        .font(DS.Font.system(size: 17, weight: .medium))
                        .foregroundStyle(DS.Colors.textPrimary)
                        .tint(DS.Colors.accent)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .frame(minHeight: 56)
                        .dsSurfaceCard(cornerRadius: DS.Radius.field)
                    Spacer(minLength: 8)
                    HStack(alignment: .lastTextBaseline, spacing: 8) {
                        Text(engine.displayText(decimal: CalculatorEngine.decimalSeparator(for: currency)))
                            .font(DS.Font.system(size: 48, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(DS.Colors.textPrimary)
                            .minimumScaleFactor(0.5)
                            .lineLimit(1)
                        Text(CurrencyCatalog.symbol(for: currency))
                            .font(DS.Font.system(size: 22, weight: .bold, design: .rounded))
                            .foregroundStyle(DS.Colors.textTertiary)
                    }
                    if let limitMinor {
                        Text("You have \(Formatters.money(minor: limitMinor, currency: currency)) here")
                            .font(DS.Font.system(size: 14))
                            .monospacedDigit()
                            .foregroundStyle(isTooMuch ? DS.Colors.spent : DS.Colors.textSecondary)
                    }
                    Spacer(minLength: 8)
                    NumberPad(engine: $engine, decimalSeparator: CalculatorEngine.decimalSeparator(for: currency))
                    Button("Save") {
                        HapticsEngine.shared.saved()
                        onSave(amountMinor, day)
                        dismiss()
                    }
                    .buttonStyle(.dsPrimary)
                    .disabled(amountMinor <= 0 || isTooMuch)
                    .accessibilityIdentifier("goal.amount.save")
                }
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.vertical, 12)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .sheetCloseButton()
        }
    }
}

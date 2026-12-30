import SwiftUI

struct GoalFormView: View {
    private enum Mode: String, CaseIterable, Identifiable {
        case open = "No plan"
        case deadline = "By date"
        case monthly = "Monthly"
        var id: String { rawValue }
    }

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var icon: String
    @State private var colorHex: UInt32
    @State private var target: String
    @State private var monthly: String
    @State private var deadline: Date
    @State private var mode: Mode
    @State private var reminds: Bool
    @State private var reminderDay: Int
    @State private var reminderWasRefused = false
    @State private var confirmsDelete = false

    private let original: SavingsGoal
    private let isNew: Bool
    private let onDelete: (() -> Void)?
    private let onSave: (SavingsGoal) -> Void

    init(
        goal: SavingsGoal, isNew: Bool, onDelete: (() -> Void)? = nil, onSave: @escaping (SavingsGoal) -> Void
    ) {
        original = goal
        self.isNew = isNew
        self.onDelete = onDelete
        self.onSave = onSave
        func text(_ minor: Int) -> String {
            guard minor > 0 else { return "" }
            let currency = goal.target.currency
            return CalculatorEngine(magnitudeOf: Money(amountMinor: minor, currency: currency))
                .displayText(decimal: CalculatorEngine.decimalSeparator(for: currency))
        }
        _name = State(initialValue: goal.name)
        _icon = State(initialValue: goal.icon)
        _colorHex = State(initialValue: goal.colorHex)
        _target = State(initialValue: text(goal.target.amountMinor))
        var mode = Mode.open, monthly = 0
        var deadline = Calendar.current.date(byAdding: .month, value: 6, to: goal.createdAt) ?? goal.createdAt
        switch goal.plan {
        case .open: break
        case .deadline(let day): (mode, deadline) = (.deadline, day)
        case .monthly(let minor): (mode, monthly) = (.monthly, minor)
        }
        _mode = State(initialValue: isNew ? .deadline : mode)
        _monthly = State(initialValue: text(monthly))
        _deadline = State(initialValue: deadline)
        _reminds = State(initialValue: goal.reminderDay != nil)
        _reminderDay = State(initialValue: goal.reminderDay ?? 1)
    }

    private var currency: Currency { original.target.currency }
    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func minor(_ text: String) -> Int {
        ReceiptParser.parseAmount(text, currency: currency)?.amountMinor ?? 0
    }

    private var plan: SavingsGoal.Plan? {
        switch mode {
        case .open: .open
        case .deadline: .deadline(deadline)
        case .monthly: minor(monthly) > 0 ? .monthly(minor(monthly)) : nil
        }
    }

    private var result: SavingsGoal? {
        guard !trimmedName.isEmpty, minor(target) > 0, let plan else { return nil }
        var goal = original
        goal.name = trimmedName
        goal.icon = icon
        goal.colorHex = colorHex
        goal.target = Money(amountMinor: minor(target), currency: currency)
        goal.plan = plan
        goal.reminderDay = reminds ? reminderDay : nil
        return goal
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AuraBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        fields
                        planCard
                        if let result, mode != .open {
                            Text(GoalsViewModel.outlookText(result, now: Date(), calendar: .current))
                                .font(DS.Font.system(size: 14))
                                .monospacedDigit()
                                .foregroundStyle(DS.Colors.textSecondary)
                                .padding(.horizontal, 6)
                                .accessibilityIdentifier("goal.form.outlook")
                        }
                        reminderCard
                        IconColorPicker(icon: $icon, colorHex: $colorHex, icons: CatalogPresets.goalIcons)
                        if onDelete != nil {
                            Button { confirmsDelete = true } label: {
                                Text("Delete goal")
                                    .font(DS.Font.system(size: 15, weight: .medium))
                                    .foregroundStyle(DS.Colors.spent)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: DS.Size.iconButton)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, DS.Spacing.margin)
                    .padding(.top, 16)
                    .padding(.bottom, 32)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.immediately)
            }
            .navigationTitle(isNew ? "New goal" : "Edit goal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let result else { return }
                        HapticsEngine.shared.saved()
                        onSave(result)
                        dismiss()
                    }
                    .disabled(result == nil)
                    .accessibilityIdentifier("goal.form.save")
                }
            }
            .alert("Delete this goal?", isPresented: $confirmsDelete) {
                Button("Delete", role: .destructive) {
                    onDelete?()
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The goal and its history are removed. Your accounts and operations stay as they are.")
            }
        }
    }

    private var fields: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                CategoryAvatar(imageData: nil, icon: icon, colorHex: colorHex, size: 38, cornerRadius: nil)
                TextField("", text: $name, prompt: Text("What are you saving for?").foregroundStyle(DS.Colors.textTertiary))
                    .font(DS.Font.system(size: 17))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .accessibilityIdentifier("goal.form.name")
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 62)
            RowSeparator(leadingInset: 16)
            amountRow("Target", text: $target, identifier: "goal.form.target")
        }
        .dsSurfaceCard(cornerRadius: DS.Radius.card)
    }

    private func amountRow(_ title: String, text: Binding<String>, identifier: String) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(DS.Font.system(size: 17))
                .foregroundStyle(DS.Colors.textSecondary)
            TextField("", text: text, prompt: Text("0").foregroundStyle(DS.Colors.textTertiary))
                .font(DS.Font.system(size: 17))
                .monospacedDigit()
                .foregroundStyle(DS.Colors.textPrimary)
                .multilineTextAlignment(.trailing)
                .keyboardType(.decimalPad)
                .accessibilityLabel(title)
                .accessibilityIdentifier(identifier)
            Text(CurrencyCatalog.symbol(for: currency))
                .font(DS.Font.system(size: 17))
                .foregroundStyle(DS.Colors.textTertiary)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 56)
    }

    private var planCard: some View {
        VStack(spacing: 12) {
            Picker("Plan", selection: $mode) {
                ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            if mode == .deadline {
                DatePicker("Ready by", selection: $deadline, displayedComponents: .date)
                    .font(DS.Font.system(size: 17))
                    .foregroundStyle(DS.Colors.textSecondary)
                    .tint(DS.Colors.accent)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .frame(minHeight: 56)
                    .dsSurfaceCard(cornerRadius: DS.Radius.card)
            } else if mode == .monthly {
                amountRow("Each month", text: $monthly, identifier: "goal.form.monthly")
                    .dsSurfaceCard(cornerRadius: DS.Radius.card)
            }
        }
    }

    private var reminderCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(spacing: 0) {
                Toggle("Monthly reminder", isOn: Binding(get: { reminds }, set: setReminds))
                    .tint(DS.Colors.accent)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 56)
                if reminds {
                    RowSeparator(leadingInset: 16)
                    Stepper("On day \(reminderDay)", value: $reminderDay, in: 1...28)
                        .monospacedDigit()
                        .padding(.horizontal, 16)
                        .frame(minHeight: 56)
                }
            }
            .font(DS.Font.system(size: 17))
            .foregroundStyle(DS.Colors.textPrimary)
            .dsSurfaceCard(cornerRadius: DS.Radius.card)
            if reminderWasRefused {
                Text("Notifications are off for Rolyn. Turn them on in system Settings to get reminders.")
                    .font(DS.Font.system(size: 13))
                    .foregroundStyle(DS.Colors.spent)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 6)
            }
        }
    }

    private func setReminds(_ enabled: Bool) {
        reminds = enabled
        reminderWasRefused = false
        guard enabled else { return }
        Task {
            guard await !PaymentReminderScheduler.requestAuthorization() else { return }
            reminds = false
            reminderWasRefused = true
        }
    }
}

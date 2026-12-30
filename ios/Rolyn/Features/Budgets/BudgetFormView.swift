import SwiftUI

struct BudgetFormView: View {
    let deps: AppDependencies
    let targets: [BudgetTarget]
    let currency: Currency
    let editing: Budget?
    let onSave: (UUID, Int, Bool) -> Void
    let onDelete: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var categoryId: UUID?
    @State private var rollsOver = false
    @State private var engine = CalculatorEngine()
    @State private var isStepped = false
    @State private var history: SpendingHistory?
    @State private var confirmsDelete = false

    private var selected: BudgetTarget? {
        targets.first { $0.id == categoryId }
    }

    private var limitMinor: Int {
        Money(validating: engine.committedValue, currency: currency)?.amountMinor ?? 0
    }

    private var canSave: Bool { categoryId != nil && limitMinor > 0 }
    private var decimalSeparator: String { CalculatorEngine.decimalSeparator(for: currency) }

    private var limitText: String {
        let digits = engine.displayText(decimal: decimalSeparator)
        let symbol = CurrencyCatalog.symbol(for: currency)
        return Formatters.symbolLeads(currency) ? "\(symbol)\(digits)" : "\(digits)\u{00A0}\(symbol)"
    }

    private var minorUnit: Int {
        (0..<max(0, currency.minorUnitExponent)).reduce(1) { value, _ in value * 10 }
    }

    private var past: LimitHistory? {
        guard let history, let selected else { return nil }
        return LimitHistory(history, target: selected, currency: currency)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientLight(color: DS.Colors.accent)
                ViewThatFits(in: .vertical) {
                    content(plotHeight: LimitHistoryCard.plot, keyHeight: DS.Size.key)
                    content(plotHeight: LimitHistoryCard.shortPlot, keyHeight: DS.Size.key)
                    content(plotHeight: nil, keyHeight: DS.Size.key)
                    content(plotHeight: nil, keyHeight: DS.Size.compactKey)
                }
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.bottom, DS.Spacing.m)
            }
            .navigationTitle(editing == nil ? "New budget" : "Edit budget")
            .navigationBarTitleDisplayMode(.inline)
            .sheetCloseButton()
            .toolbar {
                if onDelete != nil {
                    ToolbarItem(placement: .primaryAction) {
                        Button { confirmsDelete = true } label: {
                            Image(systemName: "trash")
                                .font(DS.Font.system(size: DS.Size.iconGlyph, weight: .semibold))
                                .foregroundStyle(DS.Colors.textPrimary)
                        }
                        .accessibilityLabel("Delete budget")
                    }
                }
            }
            .onAppear(perform: restore)
            .task { history = try? await deps.spendingHistory(currency: currency) }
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

    private func content(plotHeight: CGFloat?, keyHeight: CGFloat) -> some View {
        VStack(spacing: DS.Spacing.m) {
            VStack(spacing: 0) {
                categoryPicker
                limit
            }
            Spacer(minLength: 0)
            if let past {
                LimitHistoryCard(past: past, limitMinor: limitMinor, plotHeight: plotHeight)
            }
            rolloverToggle
            EntryKeypad(keyHeight: keyHeight, decimalSeparator: decimalSeparator, hasOperations: false, onKey: press)
                .equatable()
            Button("Save", action: save)
                .buttonStyle(.dsPrimary)
                .disabled(!canSave)
        }
    }

    private var limit: some View {
        VStack(spacing: 0) {
            HStack(spacing: DS.Spacing.s) {
                stepper("minus", label: "Lower the limit", isEnabled: limitMinor > minorUnit) {
                    LimitStep.lowered(limitMinor, unit: minorUnit)
                }
                LimitFigure(text: limitText, valueMinor: limitMinor, rolls: isStepped)
                stepper("plus", label: "Raise the limit") {
                    LimitStep.raised(limitMinor, unit: minorUnit, averageMinor: past?.averageMinor)
                }
            }
            Text("Limit for each month")
                .font(DS.Font.role(.label))
                .foregroundStyle(DS.Colors.textSecondary)
        }
        .padding(.horizontal, DS.Spacing.m)
    }

    private func stepper(
        _ systemName: String, label: String, isEnabled: Bool = true, next: @escaping () -> Int
    ) -> some View {
        Button {
            HapticsEngine.shared.keyTap()
            isStepped = true
            engine = CalculatorEngine(magnitudeOf: Money(amountMinor: next(), currency: currency))
        } label: {
            Image(systemName: systemName)
                .font(DS.Font.role(.headline))
                .foregroundStyle(isEnabled ? DS.Colors.textPrimary : DS.Colors.textDisabled)
                .frame(width: DS.Size.iconButton, height: DS.Size.iconButton)
                .dsSurfaceCircle()
                .contentShape(Circle())
        }
        .buttonStyle(.dsPressable)
        .buttonRepeatBehavior(.enabled)
        .disabled(!isEnabled)
        .accessibilityLabel(label)
    }

    private var rolloverToggle: some View {
        Toggle(isOn: $rollsOver) {
            Text("Carry over what is left")
                .font(DS.Font.role(.body))
                .foregroundStyle(DS.Colors.textPrimary)
                .lineLimit(1)
        }
        .tint(DS.Colors.accent)
        .padding(.horizontal, DS.Spacing.m)
        .padding(.vertical, DS.Spacing.s)
        .dsSurfaceCard()
        .accessibilityHint("What is left is added to next month's limit")
        .accessibilityIdentifier("budget.rollover")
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
            HStack(spacing: DS.Spacing.s) {
                if let selected {
                    CategoryAvatar(
                        imageData: selected.imageData,
                        icon: selected.icon,
                        colorHex: selected.colorHex,
                        size: DS.Size.childIcon
                    )
                }
                Text(selected?.name ?? "Choose category")
                    .font(DS.Font.role(.headline))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(DS.Font.role(.tag))
                    .foregroundStyle(DS.Colors.textSecondary)
            }
            .frame(minHeight: DS.Size.iconButton)
            .contentShape(Rectangle())
        }
        .disabled(targets.isEmpty)
        .accessibilityLabel("Budget category")
        .accessibilityValue(selected?.name ?? "No category selected")
    }

    private func press(_ key: EntryKeypad.Key) {
        isStepped = false
        switch key {
        case .digit(let digit): engine.inputDigit(digit)
        case .comma: engine.inputComma()
        case .backspace: engine.backspace()
        case .operation(let operation): engine.apply(operation)
        }
    }

    private func save() {
        guard let categoryId else { return }
        HapticsEngine.shared.saved()
        onSave(categoryId, limitMinor, rollsOver)
        dismiss()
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

private struct LimitFigure: View {
    let text: String
    let valueMinor: Int
    let rolls: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Text(verbatim: " ")
            .font(DS.Font.role(.hero))
            .frame(maxWidth: .infinity)
            .overlay {
                Text(text)
                    .font(DS.Font.role(.hero))
                    .tracking(-1.6)
                    .monospacedDigit()
                    .foregroundStyle(valueMinor == 0 ? DS.Colors.textTertiary : DS.Colors.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
                    .contentTransition(rolls && !reduceMotion ? .numericText(value: Double(valueMinor)) : .identity)
                    .animation(rolls && !reduceMotion ? DS.Motion.quick : nil, value: text)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Limit")
            .accessibilityValue(text)
            .accessibilityIdentifier("budget.limit")
    }
}

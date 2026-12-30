import SwiftUI

struct PeriodPickerSheet: View {
    let selected: StatsPeriod
    /// Predict shares this sheet but has no use for "All time": `BalanceForecaster`
    /// already clamps the actual series to the last `maxHorizonDays` days and the
    /// forecast to the next `maxHorizonDays`, so "All time" rendered identically to
    /// a three-month window — it never showed more history, so Predict passes
    /// `false`. Statistics keeps the default.
    var allowsAllTime: Bool = true
    let onSelect: (StatsPeriod) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var settings = AppSettings.shared
    @State private var mode: CustomMode?
    @State private var showsPaywall = false

    private enum CustomMode: String, Identifiable {
        case range, month
        var id: String { rawValue }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AuraBackground()
                ScrollView {
                    VStack(spacing: 26) {
                        customCard
                        presetsCard
                        compareCard
                    }
                    .padding(.horizontal, DS.Spacing.margin)
                    .padding(.top, 12)
                    .padding(.bottom, 32)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle("Period")
            .navigationBarTitleDisplayMode(.inline)
            .sheetCloseButton()
            .sheet(isPresented: $showsPaywall) { ProPaywallView() }
            .sheet(item: $mode) { mode in
                switch mode {
                case .range:
                    CustomRangeSheet(initial: currentRange) { range in
                        onSelect(.custom(range))
                        dismiss()
                    }
                case .month:
                    MonthPickerSheet(initial: currentMonth) { year, month in
                        onSelect(.month(year: year, month: month))
                        dismiss()
                    }
                }
            }
        }
    }

    // MARK: - Custom

    private var customCard: some View {
        VStack(spacing: 0) {
            row(title: "Custom", isSelected: isCustomSelected, locked: !FreeTier.isPro()) { mode = .range }
            separator
            row(title: "Specific month", isSelected: isMonthSelected, locked: !FreeTier.isPro()) { mode = .month }
        }
        .dsSurfaceCard(cornerRadius: DS.Radius.card)
    }

    private var isCustomSelected: Bool {
        if case .custom = selected { return true }
        return false
    }

    private var isMonthSelected: Bool {
        if case .month = selected { return true }
        return false
    }

    private var currentRange: ClosedRange<Date> {
        if case .custom(let range) = selected { return range }
        let now = Date()
        let start = Calendar.current.date(byAdding: .day, value: -13, to: now) ?? now
        return start...now
    }

    private var currentMonth: (year: Int, month: Int) {
        if case .month(let year, let month) = selected { return (year, month) }
        let components = Calendar.current.dateComponents([.year, .month], from: Date())
        return (components.year ?? 2026, components.month ?? 1)
    }

    private var presets: [StatsPeriod] {
        allowsAllTime ? StatsPeriod.allCases : StatsPeriod.allCases.filter { $0 != .allTime }
    }

    private var presetsCard: some View {
        VStack(spacing: 0) {
            ForEach(Array(presets.enumerated()), id: \.element.id) { index, preset in
                if index > 0 { separator }
                row(title: preset.listTitle, isSelected: preset.id == selected.id, locked: !FreeTier.isPro() && !preset.isFree) {
                    onSelect(preset)
                    dismiss()
                }
            }
        }
        .dsSurfaceCard(cornerRadius: DS.Radius.card)
    }

    private var compareCard: some View {
        HStack {
            Text("Compare with previous period")
                .font(DS.Font.system(size: 17))
                .foregroundStyle(DS.Colors.textPrimary)
            Spacer()
            Toggle("", isOn: Binding(
                get: { settings.comparePeriods },
                set: { settings.comparePeriods = $0 }
            ))
            .labelsHidden()
            .tint(DS.Colors.leaf)
        }
        .padding(.horizontal, 20)
        .frame(height: 68)
        .dsSurfaceCard(cornerRadius: DS.Radius.card)
    }

    private func row(title: String, isSelected: Bool, locked: Bool = false, action: @escaping () -> Void) -> some View {
        Button {
            HapticsEngine.shared.keyTap()
            if locked { showsPaywall = true } else { action() }
        } label: {
            HStack {
                Text(title)
                    .font(DS.Font.system(size: 17))
                    .foregroundStyle(DS.Colors.textPrimary)
                if locked {
                    Image(systemName: "lock.fill")
                        .font(DS.Font.system(size: 13, weight: .semibold))
                        .foregroundStyle(DS.Colors.textSecondary)
                        .accessibilityLabel("Rolyn Pro")
                }
                Spacer()
                ZStack {
                    Color.clear
                        .frame(width: 34, height: 34)
                        .dsGlass(
                            in: Circle(),
                            interactive: true,
                            tint: isSelected ? DS.Colors.leafSoft : nil
                        )
                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(DS.Font.system(size: 15, weight: .bold))
                            .foregroundStyle(DS.Colors.textPrimary)
                    }
                }
            }
            .padding(.horizontal, 20)
            .frame(height: 68)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var separator: some View {
        DS.Colors.separator
            .frame(height: 1)
            .padding(.horizontal, 20)
    }
}

struct CustomRangeSheet: View {
    let initial: ClosedRange<Date>
    let onApply: (ClosedRange<Date>) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var from: Date
    @State private var to: Date

    init(initial: ClosedRange<Date>, onApply: @escaping (ClosedRange<Date>) -> Void) {
        self.initial = initial
        self.onApply = onApply
        _from = State(initialValue: initial.lowerBound)
        _to = State(initialValue: initial.upperBound)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AuraBackground()
                VStack(spacing: 16) {
                    DatePicker("From", selection: $from, displayedComponents: [.date])
                    DatePicker("To", selection: $to, displayedComponents: [.date])
                    Spacer()
                }
                .tint(DS.Colors.accent)
                .foregroundStyle(DS.Colors.textPrimary)
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.top, 20)
            }
            .navigationTitle("Custom range")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.tint(DS.Colors.textSecondary)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        let range = from <= to ? from...to : to...from
                        onApply(range)
                        dismiss()
                    }
                    .tint(DS.Colors.accent)
                }
            }
        }
        .presentationDetents([.height(260)])
    }
}

private struct MonthPickerSheet: View {
    let initial: (year: Int, month: Int)
    let onApply: (Int, Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var year: Int
    @State private var month: Int
    /// One identity for the year chips' and month cells' glass: the selection
    /// thumb morphs from chip to chip and cell to cell on tap.
    @Namespace private var selectionNamespace

    private static let monthNames = DateFormatter().standaloneMonthSymbols ?? [
        "January", "February", "March", "April", "May", "June",
        "July", "August", "September", "October", "November", "December",
    ]

    init(initial: (year: Int, month: Int), onApply: @escaping (Int, Int) -> Void) {
        self.initial = initial
        self.onApply = onApply
        _year = State(initialValue: initial.year)
        _month = State(initialValue: initial.month)
    }

    private var years: [Int] {
        let current = Calendar.current.component(.year, from: Date())
        return Array((current - 10)...(current + 1)).reversed()
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AuraBackground()
                VStack(spacing: 16) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        DSGlassGroup(spacing: 8) {
                            HStack(spacing: 8) {
                                ForEach(years, id: \.self) { value in
                                    Button {
                                        year = value
                                        HapticsEngine.shared.keyTap()
                                    } label: {
                                        Text(String(value))
                                            .font(DS.Font.system(size: 15, weight: .semibold))
                                            .foregroundStyle(DS.Colors.textPrimary)
                                            .padding(.horizontal, 16)
                                            .frame(height: 38)
                                            .dsGlassCapsuleID(
                                                "year-\(value)",
                                                in: selectionNamespace,
                                                active: value == year,
                                                tint: DS.Colors.leafSoft
                                            )
                                            .contentShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, DS.Spacing.margin)
                        }
                    }

                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                        ForEach(1...12, id: \.self) { value in
                            Button {
                                month = value
                                HapticsEngine.shared.keyTap()
                            } label: {
                                Text(Self.monthNames[value - 1].prefix(3).capitalized)
                                    .font(DS.Font.system(size: 15, weight: .semibold))
                                    .foregroundStyle(DS.Colors.textPrimary)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 48)
                                    .dsGlassID(
                                        "month-\(value)",
                                        in: selectionNamespace,
                                        shape: RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous),
                                        active: value == month,
                                        tint: DS.Colors.leafSoft
                                    )
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, DS.Spacing.margin)

                    Spacer()
                }
                .padding(.top, 16)
            }
            .navigationTitle("Choose month")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.tint(DS.Colors.textSecondary)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        onApply(year, month)
                        dismiss()
                    }
                    .tint(DS.Colors.accent)
                }
            }
        }
        .presentationDetents([.height(400)])
    }
}

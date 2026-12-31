import SwiftUI

struct OnboardingBillSheet: View {
    let bill: OnboardingDraft.Bill
    let isNew: Bool
    let currency: Currency
    let now: Date
    let firstWeekday: Int
    let onSave: (OnboardingDraft.Bill) -> Void
    let onRemove: () -> Void

    @State private var name: String
    @State private var entry: CalculatorEngine
    @State private var day: Int?
    @State private var picksDay = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Layout {
        static let height: CGFloat = 600
        static let amount: CGFloat = 72
    }

    init(
        bill: OnboardingDraft.Bill, isNew: Bool, currency: Currency, now: Date, firstWeekday: Int,
        onSave: @escaping (OnboardingDraft.Bill) -> Void, onRemove: @escaping () -> Void
    ) {
        self.bill = bill
        self.isNew = isNew
        self.currency = currency
        self.now = now
        self.firstWeekday = firstWeekday
        self.onSave = onSave
        self.onRemove = onRemove
        _name = State(initialValue: bill.name)
        _day = State(initialValue: isNew ? nil : bill.day)
        let money = Money(validating: bill.amount, currency: currency)
        _entry = State(initialValue: money.map { $0.amountMinor > 0 ? CalculatorEngine(magnitudeOf: $0) : .init() } ?? .init())
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var hasAmount: Bool { entry.committedValue > 0 }

    var body: some View {
        ZStack {
            DS.Colors.background.ignoresSafeArea()
            VStack(spacing: DS.Spacing.m) {
                header
                TypedAmount(entry: entry, currency: currency, role: .hero)
                    .frame(height: Layout.amount)
                    .contentShape(Rectangle())
                    .onTapGesture { show(day: false) }
                dayChip
                ZStack(alignment: .top) {
                    if picksDay {
                        UpcomingDays(now: now, firstWeekday: firstWeekday, day: $day)
                            .transition(.opacity)
                    } else {
                        EntryKeypad(
                            keyHeight: DS.Size.key,
                            decimalSeparator: CalculatorEngine.decimalSeparator(for: currency),
                            hasOperations: false,
                            onKey: { entry.press($0) }
                        )
                        .equatable()
                        .transition(.opacity)
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
                saveButton
            }
            .padding(.horizontal, DS.Spacing.margin)
            .padding(.vertical, DS.Spacing.m)
            .frame(maxWidth: OnboardingLayout.width)
        }
        .typesAmount { if !picksDay { entry.press($0) } }
        .presentationDetents([.height(Layout.height)])
        .presentationDragIndicator(.visible)
    }

    private var header: some View {
        HStack(spacing: DS.Spacing.s) {
            GlassIconButton(systemName: "xmark", label: "Close", identifier: "bill.close") { dismiss() }
            Group {
                if bill.kind == .other {
                    TextField("", text: $name, prompt: Text("What is it for?").foregroundStyle(DS.Colors.textTertiary))
                        .submitLabel(.done)
                        .accessibilityLabel("Name of the bill")
                        .accessibilityIdentifier("bill.name")
                } else {
                    Text(bill.name).accessibilityAddTraits(.isHeader)
                }
            }
            .font(DS.Font.role(.title))
            .foregroundStyle(DS.Colors.textPrimary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            if isNew {
                Color.clear.frame(width: DS.Size.iconButton, height: DS.Size.iconButton)
            } else {
                GlassIconButton(
                    systemName: "trash", label: "Remove", identifier: "bill.remove", tint: DS.Colors.spent
                ) {
                    onRemove()
                    dismiss()
                }
            }
        }
    }

    private var dayChip: some View {
        Button { show(day: !picksDay) } label: {
            EntryChip(systemName: "calendar", title: dayText)
        }
        .buttonStyle(.plain)
        .entryChipGlass()
        .accessibilityLabel("Due day")
        .accessibilityValue(dayText)
        .accessibilityIdentifier("bill.day")
    }

    private var dayText: String {
        guard let day else { return "Choose the day" }
        return "\(Formatters.shortDate(OnboardingDraft.nextDate(day: day, now: now, calendar: .current))), then every month"
    }

    private var saveButton: some View {
        Button(day == nil && !picksDay ? "Choose the day" : isNew ? "Add bill" : "Save") {
            HapticsEngine.shared.action()
            guard let day else { return show(day: true) }
            var updated = bill
            updated.name = trimmedName.isEmpty ? "Bill" : trimmedName
            updated.amount = entry.committedValue
            updated.day = day
            onSave(updated)
            dismiss()
        }
        .buttonStyle(.dsPrimary)
        .disabled(!hasAmount || (picksDay && day == nil))
        .keyboardShortcut(.defaultAction)
        .accessibilityIdentifier("bill.save")
    }

    private func show(day: Bool) {
        EntryBackdrop.endEditing()
        withAnimation(reduceMotion ? nil : DS.Motion.snappy) { picksDay = day }
    }
}

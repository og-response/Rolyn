import SwiftUI

struct OnboardingBills: View {
    @Bindable var model: OnboardingModel
    let monthEnd: Date?

    @State private var editing: OnboardingDraft.Bill?
    @State private var notificationsAreOff = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var currency: Currency { model.settings.mainCurrency }
    private var hasPayday: Bool { model.draft.paydayDay != nil }

    var body: some View {
        OnboardingPage(spacing: DS.Spacing.m) {
            OnboardingQuestion(
                title: hasPayday ? "Any bills before payday?" : "Any bills this month?",
                detail: "Rolyn sets them aside, so the rest is free to spend."
            )
            list
            if !model.draft.bills.isEmpty { reminders }
        } actions: {
            OnboardingContinue(model: model)
        }
        .animation(reduceMotion ? nil : DS.Motion.spring, value: model.draft.bills)
        .sheet(item: $editing) { bill in
            OnboardingBillSheet(
                bill: bill,
                isNew: !model.draft.bills.contains { $0.id == bill.id },
                currency: currency,
                now: model.now,
                firstWeekday: model.settings.firstWeekday,
                onSave: { model.draft.put($0) },
                onRemove: { model.draft.bills.removeAll { $0.id == bill.id } }
            )
        }
    }

    private var list: some View {
        VStack(spacing: 0) {
            ForEach(OnboardingDraft.BillKind.presets) { kind in
                if let bill = model.draft.bill(kind) { added(bill) } else { offer(kind) }
            }
            ForEach(model.draft.bills.filter { $0.kind == .other }) { added($0) }
            offer(.other)
        }
        .padding(.vertical, DS.Spacing.xs)
        .dsSurfaceCard()
    }

    private func offer(_ kind: OnboardingDraft.BillKind) -> some View {
        Button {
            HapticsEngine.shared.action()
            editing = OnboardingDraft.Bill(kind: kind, name: kind == .other ? "" : kind.title, amount: 0, day: 0)
        } label: {
            HStack(spacing: DS.Spacing.m) {
                CategoryAvatar(
                    icon: kind.icon, colorHex: OnboardingDraft.BillKind.colorHex, size: DS.Size.rowIcon, isQuiet: true
                )
                Text(kind.title)
                    .font(DS.Font.role(.body))
                    .foregroundStyle(DS.Colors.textPrimary)
                Spacer(minLength: DS.Spacing.s)
                Image(systemName: "plus")
                    .font(DS.Font.role(.label))
                    .foregroundStyle(DS.Colors.textSecondary)
            }
            .padding(.horizontal, DS.Spacing.m)
            .frame(minHeight: DS.Size.row)
            .contentShape(Rectangle())
        }
        .buttonStyle(.dsRow)
        .accessibilityLabel("Add \(kind.title)")
        .accessibilityIdentifier("onboarding.bill.\(kind.rawValue)")
    }

    private func added(_ bill: OnboardingDraft.Bill) -> some View {
        Button {
            HapticsEngine.shared.action()
            editing = bill
        } label: {
            HomeRow(
                title: bill.name,
                subtitle: dueText(bill),
                amountText: Formatters.money(
                    minor: -(Money(validating: bill.amount, currency: currency)?.amountMinor ?? 0), currency: currency
                ),
                amountColor: DS.Colors.textPrimary
            ) {
                CategoryAvatar(icon: bill.kind.icon, colorHex: OnboardingDraft.BillKind.colorHex, size: DS.Size.rowIcon)
            }
        }
        .buttonStyle(.dsRow)
        .accessibilityHint("Changes this bill")
        .accessibilityIdentifier("onboarding.added")
    }

    private func dueText(_ bill: OnboardingDraft.Bill) -> String {
        let date = OnboardingDraft.nextDate(day: bill.day, now: model.now, calendar: .current)
        let isBefore = monthEnd.map { date < $0 } ?? true
        let end = hasPayday ? "payday" : "this month"
        return "\(Formatters.shortDate(date)), \(isBefore ? "set aside" : "after \(end)")"
    }

    private var reminders: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.s) {
            Toggle(isOn: Binding(
                get: { model.settings.paymentReminders },
                set: { isOn in Task { notificationsAreOff = !(await model.setReminders(isOn)) } }
            )) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Remind me before each bill")
                        .font(DS.Font.role(.body))
                        .foregroundStyle(DS.Colors.textPrimary)
                    Text("\(model.settings.reminderLeadDays) days ahead, at 9 in the morning")
                        .font(DS.Font.role(.caption))
                        .foregroundStyle(DS.Colors.textTertiary)
                }
            }
            .tint(DS.Colors.Icon.green)
            .padding(.horizontal, DS.Spacing.m)
            .frame(minHeight: DS.Size.row)
            .dsSurfaceCard()
            .accessibilityIdentifier("onboarding.reminders")
            if notificationsAreOff {
                Text("Notifications are off for Rolyn. You can allow them in the Settings app.")
                    .font(DS.Font.role(.caption))
                    .foregroundStyle(DS.Colors.textSecondary)
                    .padding(.horizontal, DS.Spacing.m)
            }
        }
    }
}

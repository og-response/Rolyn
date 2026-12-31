import SwiftUI

struct OnboardingWelcome: View {
    let model: OnboardingModel
    let onOpen: () -> Void

    @State private var setAside = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let example: OnboardingDraft
    private let previews: [OnboardingPreview]

    init(model: OnboardingModel, onOpen: @escaping () -> Void) {
        self.model = model
        self.onOpen = onOpen
        let example = OnboardingDraft.example(now: model.now)
        self.example = example
        previews = (0...example.bills.count).compactMap { count in
            var draft = example
            draft.bills = Array(example.bills.prefix(count))
            return OnboardingPreview(
                draft: draft, currency: model.currency,
                periodSettings: model.settings.periodSettings, now: model.now
            )
        }
    }

    var body: some View {
        ViewThatFits(in: .vertical) {
            column(hasTrend: true)
            column(hasTrend: false)
            OnboardingScroll { column(hasTrend: false) }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .onboardingActions {
            if model.hasRecords {
                Button("Open Rolyn", action: onOpen)
                    .buttonStyle(.dsPrimary)
                    .accessibilityIdentifier("onboarding.open")
            } else {
                Button("Get started") {
                    HapticsEngine.shared.action()
                    Task { await model.next() }
                }
                .buttonStyle(.dsPrimary)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("onboarding.start")
                Button {
                    if model.isReplay { onOpen() } else { Task { await model.skip() } }
                } label: {
                    Text(model.isReplay ? "Close" : "Skip the questions")
                        .font(DS.Font.role(.label))
                        .foregroundStyle(DS.Colors.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: DS.Size.iconButton)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(model.isSaving)
                .accessibilityIdentifier(model.isReplay ? "onboarding.close" : "onboarding.skipAll")
            }
        }
        .task { await play() }
    }

    private var title: String {
        model.hasRecords ? "Your records are here" : "See what you can spend"
    }

    private var detail: String {
        if model.isReplay {
            return "Three questions make this number yours. This time it is only a look: nothing you enter is saved."
        }
        return model.hasRecords
            ? "Rolyn found your accounts, so there is nothing to set up."
            : "Three questions make this number yours. No account and no bank login: your records stay on your device and in your iCloud."
    }

    private func column(hasTrend: Bool) -> some View {
        VStack(spacing: DS.Spacing.m) {
            if previews.indices.contains(setAside) {
                let card = previews[setAside].card
                FreeToSpendFigure(card: card)
                if hasTrend {
                    FreeToSpendTrend(card: card)
                        .accessibilityHidden(true)
                }
            }
            VStack(spacing: DS.Spacing.m) {
                sum
                OnboardingQuestion(title: title, detail: detail)
            }
            .padding(.horizontal, DS.Spacing.margin)
            .frame(maxWidth: OnboardingLayout.width)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, DS.Spacing.l)
        .padding(.bottom, DS.Spacing.s)
        .animation(reduceMotion ? nil : DS.Motion.spring, value: setAside)
    }

    private var sum: some View {
        VStack(spacing: DS.Spacing.s) {
            HomeSectionHeader(title: "How it is counted", detail: "Example")
            VStack(spacing: 0) {
                row(title: example.wallet.title, subtitle: "What you have now", minor: minor(example.balance),
                    icon: example.wallet.icon, colorHex: example.wallet.colorHex)
                ForEach(Array(example.bills.enumerated()), id: \.element.id) { index, bill in
                    row(title: bill.name, subtitle: "Set aside until \(due(bill))", minor: -minor(bill.amount),
                        icon: bill.kind.icon, colorHex: OnboardingDraft.BillKind.colorHex)
                        .opacity(index < setAside ? 1 : 0)
                }
            }
            .padding(.vertical, DS.Spacing.xs)
            .dsSurfaceCard()
        }
        .accessibilityElement(children: .combine)
    }

    private func row(title: String, subtitle: String, minor: Int, icon: String, colorHex: UInt32) -> some View {
        HomeRow(
            title: title, subtitle: subtitle,
            amountText: Formatters.money(minor: minor, currency: model.currency),
            amountColor: DS.Colors.textPrimary
        ) {
            CategoryAvatar(icon: icon, colorHex: colorHex, size: DS.Size.rowIcon)
        }
    }

    private func minor(_ amount: Decimal) -> Int {
        Money(validating: amount, currency: model.currency)?.amountMinor ?? 0
    }

    private func due(_ bill: OnboardingDraft.Bill) -> String {
        Formatters.shortDate(OnboardingDraft.nextDate(day: bill.day, now: model.now, calendar: .current))
    }

    private func play() async {
        guard setAside == 0 else { return }
        guard !reduceMotion else {
            setAside = example.bills.count
            return
        }
        for count in 1...example.bills.count {
            try? await Task.sleep(for: .milliseconds(count == 1 ? 900 : 600))
            guard !Task.isCancelled else { return }
            setAside = count
        }
    }
}

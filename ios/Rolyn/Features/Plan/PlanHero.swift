import SwiftUI

struct PlanHero: View {
    let title: String
    let amountText: String
    let amountMinor: Int
    let caption: Text

    var body: some View {
        VStack(spacing: DS.Spacing.xs) {
            Text(title)
                .font(DS.Font.role(.label))
                .foregroundStyle(DS.Colors.textSecondary)
            HeroAmount(text: amountText, valueMinor: amountMinor)
            caption
                .font(DS.Font.role(.label))
                .monospacedDigit()
                .foregroundStyle(DS.Colors.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .fadesUnderHeader()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("plan.hero")
    }
}

struct PlanPace: View {
    let overview: BudgetsViewModel.Overview
    let pace: Double

    var body: some View {
        VStack(spacing: DS.Spacing.s) {
            if !overview.isOver { today }
            PaceBar(
                ratio: overview.ratio,
                overshoot: overview.overshoot,
                dueRatio: overview.dueRatio,
                isOver: overview.isOver,
                pace: pace,
                height: DS.Size.heroBar
            )
            HStack(spacing: DS.Spacing.s) {
                Text(overview.usedText)
                    .foregroundStyle(DS.Colors.textSecondary)
                Spacer(minLength: 0)
                if let paceText = overview.paceText {
                    Text(paceText)
                        .foregroundStyle(overview.isAheadOfPace ? DS.Colors.textPrimary : DS.Colors.textSecondary)
                }
            }
            .font(DS.Font.role(.caption))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
        .accessibilityElement(children: .combine)
    }

    private var today: some View {
        Text(verbatim: " ")
            .font(DS.Font.role(.caption))
            .frame(maxWidth: .infinity)
            .overlay {
                GeometryReader { proxy in
                    let center = PaceBar.tickCenter(pace: pace, width: proxy.size.width)
                    Text("Today")
                        .font(DS.Font.role(.caption).weight(.semibold))
                        .foregroundStyle(DS.Colors.textPrimary)
                        .fixedSize()
                        .alignmentGuide(.leading) { label in
                            -min(max(center - label.width / 2, 0), proxy.size.width - label.width)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .accessibilityHidden(true)
    }
}

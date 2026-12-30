import SwiftUI
import WidgetKit

struct BudgetWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKind.budget, provider: SnapshotProvider()) { entry in
            BudgetWidgetView(entry: entry)
        }
        .configurationDisplayName("Budget")
        .description("How much of this month's budget you've used.")
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .accessoryCircular,
            .accessoryInline
        ])
    }
}

struct BudgetWidgetView: View {
    var entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if WidgetPrivacyState.isAppLockEnabled { LockedWidgetView() }
            else { content.privacySensitive() }
        }
            .containerBackground(for: .widget) {
                WidgetChrome.background
            }
    }

    @ViewBuilder
    private var content: some View {
        if let budget = entry.snapshot?.budget {
            switch family {
            case .accessoryCircular:
                Gauge(value: budget.ratio) {
                    Image(systemName: "chart.pie.fill")
                } currentValueLabel: {
                    Text(budget.percentText)
                        .figure(size: 15)
                }
                .gaugeStyle(.accessoryCircularCapacity)
                .tint(WidgetChrome.color(for: budget.status))
                .widgetAccentable()
            case .accessoryInline:
                Label("Budget \(budget.percentText)", systemImage: "chart.pie.fill")
                    .font(WidgetChrome.font(size: 15, weight: .semibold))
            case .systemMedium:
                medium(budget)
            default:
                small(budget)
            }
        } else {
            empty
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: "chart.pie")
                .font(WidgetChrome.font(size: 20, weight: .semibold))
                .foregroundStyle(WidgetChrome.accent)
            Spacer(minLength: 0)
            Text("Set a budget")
                .font(WidgetChrome.font(size: 16, weight: .semibold))
                .foregroundStyle(WidgetChrome.textPrimary)
            Text("Track a category limit to watch it here.")
                .font(WidgetChrome.font(size: 12))
                .foregroundStyle(WidgetChrome.textSecondary)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func small(_ budget: WidgetSnapshot.BudgetSlice) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Budget")
                .font(WidgetChrome.font(size: 13, weight: .medium))
                .foregroundStyle(WidgetChrome.textSecondary)
            BudgetRing(ratio: budget.ratio, color: WidgetChrome.color(for: budget.status), label: budget.percentText)
                .frame(width: 72, height: 72)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            VStack(alignment: .leading, spacing: 2) {
                Text(budget.remainingText)
                    .figure(size: 14)
                    .foregroundStyle(remainingColor(budget))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(budget.caption)
                    .font(WidgetChrome.font(size: 12))
                    .foregroundStyle(WidgetChrome.textTertiary)
            }
        }
    }

    private func medium(_ budget: WidgetSnapshot.BudgetSlice) -> some View {
        HStack(spacing: 18) {
            BudgetRing(ratio: budget.ratio, color: WidgetChrome.color(for: budget.status), label: budget.percentText)
                .frame(width: 82, height: 82)
            VStack(alignment: .leading, spacing: 5) {
                Text("Budget")
                    .font(WidgetChrome.font(size: 13, weight: .medium))
                    .foregroundStyle(WidgetChrome.textSecondary)
                Text(budget.remainingText)
                    .figure(size: 20)
                    .foregroundStyle(remainingColor(budget))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(budget.caption)
                    .font(WidgetChrome.font(size: 12))
                    .foregroundStyle(WidgetChrome.textTertiary)
            }
            Spacer(minLength: 0)
        }
    }

    private func remainingColor(_ budget: WidgetSnapshot.BudgetSlice) -> Color {
        budget.ratio >= 1 ? WidgetChrome.spent : WidgetChrome.textPrimary
    }
}

private struct BudgetRing: View {
    var ratio: Double
    var color: Color
    var label: String

    var body: some View {
        ZStack {
            Circle()
                .stroke(WidgetChrome.card, lineWidth: 9)
            Circle()
                .trim(from: 0, to: max(0.001, ratio))
                .stroke(color, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(label)
                .figure(size: 18)
                .foregroundStyle(WidgetChrome.textPrimary)
                .minimumScaleFactor(0.6)
        }
    }
}

#Preview(as: .systemSmall) {
    BudgetWidget()
} timeline: {
    SnapshotEntry(date: Date(), snapshot: .placeholder)
}

#Preview(as: .systemMedium) {
    BudgetWidget()
} timeline: {
    SnapshotEntry(date: Date(), snapshot: .placeholder)
}

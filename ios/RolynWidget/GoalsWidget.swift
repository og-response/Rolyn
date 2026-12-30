import SwiftUI
import WidgetKit

struct GoalsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKind.goals, provider: SnapshotProvider()) { entry in
            GoalsWidgetView(entry: entry)
                .widgetURL(WidgetLink.goals)
        }
        .configurationDisplayName("Goals")
        .description("How close your savings goals are.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular])
    }
}

struct GoalsWidgetView: View {
    var entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if WidgetPrivacyState.isAppLockEnabled { LockedWidgetView() }
            else { content.privacySensitive() }
        }
        .containerBackground(for: .widget) { WidgetChrome.background }
    }

    @ViewBuilder
    private var content: some View {
        if let goals = entry.snapshot?.goals, let first = goals.first {
            switch family {
            case .accessoryCircular:
                Gauge(value: first.ratio) {
                    Image(systemName: first.icon)
                } currentValueLabel: {
                    Text(first.percentText).figure(size: 15)
                }
                .gaugeStyle(.accessoryCircularCapacity)
                .widgetAccentable()
            case .systemMedium:
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(goals.prefix(3)) { row($0) }
                    Spacer(minLength: 0)
                }
            default:
                small(first)
            }
        } else {
            empty
        }
    }

    private func small(_ goal: WidgetSnapshot.GoalSlice) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            icon(goal, size: 34)
            Spacer(minLength: 0)
            Text(goal.percentText)
                .figure(size: 28)
                .foregroundStyle(WidgetChrome.textPrimary)
            Text(goal.name)
                .font(WidgetChrome.font(size: 13, weight: .medium))
                .foregroundStyle(WidgetChrome.textPrimary)
                .lineLimit(1)
            bar(goal.ratio)
            Text(goal.savedText)
                .font(WidgetChrome.font(size: 12))
                .foregroundStyle(WidgetChrome.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ goal: WidgetSnapshot.GoalSlice) -> some View {
        HStack(spacing: 10) {
            icon(goal, size: 28)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(goal.name)
                        .font(WidgetChrome.font(size: 13, weight: .medium))
                        .foregroundStyle(WidgetChrome.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    Text(goal.percentText)
                        .figure(size: 13)
                        .foregroundStyle(WidgetChrome.textPrimary)
                }
                bar(goal.ratio)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func icon(_ goal: WidgetSnapshot.GoalSlice, size: CGFloat) -> some View {
        Image(systemName: goal.icon)
            .font(WidgetChrome.font(size: size * 0.45, weight: .semibold))
            .foregroundStyle(WidgetChrome.glyph(onHex: goal.colorHex))
            .frame(width: size, height: size)
            .background(WidgetChrome.color(hex: goal.colorHex), in: Circle())
            .accessibilityHidden(true)
    }

    private func bar(_ ratio: Double) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(WidgetChrome.card)
                Capsule().fill(WidgetChrome.leaf)
                    .frame(width: max(ratio > 0 ? 5 : 0, proxy.size.width * ratio))
            }
        }
        .frame(height: 5)
        .accessibilityHidden(true)
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: "flag.checkered")
                .font(WidgetChrome.font(size: 20, weight: .semibold))
                .foregroundStyle(WidgetChrome.accent)
            Spacer(minLength: 0)
            Text("Add a goal")
                .font(WidgetChrome.font(size: 16, weight: .semibold))
                .foregroundStyle(WidgetChrome.textPrimary)
            Text("Open Rolyn and choose what to save for.")
                .font(WidgetChrome.font(size: 12))
                .foregroundStyle(WidgetChrome.textSecondary)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#Preview(as: .systemSmall) {
    GoalsWidget()
} timeline: {
    SnapshotEntry(date: Date(), snapshot: .placeholder)
}

#Preview(as: .systemMedium) {
    GoalsWidget()
} timeline: {
    SnapshotEntry(date: Date(), snapshot: .placeholder)
}

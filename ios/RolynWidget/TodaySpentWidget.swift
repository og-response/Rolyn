import SwiftUI
import WidgetKit

struct TodaySpentWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKind.today, provider: SnapshotProvider()) { entry in
            TodaySpentWidgetView(entry: entry)
        }
        .configurationDisplayName("Today")
        .description("What you've spent today and how it tracks your daily pace.")
        .supportedFamilies([
            .systemSmall,
            .accessoryRectangular,
            .accessoryInline
        ])
    }
}

struct TodaySpentWidgetView: View {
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

    private var paceColor: Color {
        (entry.snapshot?.todayOverPace ?? false) ? WidgetChrome.spent : WidgetChrome.green
    }

    @ViewBuilder
    private var content: some View {
        if let snapshot = entry.snapshot {
            switch family {
            case .accessoryInline:
                Label(snapshot.todaySpentText, systemImage: "cart")
                    .font(WidgetChrome.font(size: 15, weight: .semibold))
            case .accessoryRectangular:
                rectangular(snapshot)
            default:
                small(snapshot)
            }
        } else {
            empty
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Today")
                .font(WidgetChrome.font(size: 13, weight: .medium))
                .foregroundStyle(WidgetChrome.textSecondary)
            Text("Open Rolyn to start tracking today.")
                .font(WidgetChrome.font(size: 14, weight: .semibold))
                .foregroundStyle(WidgetChrome.textPrimary)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
    }

    private func rectangular(_ snapshot: WidgetSnapshot) -> some View {
        AccessoryFigure(title: "Today", value: snapshot.todaySpentText, caption: snapshot.todayCaption)
    }

    private func small(_ snapshot: WidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Today")
                .font(WidgetChrome.font(size: 13, weight: .medium))
                .foregroundStyle(WidgetChrome.textSecondary)
            Text(snapshot.todaySpentText)
                .figure(size: 30)
                .foregroundStyle(WidgetChrome.textPrimary)
                .minimumScaleFactor(0.5)
                .lineLimit(1)
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                Image(systemName: snapshot.todayOverPace ? "arrow.up.right" : "arrow.down.right")
                Text(snapshot.todayCaption)
                    .minimumScaleFactor(0.8)
                    .lineLimit(2)
            }
            .font(WidgetChrome.font(size: 12, weight: .semibold))
            .foregroundStyle(paceColor)
        }
    }
}

#Preview(as: .systemSmall) {
    TodaySpentWidget()
} timeline: {
    SnapshotEntry(date: Date(), snapshot: .placeholder)
}

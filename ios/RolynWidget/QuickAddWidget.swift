import SwiftUI
import WidgetKit

struct QuickAddWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKind.quickAdd, provider: QuickAddProvider()) { _ in
            QuickAddWidgetView()
        }
        .configurationDisplayName("Quick Add")
        .description("Jump straight to a new transaction.")
        .supportedFamilies([.systemSmall, .accessoryCircular])
    }
}

struct QuickAddEntry: TimelineEntry {
    let date: Date
}

/// No data to track — the tile is a shortcut. One entry, never refreshed.
struct QuickAddProvider: TimelineProvider {
    func placeholder(in context: Context) -> QuickAddEntry { QuickAddEntry(date: Date()) }

    func getSnapshot(in context: Context, completion: @escaping (QuickAddEntry) -> Void) {
        completion(QuickAddEntry(date: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<QuickAddEntry>) -> Void) {
        completion(Timeline(entries: [QuickAddEntry(date: Date())], policy: .never))
    }
}

struct QuickAddWidgetView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        content
            .widgetURL(WidgetLink.addExpense)
            .containerBackground(for: .widget) {
                WidgetChrome.background
            }
    }

    @ViewBuilder
    private var content: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "plus")
                    .font(WidgetChrome.font(size: 22, weight: .semibold))
            }
            .widgetAccentable()
        default:
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: "plus")
                    .font(WidgetChrome.font(size: 26, weight: .semibold))
                    .foregroundStyle(WidgetChrome.onForest)
                    .frame(width: 52, height: 52)
                    .background(WidgetChrome.forest, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                Spacer(minLength: 0)
                Text("Add expense")
                    .font(WidgetChrome.font(size: 16, weight: .semibold))
                    .foregroundStyle(WidgetChrome.textPrimary)
                Text("Tap to log a transaction")
                    .font(WidgetChrome.font(size: 12))
                    .foregroundStyle(WidgetChrome.textSecondary)
            }
        }
    }
}

#Preview(as: .systemSmall) {
    QuickAddWidget()
} timeline: {
    QuickAddEntry(date: Date())
}

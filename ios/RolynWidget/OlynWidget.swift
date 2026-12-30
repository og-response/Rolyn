import SwiftUI
import WidgetKit

struct OlynWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKind.olyn, provider: OlynWidgetProvider()) { _ in
            OlynWidgetView()
        }
        .configurationDisplayName("Ask Olyn")
        .description("Talk or type to Olyn: log an expense or ask about your money.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }
}

struct OlynWidgetEntry: TimelineEntry {
    let date: Date
}

struct OlynWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> OlynWidgetEntry { OlynWidgetEntry(date: Date()) }

    func getSnapshot(in context: Context, completion: @escaping (OlynWidgetEntry) -> Void) {
        completion(OlynWidgetEntry(date: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<OlynWidgetEntry>) -> Void) {
        completion(Timeline(entries: [OlynWidgetEntry(date: Date())], policy: .never))
    }
}

struct OlynWidgetView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        content
            .containerBackground(for: .widget) { WidgetChrome.background }
    }

    @ViewBuilder
    private var content: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "mic.fill")
                    .font(WidgetChrome.font(size: 22, weight: .semibold))
            }
            .widgetAccentable()
            .widgetURL(WidgetLink.olynVoice)
        case .accessoryRectangular:
            HStack(spacing: 8) {
                Image(systemName: "mic.fill")
                    .font(WidgetChrome.font(size: 18, weight: .semibold))
                    .widgetAccentable()
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ask Olyn").font(WidgetChrome.font(size: 15, weight: .semibold))
                    Text("Say “coffee 15”").font(WidgetChrome.font(size: 12))
                }
                Spacer(minLength: 0)
            }
            .widgetURL(WidgetLink.olynVoice)
        case .systemMedium:
            HStack(spacing: 12) {
                Link(destination: WidgetLink.olynVoice) {
                    action(icon: "mic.fill", title: "Speak", subtitle: "“Coffee 15”", filled: true)
                }
                Link(destination: WidgetLink.olyn) {
                    action(icon: "text.bubble.fill", title: "Type", subtitle: "Ask about money", filled: false)
                }
            }
        default:
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: "mic.fill")
                    .font(WidgetChrome.font(size: 24, weight: .semibold))
                    .foregroundStyle(WidgetChrome.onForest)
                    .frame(width: 52, height: 52)
                    .background(WidgetChrome.forest, in: Circle())
                Spacer(minLength: 0)
                Text("Ask Olyn")
                    .font(WidgetChrome.font(size: 16, weight: .semibold))
                    .foregroundStyle(WidgetChrome.textPrimary)
                Text("Tap and say “coffee 15”")
                    .font(WidgetChrome.font(size: 12))
                    .foregroundStyle(WidgetChrome.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .widgetURL(WidgetLink.olynVoice)
        }
    }

    private func action(icon: String, title: LocalizedStringKey, subtitle: LocalizedStringKey, filled: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Image(systemName: icon)
                .font(WidgetChrome.font(size: 20, weight: .semibold))
                .foregroundStyle(filled ? WidgetChrome.onForest : WidgetChrome.forest)
                .frame(width: 44, height: 44)
                .background(filled ? WidgetChrome.forest : WidgetChrome.pill, in: Circle())
            Spacer(minLength: 0)
            Text(title)
                .font(WidgetChrome.font(size: 16, weight: .semibold))
                .foregroundStyle(WidgetChrome.textPrimary)
            Text(subtitle)
                .font(WidgetChrome.font(size: 12))
                .foregroundStyle(WidgetChrome.textSecondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(WidgetChrome.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

#Preview(as: .systemMedium) {
    OlynWidget()
} timeline: {
    OlynWidgetEntry(date: Date())
}

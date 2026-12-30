import AppIntents
import SwiftUI
import WidgetKit

struct LogQuickTemplateIntent: AppIntent {
    static let title: LocalizedStringResource = "Log a quick expense"
    static let isDiscoverable = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @Parameter(title: "Quick expense") var templateId: String

    init() {}
    init(templateId: UUID) { self.templateId = templateId.uuidString }

    func perform() async throws -> some IntentResult {
        guard let tile = WidgetSnapshotStore.load()?.quickTemplates?.first(where: { $0.id.uuidString == templateId }),
              QuickTemplateTap.log(tile, now: Date()) else { throw QuickTemplateIntentError() }
        return .result()
    }
}

struct UndoQuickTemplateIntent: AppIntent {
    static let title: LocalizedStringResource = "Undo a quick expense"
    static let isDiscoverable = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @Parameter(title: "Expense") var expenseId: String

    init() {}
    init(expenseId: UUID) { self.expenseId = expenseId.uuidString }

    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: expenseId) { QuickExpenseQueue.acknowledge(ids: [id]) }
        QuickTemplateTap.clear()
        return .result()
    }
}

private struct QuickTemplateIntentError: Error, LocalizedError {
    var errorDescription: String? { "Couldn't log this expense. Open Rolyn and try again." }
}

struct QuickTemplatesEntry: TimelineEntry {
    let date: Date
    let tiles: [QuickTemplateTile]
    let undoable: QuickTemplateTap?
}

struct QuickTemplatesProvider: TimelineProvider {
    func placeholder(in context: Context) -> QuickTemplatesEntry {
        QuickTemplatesEntry(date: Date(), tiles: WidgetSnapshot.placeholder.quickTemplates ?? [], undoable: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (QuickTemplatesEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : entry(Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<QuickTemplatesEntry>) -> Void) {
        let current = entry(Date())
        var entries = [current]
        if let tap = current.undoable {
            entries.append(QuickTemplatesEntry(date: tap.at.addingTimeInterval(QuickTemplateTap.undoWindow), tiles: current.tiles, undoable: nil))
        }
        completion(Timeline(entries: entries, policy: .never))
    }

    private func entry(_ date: Date) -> QuickTemplatesEntry {
        QuickTemplatesEntry(
            date: date, tiles: WidgetSnapshotStore.load()?.quickTemplates ?? [],
            undoable: QuickTemplateTap.undoable(now: date, pending: QuickExpenseQueue.load())
        )
    }
}

struct QuickTemplatesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKind.quickTemplates, provider: QuickTemplatesProvider()) { entry in
            QuickTemplatesWidgetView(entry: entry)
        }
        .configurationDisplayName("Quick Expenses")
        .description("Log an expense you repeat with one tap.")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}

struct QuickTemplatesWidgetView: View {
    var entry: QuickTemplatesEntry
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
        if entry.tiles.isEmpty {
            empty
        } else {
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach(Array(stride(from: 0, to: entry.tiles.count, by: 2)), id: \.self) { index in
                    GridRow {
                        tile(entry.tiles[index])
                            .gridCellColumns(index + 1 < entry.tiles.count ? 1 : 2)
                        if index + 1 < entry.tiles.count { tile(entry.tiles[index + 1]) }
                    }
                }
            }
            .padding(10)
        }
    }

    @ViewBuilder
    private func tile(_ tile: QuickTemplateTile) -> some View {
        if let tap = entry.undoable, tap.templateId == tile.id {
            Button(intent: UndoQuickTemplateIntent(expenseId: tap.expenseId)) {
                label(icon: "arrow.uturn.backward", title: "Added", value: "Undo", tint: WidgetChrome.leaf)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(tile.name) added. Undo")
        } else {
            Button(intent: LogQuickTemplateIntent(templateId: tile.id)) {
                label(icon: tile.icon, title: tile.name, value: tile.amountText, tint: WidgetChrome.color(hex: tile.colorHex))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Log \(tile.name), \(tile.amountText)")
        }
    }

    private func label(icon: String, title: String, value: String, tint: Color) -> some View {
        let isSmall = family == .systemSmall
        let layout = isSmall ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3)) : AnyLayout(HStackLayout(spacing: 9))
        return layout {
            glyph(icon)
                .font(WidgetChrome.font(size: isSmall ? 13 : 15, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: isSmall ? 18 : 24, height: isSmall ? 18 : 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(WidgetChrome.font(size: 12, weight: .medium))
                    .foregroundStyle(WidgetChrome.textSecondary)
                Text(value)
                    .figure(size: isSmall ? 14 : 16)
                    .foregroundStyle(WidgetChrome.textPrimary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, isSmall ? 9 : 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(WidgetChrome.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func glyph(_ icon: String) -> some View {
        if UIImage(systemName: icon) != nil { Image(systemName: icon) } else { Text(icon) }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: "bolt.fill")
                .font(WidgetChrome.font(size: 20, weight: .semibold))
                .foregroundStyle(WidgetChrome.accent)
            Spacer(minLength: 0)
            Text("Add a quick expense")
                .font(WidgetChrome.font(size: 16, weight: .semibold))
                .foregroundStyle(WidgetChrome.textPrimary)
            Text("Tap to choose what you log most.")
                .font(WidgetChrome.font(size: 12))
                .foregroundStyle(WidgetChrome.textSecondary)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .widgetURL(WidgetLink.quickExpenses)
    }
}

#Preview(as: .systemSmall) {
    QuickTemplatesWidget()
} timeline: {
    QuickTemplatesEntry(date: Date(), tiles: WidgetSnapshot.placeholder.quickTemplates ?? [], undoable: nil)
}

#Preview(as: .systemMedium) {
    QuickTemplatesWidget()
} timeline: {
    QuickTemplatesEntry(date: Date(), tiles: WidgetSnapshot.placeholder.quickTemplates ?? [], undoable: nil)
}

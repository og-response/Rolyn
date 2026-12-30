import SwiftUI
import WidgetKit

struct BalanceWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKind.balance, provider: BalanceTimelineProvider()) { entry in
            BalanceWidgetView(entry: entry)
        }
        .configurationDisplayName("Balance")
        .description("Your Rolyn balance, income and spending.")
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .accessoryRectangular,
            .accessoryInline
        ])
    }
}

struct BalanceEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
}

struct BalanceTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> BalanceEntry {
        BalanceEntry(date: Date(), snapshot: .placeholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (BalanceEntry) -> Void) {
        completion(BalanceEntry(date: Date(), snapshot: WidgetSnapshotStore.load() ?? .placeholder))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<BalanceEntry>) -> Void) {
        let entry = BalanceEntry(date: Date(), snapshot: WidgetSnapshotStore.load())
        let refresh = Calendar.current.date(byAdding: .minute, value: 15, to: Date()) ?? Date()
        completion(Timeline(entries: [entry], policy: .after(refresh)))
    }
}

struct BalanceWidgetView: View {
    var entry: BalanceEntry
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
        if let snapshot = entry.snapshot {
            switch family {
            case .systemMedium:
                medium(snapshot)
            case .accessoryRectangular:
                rectangular(snapshot)
            case .accessoryInline:
                Label(snapshot.balanceText, systemImage: "creditcard")
                    .font(WidgetChrome.font(size: 15, weight: .semibold))
            default:
                small(snapshot)
            }
        } else {
            empty
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Rolyn")
                .font(WidgetChrome.font(size: 13, weight: .semibold))
                .foregroundStyle(WidgetChrome.textSecondary)
            Text("Open the app to see your balance")
                .font(WidgetChrome.font(size: 15, weight: .semibold))
                .foregroundStyle(WidgetChrome.textPrimary)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func rectangular(_ snapshot: WidgetSnapshot) -> some View {
        AccessoryFigure(title: snapshot.title, value: snapshot.balanceText, caption: "Spent \(snapshot.spentText)")
    }

    private func small(_ snapshot: WidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(snapshot.title)
                .font(WidgetChrome.font(size: 13, weight: .medium))
                .foregroundStyle(WidgetChrome.textSecondary)
                .lineLimit(1)
            balanceLine(snapshot, wholeSize: 28, fractionSize: 16)
            Spacer(minLength: 0)
            HStack {
                Label(snapshot.spentText, systemImage: "arrow.up.right")
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .figure(size: 12)
            .foregroundStyle(WidgetChrome.textPrimary)
        }
    }

    private func medium(_ snapshot: WidgetSnapshot) -> some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(snapshot.title)
                    .font(WidgetChrome.font(size: 13, weight: .medium))
                    .foregroundStyle(WidgetChrome.textSecondary)
                    .lineLimit(1)
                balanceLine(snapshot, wholeSize: 32, fractionSize: 18)
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Income")
                            .font(WidgetChrome.font(size: 12, weight: .medium))
                            .foregroundStyle(WidgetChrome.textSecondary)
                        Text(snapshot.incomeText)
                            .figure(size: 13)
                            .foregroundStyle(WidgetChrome.green)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Spent")
                            .font(WidgetChrome.font(size: 12, weight: .medium))
                            .foregroundStyle(WidgetChrome.textSecondary)
                        Text(snapshot.spentText)
                            .figure(size: 13)
                            .foregroundStyle(WidgetChrome.textPrimary)
                    }
                }
            }
            Spacer(minLength: 0)
            WidgetSparkline(values: snapshot.chartValues)
                .frame(width: 92, height: 56)
        }
    }

    private func balanceLine(_ snapshot: WidgetSnapshot, wholeSize: CGFloat, fractionSize: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 1) {
            Text(snapshot.balanceWhole)
                .figure(size: wholeSize)
            if !snapshot.balanceFraction.isEmpty {
                Text(snapshot.balanceFraction)
                    .figure(size: fractionSize)
                    .foregroundStyle(WidgetChrome.textSecondary)
            }
        }
        .foregroundStyle(WidgetChrome.textPrimary)
        .minimumScaleFactor(0.6)
        .lineLimit(1)
    }
}

private struct WidgetSparkline: View {
    var values: [Int]

    var body: some View {
        GeometryReader { geometry in
            let points = scaled(in: geometry.size)
            Path { path in
                guard let first = points.first else { return }
                path.move(to: first)
                for point in points.dropFirst() {
                    path.addLine(to: point)
                }
            }
            .stroke(WidgetChrome.leaf, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
    }

    private func scaled(in size: CGSize) -> [CGPoint] {
        guard values.count > 1, size.width > 0, size.height > 0 else { return [] }
        let minValue = values.min() ?? 0
        let maxValue = values.max() ?? 0
        let span = max(maxValue - minValue, 1)
        let step = size.width / CGFloat(values.count - 1)
        return values.enumerated().map { index, value in
            let x = CGFloat(index) * step
            let y = size.height - CGFloat(value - minValue) / CGFloat(span) * size.height
            return CGPoint(x: x, y: y)
        }
    }
}

#Preview(as: .systemSmall) {
    BalanceWidget()
} timeline: {
    BalanceEntry(date: Date(), snapshot: .placeholder)
}

#Preview(as: .systemMedium) {
    BalanceWidget()
} timeline: {
    BalanceEntry(date: Date(), snapshot: .placeholder)
}

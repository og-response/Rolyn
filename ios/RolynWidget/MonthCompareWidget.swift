import SwiftUI
import WidgetKit

struct MonthCompareWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKind.compare, provider: SnapshotProvider()) { entry in
            MonthCompareWidgetView(entry: entry)
        }
        .configurationDisplayName("This month")
        .description("This month's spending against last month.")
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .accessoryRectangular
        ])
    }
}

struct MonthCompareWidgetView: View {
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

    private func deltaStyle(_ trend: WidgetSnapshot.ComparisonSlice.Trend?) -> (symbol: String?, color: Color) {
        switch trend {
        case .up: ("arrow.up.right", WidgetChrome.spent)
        case .down: ("arrow.down.right", WidgetChrome.green)
        case .flat, nil: (nil, WidgetChrome.textSecondary)
        }
    }

    @ViewBuilder
    private var content: some View {
        if let comparison = entry.snapshot?.comparison {
            switch family {
            case .accessoryRectangular:
                rectangular(comparison)
            case .systemMedium:
                medium(comparison)
            default:
                small(comparison)
            }
        } else {
            empty
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("This month")
                .font(WidgetChrome.font(size: 13, weight: .medium))
                .foregroundStyle(WidgetChrome.textSecondary)
            Text("Open Rolyn to compare months.")
                .font(WidgetChrome.font(size: 14, weight: .semibold))
                .foregroundStyle(WidgetChrome.textPrimary)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func deltaLine(_ comparison: WidgetSnapshot.ComparisonSlice) -> some View {
        let style = deltaStyle(comparison.trend)
        return HStack(spacing: 4) {
            if let symbol = style.symbol {
                Image(systemName: symbol)
            }
            Text(comparison.deltaText)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
        }
        .font(WidgetChrome.font(size: 12, weight: .semibold))
        .foregroundStyle(style.color)
    }

    private func rectangular(_ comparison: WidgetSnapshot.ComparisonSlice) -> some View {
        AccessoryFigure(title: "This month", value: comparison.thisText, caption: comparison.deltaText)
    }

    private func small(_ comparison: WidgetSnapshot.ComparisonSlice) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("This month")
                .font(WidgetChrome.font(size: 13, weight: .medium))
                .foregroundStyle(WidgetChrome.textSecondary)
            Text(comparison.thisText)
                .figure(size: 28)
                .foregroundStyle(WidgetChrome.textPrimary)
                .minimumScaleFactor(0.5)
                .lineLimit(1)
            Spacer(minLength: 0)
            deltaLine(comparison)
        }
    }

    private func medium(_ comparison: WidgetSnapshot.ComparisonSlice) -> some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("This month")
                    .font(WidgetChrome.font(size: 13, weight: .medium))
                    .foregroundStyle(WidgetChrome.textSecondary)
                Text(comparison.thisText)
                    .figure(size: 30)
                    .foregroundStyle(WidgetChrome.textPrimary)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                deltaLine(comparison)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 2) {
                Text("Last month")
                    .font(WidgetChrome.font(size: 12, weight: .medium))
                    .foregroundStyle(WidgetChrome.textSecondary)
                Text(comparison.lastText)
                    .figure(size: 17)
                    .foregroundStyle(WidgetChrome.textPrimary)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
            }
        }
    }
}

#Preview(as: .systemSmall) {
    MonthCompareWidget()
} timeline: {
    SnapshotEntry(date: Date(), snapshot: .placeholder)
}

#Preview(as: .systemMedium) {
    MonthCompareWidget()
} timeline: {
    SnapshotEntry(date: Date(), snapshot: .placeholder)
}

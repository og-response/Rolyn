import SwiftUI
import WidgetKit

struct QuickLogWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKind.quickLog, provider: QuickLogProvider()) { entry in
            QuickLogWidgetView(entry: entry)
        }
        .configurationDisplayName("Quick Log")
        .description("Pick a category, tap the amount, save — without opening the app.")
        .supportedFamilies([.systemLarge])
    }
}

struct QuickLogEntry: TimelineEntry {
    let date: Date
    let categories: [QuickCategory]
    let draft: QuickDraft
    let currencySymbol: String
    let currencyExponent: Int
    let target: QuickExpenseTarget?
}

struct QuickLogProvider: TimelineProvider {
    private func entry() -> QuickLogEntry {
        let snapshot = WidgetSnapshotStore.load()
        let draft = QuickDraftStore.load()
        let currentTarget = QuickExpenseTarget(
            workspaceId: snapshot?.quickWorkspaceId,
            accountId: snapshot?.quickAccountId,
            currencyCode: snapshot?.quickCurrencyCode,
            currencyExponent: snapshot?.quickCurrencyExponent,
            currencySymbol: snapshot?.quickCurrencySymbol
        )
        return QuickLogEntry(
            date: Date(),
            categories: snapshot?.quickCategories ?? [],
            draft: draft,
            currencySymbol: draft.target?.currencySymbol ?? snapshot?.quickCurrencySymbol ?? "",
            currencyExponent: draft.target?.currencyExponent ?? snapshot?.quickCurrencyExponent ?? 2,
            target: currentTarget
        )
    }

    func placeholder(in context: Context) -> QuickLogEntry {
        QuickLogEntry(
            date: Date(),
            categories: WidgetSnapshot.placeholder.quickCategories ?? [],
            draft: .empty,
            currencySymbol: WidgetSnapshot.placeholder.quickCurrencySymbol ?? "$",
            currencyExponent: WidgetSnapshot.placeholder.quickCurrencyExponent ?? 2,
            target: nil
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (QuickLogEntry) -> Void) {
        completion(entry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<QuickLogEntry>) -> Void) {
        // Updates come from the keypad's App Intents reloading the widget, so a
        // single never-expiring entry is enough.
        completion(Timeline(entries: [entry()], policy: .never))
    }
}

struct QuickLogWidgetView: View {
    var entry: QuickLogEntry

    private var canSave: Bool {
        guard let categoryId = entry.draft.categoryId else { return false }
        return entry.categories.contains(where: { $0.id == categoryId })
            && entry.draft.amountMinor > 0
            && (entry.draft.target ?? entry.target) != nil
    }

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
        if entry.categories.isEmpty {
            empty
        } else {
            VStack(spacing: 10) {
                header
                categoryRow
                keypad
            }
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: "plus.circle")
                .font(WidgetChrome.font(size: 22, weight: .semibold))
                .foregroundStyle(WidgetChrome.accent)
            Spacer(minLength: 0)
            Text("Quick Log")
                .font(WidgetChrome.font(size: 17, weight: .semibold))
                .foregroundStyle(WidgetChrome.textPrimary)
            Text("Open Rolyn once so it can learn your categories.")
                .font(WidgetChrome.font(size: 12))
                .foregroundStyle(WidgetChrome.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var selectedName: String {
        guard let id = entry.draft.categoryId,
              let category = entry.categories.first(where: { $0.id == id }) else {
            return "Pick a category"
        }
        return category.name
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(selectedName)
                .font(WidgetChrome.font(size: 13, weight: .medium))
                .foregroundStyle(WidgetChrome.textSecondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(amountText)
                .figure(size: 26)
                .foregroundStyle(WidgetChrome.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
    }

    private var amountText: String {
        QuickAmountText.format(
            minor: entry.draft.amountMinor,
            symbol: entry.currencySymbol,
            exponent: entry.currencyExponent
        )
    }

    private var categoryRow: some View {
        ChipRows(spacing: 6) {
            ForEach(entry.categories) { category in
                let selected = entry.draft.categoryId == category.id
                Button(intent: PickCategoryIntent(
                    categoryId: category.id.uuidString,
                    target: entry.target
                )) {
                    HStack(spacing: 4) {
                        Image(systemName: category.iconSymbol)
                            .font(WidgetChrome.font(size: 12, weight: .semibold))
                        Text(category.name)
                            .font(WidgetChrome.font(size: 12, weight: .medium))
                            .lineLimit(1)
                    }
                    .padding(.vertical, 6)
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity)
                    .background(
                        (selected ? WidgetChrome.color(hex: category.colorHex) : WidgetChrome.pill),
                        in: Capsule()
                    )
                    .overlay(Capsule().strokeBorder(selected ? Color.clear : WidgetChrome.hairline, lineWidth: 1))
                    .foregroundStyle(selected ? WidgetChrome.glyph(onHex: category.colorHex) : WidgetChrome.textPrimary)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var keypad: some View {
        Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            GridRow { digit(1); digit(2); digit(3) }
            GridRow { digit(4); digit(5); digit(6) }
            GridRow { digit(7); digit(8); digit(9) }
            GridRow { delete; digit(0); save }
        }
    }

    private func digit(_ value: Int) -> some View {
        Button(intent: AppendDigitIntent(digit: value)) {
            key(Text("\(value)").font(WidgetChrome.font(size: 23, weight: .semibold)),
                tint: WidgetChrome.keypadKey)
        }
        .buttonStyle(.plain)
    }

    private var delete: some View {
        Button(intent: DeleteDigitIntent()) {
            key(Image(systemName: "delete.left").font(WidgetChrome.font(size: 19, weight: .medium)),
                tint: WidgetChrome.keypadKey)
        }
        .buttonStyle(.plain)
    }

    private var save: some View {
        Button(intent: SaveQuickExpenseIntent(target: entry.draft.target ?? entry.target)) {
            key(Image(systemName: "checkmark").font(WidgetChrome.font(size: 19, weight: .semibold)),
                tint: canSave ? WidgetChrome.forest : WidgetChrome.keypadOp,
                ring: canSave ? .clear : WidgetChrome.hairline,
                foreground: canSave ? WidgetChrome.onForest : WidgetChrome.textDisabled)
        }
        .buttonStyle(.plain)
        .disabled(!canSave)
    }

    private func key(
        _ label: some View,
        tint: Color,
        ring: Color = WidgetChrome.hairline,
        foreground: Color = WidgetChrome.textPrimary
    ) -> some View {
        label
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity)
            .frame(height: 42)
            .background(tint, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(ring, lineWidth: 1))
    }
}

private struct ChipRows: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions().width
        let heights = rows(subviews, width: width).map { height(of: $0, subviews) }
        return CGSize(width: width, height: heights.reduce(0, +) + spacing * CGFloat(max(heights.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(subviews, width: bounds.width) {
            let rowHeight = height(of: row, subviews)
            let gaps = spacing * CGFloat(row.count - 1)
            let ideal = row.map { subviews[$0].sizeThatFits(.unspecified).width }
            let extra = (bounds.width - gaps - ideal.reduce(0, +)) / CGFloat(row.count)
            var x = bounds.minX
            for (index, width) in zip(row, ideal) {
                let chipWidth = extra >= 0 ? width + extra : (bounds.width - gaps) / CGFloat(row.count)
                subviews[index].place(
                    at: CGPoint(x: x, y: y),
                    proposal: ProposedViewSize(width: chipWidth, height: rowHeight)
                )
                x += chipWidth + spacing
            }
            y += rowHeight + spacing
        }
    }

    // Two rows at most, the first holding no more than half when everything cannot share one.
    private func rows(_ subviews: Subviews, width: CGFloat) -> [[Int]] {
        var fitting = 0
        var used: CGFloat = 0
        for index in subviews.indices {
            let chip = subviews[index].sizeThatFits(.unspecified).width
            let next = fitting == 0 ? chip : used + spacing + chip
            guard next <= width || fitting == 0 else { break }
            fitting += 1
            used = next
        }
        guard fitting < subviews.count else { return [Array(subviews.indices)] }
        let firstCount = min(fitting, (subviews.count + 1) / 2)
        return [Array(0..<firstCount), Array(firstCount..<subviews.count)]
    }

    private func height(of row: [Int], _ subviews: Subviews) -> CGFloat {
        row.map { subviews[$0].sizeThatFits(.unspecified).height }.max() ?? 0
    }
}

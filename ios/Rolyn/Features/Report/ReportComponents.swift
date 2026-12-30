import SwiftUI

/// The report's own colours. Fixed rather than taken from category colours:
/// a stacked bar needs neighbours that never clash, and user-picked colours
/// do not promise that.
enum ReportPalette {
    static let income = DS.Colors.Icon.teal
    static let spending = DS.Colors.Icon.indigo
    static let rise = DS.Colors.spent
    static let fall = DS.Colors.Icon.teal
    static let muted = Color(hex: 0x9AA9C6)
    static let series: [Color] = [
        DS.Colors.Icon.indigo, DS.Colors.Icon.teal, DS.Colors.Icon.orange,
        DS.Colors.Icon.purple, DS.Colors.Icon.pink, DS.Colors.Icon.blue,
    ]
}

/// One page of the printed report, as a block on the scroll: a coloured
/// eyebrow, a headline, one line on what the block shows, then its content.
struct ReportSection<Content: View>: View {
    var eyebrow: String
    var title: String
    var subtitle: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(eyebrow.uppercased())
                .font(DS.Font.system(size: 12, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(DS.Colors.Icon.teal)
            Text(title)
                .font(DS.Font.system(size: 26, weight: .bold))
                .foregroundStyle(DS.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
            if let subtitle {
                Text(subtitle)
                    .font(DS.Font.system(size: 14))
                    .foregroundStyle(DS.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
            }
            VStack(alignment: .leading, spacing: 16) { content }
                .padding(.top, 18)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, DS.Spacing.margin)
        .padding(.top, 36)
    }
}

/// A headline figure: coloured tick, label, value, one line of context.
struct ReportKPITile: View {
    var title: String
    var value: String
    var caption: String?
    var tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Capsule().fill(tint).frame(width: 4, height: 14)
                Text(title)
                    .font(DS.Font.system(size: 13))
                    .foregroundStyle(DS.Colors.textSecondary)
                    .lineLimit(1)
            }
            Text(value)
                .font(DS.Font.system(size: 24, weight: .bold, design: .rounded))
                .foregroundStyle(DS.Colors.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.top, 12)
            Text(caption ?? " ")
                .font(DS.Font.system(size: 12))
                .foregroundStyle(DS.Colors.textTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .dsSurfaceCard(cornerRadius: DS.Radius.card)
        .accessibilityElement(children: .combine)
    }
}

/// A chart or a table on its own card.
struct ReportCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dsSurfaceCard(cornerRadius: DS.Radius.card)
    }
}

struct ReportBullets: View {
    var title: String?
    var lines: [AttributedString]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                Text(title)
                    .font(DS.Font.system(size: 18, weight: .bold))
                    .foregroundStyle(DS.Colors.textPrimary)
            }
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Circle()
                        .fill(DS.Colors.Icon.teal)
                        .frame(width: 8, height: 8)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                    Text(line)
                        .font(DS.Font.system(size: 15))
                        .foregroundStyle(DS.Colors.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// A note in small grey type; a leading bold word sets it apart as a caveat.
struct ReportNote: View {
    var text: AttributedString

    var body: some View {
        Text(text)
            .font(DS.Font.system(size: 12.5))
            .foregroundStyle(DS.Colors.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Six tables share one look — dark header, striped rows, bold total — so it
/// is drawn once. The first column takes what the numbers leave.
struct ReportTable: View {
    struct Column {
        var title: String
        var width: CGFloat?
        var alignment: Alignment = .trailing
    }

    struct Row: Identifiable {
        var id: Int
        var cells: [String]
        var caption: String?
    }

    var columns: [Column]
    var rows: [Row]
    var total: [String]?

    var body: some View {
        VStack(spacing: 0) {
            line(columns.map(\.title), caption: nil, weight: .semibold, size: 12)
                .foregroundStyle(DS.Colors.onForest)
                .padding(.vertical, 11)
                .background(DS.Colors.forest)

            ForEach(rows) { row in
                line(row.cells, caption: row.caption, weight: .regular, size: 13.5)
                    .foregroundStyle(DS.Colors.textPrimary)
                    .padding(.vertical, 10)
                    .background(row.id.isMultiple(of: 2) ? Color.clear : DS.Colors.pill.opacity(0.55))
            }

            if let total {
                line(total, caption: nil, weight: .bold, size: 13.5)
                    .foregroundStyle(DS.Colors.textPrimary)
                    .padding(.vertical, 11)
                    .background(DS.Colors.pill)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous))
    }

    private func line(_ cells: [String], caption: String?, weight: Font.Weight, size: CGFloat) -> some View {
        HStack(spacing: 8) {
            ForEach(Array(zip(columns.indices, columns)), id: \.0) { index, column in
                let text = index < cells.count ? cells[index] : ""
                Group {
                    if index == 0, let caption {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(text).lineLimit(1)
                            Text(caption)
                                .font(DS.Font.system(size: 11.5))
                                .foregroundStyle(DS.Colors.textTertiary)
                                .lineLimit(1)
                        }
                    } else {
                        // Names truncate so one column keeps one type size;
                        // figures shrink a little instead, since a cut-off number lies.
                        Text(text)
                            .lineLimit(1)
                            .minimumScaleFactor(index == 0 ? 1 : 0.75)
                    }
                }
                .font(DS.Font.system(size: size, weight: weight).monospacedDigit())
                .frame(minWidth: column.width, maxWidth: column.width ?? .infinity, alignment: column.alignment)
            }
        }
        .padding(.horizontal, 12)
    }
}

struct ReportLegend: View {
    var items: [(String, Color)]

    var body: some View {
        FlowRow(spacing: 14) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2).fill(item.1).frame(width: 14, height: 8)
                    Text(item.0)
                        .font(DS.Font.system(size: 12))
                        .foregroundStyle(DS.Colors.textSecondary)
                        .lineLimit(1)
                }
            }
        }
    }
}

/// Wraps its children onto as many lines as the width needs.
struct FlowRow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? .infinity, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let layout = arrange(width: bounds.width, subviews: subviews)
        for (index, origin) in layout.origins.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: .unspecified)
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (origins: [CGPoint], size: CGSize) {
        var origins: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0, maxX: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += lineHeight + 6
                lineHeight = 0
            }
            origins.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            lineHeight = max(lineHeight, size.height)
        }
        return (origins, CGSize(width: maxX, height: y + lineHeight))
    }
}

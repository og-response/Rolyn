import SwiftUI

struct PlanPaymentsCard: View {
    let month: SubscriptionsViewModel.Month
    let showsTotal: Bool
    let onOpen: () -> Void

    private enum Layout {
        static let columns = 5
        static let scrolledHalves = 9
        static let smallestText = 0.7
    }

    var body: some View {
        VStack(spacing: DS.Spacing.m) {
            if showsTotal { total }
            strip
        }
        .padding(.vertical, DS.Spacing.m)
        .contentShape(Rectangle())
        .onTapGesture {
            HapticsEngine.shared.action()
            onOpen()
        }
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
        .dsSurfaceCard()
    }

    private var total: some View {
        HStack(alignment: .lastTextBaseline, spacing: DS.Spacing.s) {
            VStack(alignment: .leading, spacing: 0) {
                Text(month.title)
                    .font(DS.Font.role(.caption))
                    .foregroundStyle(DS.Colors.textSecondary)
                if let totalText = month.totalText {
                    Text(totalText)
                        .font(DS.Font.role(.key))
                        .monospacedDigit()
                        .foregroundStyle(DS.Colors.textPrimary)
                        .contentTransition(.numericText(value: Double(month.totalMinor)))
                }
                if let note = month.note {
                    Text(note)
                        .font(DS.Font.role(.caption))
                        .foregroundStyle(DS.Colors.textSecondary)
                }
            }
            Spacer(minLength: 0)
            Text(month.countText)
                .font(DS.Font.role(.caption))
                .monospacedDigit()
                .foregroundStyle(DS.Colors.textSecondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(Layout.smallestText)
        .padding(.horizontal, DS.Spacing.m)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var strip: some View {
        if month.items.count > Layout.columns {
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(month.items) { item in
                        cell(item)
                            .containerRelativeFrame(.horizontal, count: Layout.scrolledHalves, span: 2, spacing: 0)
                    }
                }
            }
            .contentMargins(.horizontal, DS.Spacing.s, for: .scrollContent)
            .scrollIndicators(.hidden)
        } else {
            HStack(alignment: .top, spacing: 0) {
                ForEach(month.items, content: cell)
                ForEach(month.items.count..<Layout.columns, id: \.self) { _ in
                    Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                }
            }
            .padding(.horizontal, DS.Spacing.s)
        }
    }

    private func cell(_ item: SubscriptionsViewModel.Month.Item) -> some View {
        VStack(spacing: DS.Spacing.s) {
            Text(item.dayText)
                .font(DS.Font.role(.tag).weight(item.isToday ? .semibold : .medium))
                .foregroundStyle(item.isToday ? DS.Colors.textPrimary : DS.Colors.textSecondary)
            CategoryAvatar(
                imageData: item.imageData,
                icon: item.icon,
                colorHex: item.colorHex,
                size: DS.Size.rowIcon
            )
            VStack(spacing: 0) {
                Text(item.amountText)
                    .font(DS.Font.role(.caption).weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(DS.Colors.textPrimary)
                Text(item.name)
                    .font(DS.Font.role(.tag))
                    .foregroundStyle(DS.Colors.textSecondary)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(Layout.smallestText)
        .padding(.horizontal, DS.Spacing.xs / 2)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.name), \(item.amountText), \(item.dayText)")
    }
}

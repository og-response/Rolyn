import SwiftUI

struct LimitHistory: Hashable {
    struct Bar: Identifiable, Hashable {
        let id: Date
        let title: String
        let amountText: String
        let minor: Int
        let isCurrent: Bool
    }

    let title: String
    let averageMinor: Int?
    let note: String
    let bars: [Bar]

    var hasBars: Bool { (averageMinor ?? 0) > 0 }

    var spoken: String {
        ([note] + (hasBars ? bars.map { "\($0.title) \($0.amountText)" } : [])).joined(separator: ", ")
    }

    @MainActor
    init(_ history: SpendingHistory, target: BudgetTarget, currency: Currency) {
        let average = history.averageMinor(on: target.id)
        let spent = history.spent(on: target.id)
        title = "Spent on \(target.name)"
        averageMinor = average
        if let average, average > 0 {
            note = "\(Formatters.wholeMoney(minor: average, currency: currency)) a month on average"
        } else if let current = spent.last, current > 0 {
            note = "\(Formatters.wholeMoney(minor: current, currency: currency)) this month"
        } else {
            note = "Nothing yet"
        }
        bars = zip(history.months, spent).map { month, minor in
            Bar(
                id: month.range.lowerBound,
                title: month.isCurrent ? "This month" : Self.name(month.range),
                amountText: Formatters.wholeMoney(minor: minor, currency: currency),
                minor: minor,
                isCurrent: month.isCurrent
            )
        }
    }

    @MainActor
    private static func name(_ range: ClosedRange<Date>) -> String {
        let first = Formatters.shortMonth(range.lowerBound), last = Formatters.shortMonth(range.upperBound)
        return first == last ? first : "\(first) – \(last)"
    }
}

struct LimitHistoryCard: View {
    let past: LimitHistory
    let limitMinor: Int
    let plotHeight: CGFloat?

    static let plot: CGFloat = 72
    static let shortPlot: CGFloat = 48

    var body: some View {
        VStack(spacing: DS.Spacing.s) {
            HStack(spacing: DS.Spacing.s) {
                Text(past.title)
                Spacer(minLength: 0)
                Text(past.note)
                    .monospacedDigit()
                    .layoutPriority(1)
            }
            .foregroundStyle(DS.Colors.textSecondary)
            if let plotHeight, past.hasBars {
                LimitHistoryBars(past: past, limitMinor: limitMinor, plotHeight: plotHeight)
            }
        }
        .font(DS.Font.role(.caption))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding(DS.Spacing.m)
        .dsSurfaceCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(past.title)
        .accessibilityValue(past.spoken)
    }
}

struct LimitHistoryBars: View {
    let past: LimitHistory
    let limitMinor: Int
    let plotHeight: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Layout {
        static let bar: CGFloat = 56
        static let smallestBar: CGFloat = 2
        static let line: CGFloat = 2
        static let dash: [CGFloat] = [4, 4]
    }

    private var top: Double { Double(max(1, limitMinor, past.bars.map(\.minor).max() ?? 0)) }

    var body: some View {
        VStack(spacing: DS.Spacing.s) {
            plot
            names
        }
        .font(DS.Font.role(.caption))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    private var plot: some View {
        HStack(alignment: .bottom, spacing: DS.Spacing.s) {
            ForEach(past.bars) { bar in
                RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous)
                    .fill(DS.Colors.leaf.opacity(bar.isCurrent ? 0.4 : 1))
                    .frame(width: Layout.bar, height: max(Layout.smallestBar, share(bar.minor) * plotHeight))
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(height: plotHeight, alignment: .bottom)
        .overlay(alignment: .bottom) {
            if limitMinor > 0 {
                LimitLine()
                    .stroke(DS.Colors.textPrimary, style: StrokeStyle(lineWidth: Layout.line, dash: Layout.dash))
                    .frame(height: Layout.line)
                    .offset(y: -share(limitMinor) * plotHeight)
            }
        }
        .animation(reduceMotion ? nil : DS.Motion.spring, value: limitMinor)
        .animation(reduceMotion ? nil : DS.Motion.spring, value: past)
    }

    private var names: some View {
        HStack(spacing: DS.Spacing.s) {
            ForEach(past.bars) { bar in
                VStack(spacing: 0) {
                    Text(bar.title)
                        .foregroundStyle(DS.Colors.textSecondary)
                    Text(bar.amountText)
                        .fontWeight(.semibold)
                        .monospacedDigit()
                        .foregroundStyle(DS.Colors.textPrimary)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func share(_ minor: Int) -> CGFloat { Double(minor) / top }
}

struct LimitLine: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        }
    }
}

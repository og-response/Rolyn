import SwiftUI

struct BudgetTrend: View {
    let trend: BudgetDetailViewModel.Trend
    let isCurrentPeriod: Bool
    @Binding var isHeld: Bool

    @State private var selectedDay: Date?

    private enum Layout {
        static let height: CGFloat = 128
        static let headroom: CGFloat = 32
        static let overhang: CGFloat = 16
        static let labelGap: CGFloat = 4
        static let markerGap: CGFloat = 8
        static let endLabel: CGFloat = 84
        static let earlyShare: CGFloat = 0.4
    }

    private var scale: TrendScale { trend.scale }
    private var limit: CGFloat { scale.y(trend.limitMinor) }

    private var selected: BalancePoint? {
        selectedDay.flatMap { day in trend.actual.first { $0.day == day } }
    }

    var body: some View {
        VStack(spacing: DS.Spacing.s) {
            ZStack {
                area
                curve(trend.actual, style: TrendPlot.line)
                curve(trend.forecast, style: TrendPlot.dots)
                GeometryReader { proxy in
                    limitLine
                        .offset(y: limit * proxy.size.height)
                    labels(in: proxy.size)
                    marks(in: proxy.size)
                }
            }
            .frame(height: Layout.height)
            .overlay {
                TrendReader(
                    tips: trend.tips, scale: scale, total: "Spent so far", selectedDay: $selectedDay, isHeld: $isHeld
                )
            }
            .padding(.top, Layout.headroom)
            TrendLabels(
                start: trend.startLabel,
                today: isCurrentPeriod ? trend.actual.last.map { scale.x($0.day) } ?? 1 : 1,
                end: trend.endLabel
            )
        }
        .padding(.trailing, DS.Spacing.margin)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Spending over the period")
        .accessibilityValue(spoken)
        .accessibilityHint("Swipe up or down to walk the spending day by day")
        .accessibilityAdjustableAction { selectedDay = TrendReader.next(after: selectedDay, in: trend.tips, $0) }
        .accessibilityIdentifier("budget.trend")
    }

    private var area: some View {
        TrendCurve(points: trend.actual.map(scale.position), fillsBelow: true)
            .fill(LinearGradient(
                colors: [DS.Colors.leaf.opacity(0.28), DS.Colors.leaf.opacity(0)],
                startPoint: .top,
                endPoint: .bottom
            ))
            .clipShape(LimitSide(limit: limit, isAbove: false))
    }

    @ViewBuilder
    private func curve(_ points: [BalancePoint], style: StrokeStyle) -> some View {
        let shape = TrendCurve(points: points.map(scale.position))
        shape
            .stroke(DS.Colors.leaf, style: style)
            .clipShape(LimitSide(limit: limit, isAbove: false))
        if trend.isPastLimit {
            shape
                .stroke(DS.Colors.spent, style: style)
                .clipShape(LimitSide(limit: limit, isAbove: true))
        }
    }

    private var limitLine: some View {
        LimitLine()
            .stroke(DS.Colors.textTertiary, style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            .frame(height: 1)
            .padding(.leading, DS.Spacing.margin)
    }

    @ViewBuilder
    private func marks(in size: CGSize) -> some View {
        if let selected {
            DS.Colors.textTertiary
                .frame(width: 1)
                .position(x: scale.x(selected.day) * size.width, y: size.height / 2)
        }
        if let end = trend.forecast.last {
            TrendDot(kind: .end, color: tint(end))
                .position(scale.place(end, in: size))
        }
        if let mark = selected ?? trend.actual.last {
            TrendDot(kind: .today, color: tint(mark))
                .position(scale.place(mark, in: size))
        }
    }

    @ViewBuilder
    private func labels(in size: CGSize) -> some View {
        let limitY = limit * size.height
        let crossing = scale.crossing(trend.limitMinor, in: trend.actual + trend.forecast.dropFirst())
        let isEarly = (crossing ?? 1) < Layout.earlyShare
        label(trend.limitText, color: DS.Colors.textSecondary)
            .frame(width: size.width, height: 0, alignment: isEarly ? .topTrailing : .bottomLeading)
            .padding(.leading, isEarly ? 0 : DS.Spacing.margin)
            .offset(y: limitY + (isEarly ? Layout.labelGap : -Layout.labelGap))
        if let endText = trend.endText, let end = trend.forecast.last ?? trend.actual.last {
            let marker = scale.y(end.valueMinor) * size.height
            let clearsLimit = marker < limitY || marker - limitY > Layout.headroom
            label(endText, color: tint(end))
                .fontWeight(.semibold)
                .frame(width: size.width, height: 0, alignment: .bottomTrailing)
                .offset(y: clearsLimit ? marker - Layout.markerGap : limitY - Layout.labelGap)
        }
        if let runsOut = trend.runsOutText, let crossing {
            let after = crossing * size.width + DS.Spacing.m
            let before = min(crossing * size.width - Layout.labelGap, size.width - Layout.endLabel)
            label(runsOut, color: DS.Colors.textPrimary)
                .fontWeight(.semibold)
                .alignmentGuide(.leading) { after + $0.width <= size.width ? -after : $0.width - before }
                .alignmentGuide(.top) {
                    after + $0.width <= size.width ? -limitY - Layout.markerGap : $0.height + Layout.labelGap - limitY
                }
                .frame(width: size.width, height: size.height, alignment: .topLeading)
        }
    }

    private func label(_ text: String, color: Color) -> some View {
        Text(text)
            .font(DS.Font.role(.caption))
            .monospacedDigit()
            .foregroundStyle(color)
            .fixedSize()
    }

    private func tint(_ point: BalancePoint) -> Color {
        point.valueMinor > trend.limitMinor ? DS.Colors.spent : DS.Colors.leaf
    }

    private var spoken: String {
        if let tip = selectedDay.flatMap({ day in trend.tips.first { $0.day == day } }) {
            return "\(tip.dayTitle), \(tip.balanceText), that day \(tip.changeText)"
        }
        return [trend.limitText, trend.tips.last.map { "\($0.balanceText) spent" }, trend.runsOutText]
            .compactMap(\.self).joined(separator: ", ")
    }

    private struct LimitSide: Shape {
        let limit: CGFloat
        let isAbove: Bool

        func path(in rect: CGRect) -> Path {
            let line = rect.minY + limit * rect.height
            let edge = isAbove ? rect.minY - Layout.overhang : rect.maxY + Layout.overhang
            return Path(CGRect(
                x: rect.minX - Layout.overhang, y: min(line, edge),
                width: rect.width + Layout.overhang * 2, height: abs(edge - line)
            ))
        }
    }
}

extension TrendScale {
    func crossing(_ valueMinor: Int, in points: [BalancePoint]) -> CGFloat? {
        for (before, after) in zip(points, points.dropFirst()) where before.valueMinor < valueMinor && after.valueMinor >= valueMinor {
            let share = (Double(valueMinor) - Double(before.valueMinor)) / (Double(after.valueMinor) - Double(before.valueMinor))
            return x(before.day) + (x(after.day) - x(before.day)) * share
        }
        return nil
    }
}

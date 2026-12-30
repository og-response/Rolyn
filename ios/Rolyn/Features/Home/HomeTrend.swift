import SwiftUI

struct TrendScale: Hashable {
    let days: ClosedRange<Date>
    let balances: ClosedRange<Int>

    init(days: ClosedRange<Date>, balances: ClosedRange<Int>) {
        self.days = days
        self.balances = balances
    }

    init(_ points: [BalancePoint]) {
        let days = points.map(\.day)
        let values = points.map(\.valueMinor)
        self.days = (days.min() ?? .distantPast)...(days.max() ?? .distantFuture)
        guard let lowest = values.min(), let highest = values.max(), lowest != highest else {
            let value = values.first ?? 0
            balances = Money.saturatedSubtract(value, 1)...Money.saturatedAdd(value, 1)
            return
        }
        let padding = max(1, Money.saturatedSubtract(highest, lowest) / 5)
        balances = Money.saturatedSubtract(lowest, padding)...Money.saturatedAdd(highest, padding)
    }

    func x(_ day: Date) -> CGFloat {
        let span = days.upperBound.timeIntervalSince(days.lowerBound)
        guard span > 0 else { return 1 }
        return day.timeIntervalSince(days.lowerBound) / span
    }

    func y(_ valueMinor: Int) -> CGFloat {
        let span = Double(balances.upperBound) - Double(balances.lowerBound)
        guard span > 0 else { return 0.5 }
        return 1 - (Double(valueMinor) - Double(balances.lowerBound)) / span
    }

    func position(_ point: BalancePoint) -> CGPoint {
        CGPoint(x: x(point.day), y: y(point.valueMinor))
    }

    func place(_ point: BalancePoint, in size: CGSize) -> CGPoint {
        CGPoint(x: x(point.day) * size.width, y: y(point.valueMinor) * size.height)
    }
}

struct TrendCurve: Shape {
    let points: [CGPoint]
    var fillsBelow = false

    func path(in rect: CGRect) -> Path {
        let points = points.map {
            CGPoint(x: rect.minX + $0.x * rect.width, y: rect.minY + $0.y * rect.height)
        }
        guard let first = points.first, let last = points.last else { return Path() }
        let slopes = Self.slopes(points)
        var path = Path()
        path.move(to: first)
        for (index, end) in points.enumerated().dropFirst() {
            let start = points[index - 1]
            let third = (end.x - start.x) / 3
            path.addCurve(
                to: end,
                control1: CGPoint(x: start.x + third, y: start.y + slopes[index - 1] * third),
                control2: CGPoint(x: end.x - third, y: end.y - slopes[index] * third)
            )
        }
        guard fillsBelow else { return path }
        path.addLine(to: CGPoint(x: last.x, y: rect.maxY))
        path.addLine(to: CGPoint(x: first.x, y: rect.maxY))
        path.closeSubpath()
        return path
    }

    private static func slopes(_ points: [CGPoint]) -> [CGFloat] {
        let steps = zip(points, points.dropFirst()).map { start, end in
            end.x > start.x ? (end.y - start.y) / (end.x - start.x) : 0
        }
        guard let first = steps.first, let last = steps.last else { return points.map { _ in 0 } }
        let inner = zip(steps, steps.dropFirst()).map { before, after in
            before * after > 0 ? 2 * before * after / (before + after) : 0
        }
        return [first] + inner + [last]
    }
}

struct TrendPlot: View {
    let history: [BalancePoint]
    var path: [BalancePoint] = []
    var selected: BalancePoint?
    let scale: TrendScale

    static let height: CGFloat = 120

    static let line = StrokeStyle(lineWidth: 3, lineCap: .round)
    static let dots = StrokeStyle(lineWidth: 3, lineCap: .round, dash: [0.5, 6])

    private var today: BalancePoint? { path.first ?? history.last }

    var body: some View {
        let past = history.map(scale.position)
        ZStack {
            TrendCurve(points: past, fillsBelow: true)
                .fill(LinearGradient(
                    colors: [DS.Colors.leaf.opacity(0.28), DS.Colors.leaf.opacity(0)],
                    startPoint: .top,
                    endPoint: .bottom
                ))
            TrendCurve(points: past)
                .stroke(DS.Colors.leaf, style: Self.line)
            TrendCurve(points: path.map(scale.position))
                .stroke(DS.Colors.leaf, style: Self.dots)
            GeometryReader { proxy in
                if let selected {
                    DS.Colors.textTertiary
                        .frame(width: 1)
                        .position(x: scale.x(selected.day) * proxy.size.width, y: proxy.size.height / 2)
                }
                if path.count > 1, let end = path.last {
                    TrendDot(kind: .end, color: DS.Colors.leaf)
                        .position(scale.place(end, in: proxy.size))
                }
                if let mark = selected ?? today {
                    TrendDot(kind: .today, color: DS.Colors.leaf)
                        .position(scale.place(mark, in: proxy.size))
                }
            }
        }
        .frame(height: Self.height)
    }
}

struct TrendDot: View {
    enum Kind {
        case today, end
    }

    let kind: Kind
    let color: Color

    var body: some View {
        Circle()
            .fill(kind == .today ? color : DS.Colors.background)
            .strokeBorder(kind == .today ? DS.Colors.card : color, lineWidth: 2.5)
            .frame(width: side, height: side)
    }

    private var side: CGFloat { kind == .today ? 14 : 10 }
}

struct TrendLabels: View {
    let start: String
    var today: CGFloat = 1
    var end: String?

    private enum Layout {
        static let edgeShare: CGFloat = 0.2
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if today > Layout.edgeShare {
                label(start)
                    .padding(.leading, DS.Spacing.m)
            }
            if let end {
                label(end)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            if end == nil || today < 1 - Layout.edgeShare {
                GeometryReader { proxy in
                    Text("Today")
                        .font(DS.Font.role(.caption).weight(.semibold))
                        .foregroundStyle(DS.Colors.textPrimary)
                        .fixedSize()
                        .alignmentGuide(.leading) { min(-DS.Spacing.m, $0.width * anchor - today * proxy.size.width) }
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .lineLimit(1)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var anchor: CGFloat {
        if today < Layout.edgeShare { return 0 }
        return today > 0.5 ? 1 : 0.5
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(DS.Font.role(.caption))
            .foregroundStyle(DS.Colors.textSecondary)
    }
}

struct FreeToSpendTrend: View {
    let card: FreeToSpendCard

    var body: some View {
        let scale = TrendScale(card.history + card.path)
        VStack(spacing: DS.Spacing.s) {
            TrendPlot(history: card.history, path: card.path, scale: scale)
            TrendLabels(
                start: Formatters.dayMonth(scale.days.lowerBound),
                today: (card.path.first ?? card.history.last).map { scale.x($0.day) } ?? 1,
                end: card.endLabel
            )
        }
        .padding(.trailing, DS.Spacing.margin)
    }
}

struct AccountTrend: View {
    let points: [BalancePoint]
    let tips: [HomeBalanceModel.BalanceTip]
    @Binding var isHeld: Bool

    @State private var selectedDay: Date?

    private var selected: HomeBalanceModel.BalanceTip? {
        selectedDay.flatMap { day in tips.first { $0.day == day } }
    }

    var body: some View {
        let scale = TrendScale(points)
        VStack(spacing: DS.Spacing.s) {
            TrendPlot(
                history: points,
                selected: selected.map { BalancePoint(day: $0.day, valueMinor: $0.valueMinor) },
                scale: scale
            )
            .overlay {
                TrendReader(tips: tips, scale: scale, total: "Balance", selectedDay: $selectedDay, isHeld: $isHeld)
            }
            TrendLabels(start: Formatters.dayMonth(scale.days.lowerBound))
        }
        .padding(.trailing, DS.Spacing.margin)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Balance over the last days")
        .accessibilityValue(spokenValue)
        .accessibilityHint("Swipe up or down to walk the balance day by day")
        .accessibilityAdjustableAction { selectedDay = TrendReader.next(after: selectedDay, in: tips, $0) }
    }

    private var spokenValue: String {
        guard let selected else { return tips.last?.balanceText ?? "" }
        return "\(selected.dayTitle), \(selected.balanceText), that day \(selected.changeText)"
    }
}

struct TrendReader: View {
    let tips: [HomeBalanceModel.BalanceTip]
    let scale: TrendScale
    let total: String
    @Binding var selectedDay: Date?
    @Binding var isHeld: Bool

    private enum Layout {
        static let panel: CGFloat = 168
    }

    private var selected: HomeBalanceModel.BalanceTip? {
        selectedDay.flatMap { day in tips.first { $0.day == day } }
    }

    var body: some View {
        GeometryReader { proxy in
            Color.clear
                .contentShape(Rectangle())
                .gesture(ChartScrubGesture(
                    start: .hold,
                    onChange: {
                        isHeld = true
                        select(at: $0.x / max(1, proxy.size.width))
                    },
                    onEnd: {
                        isHeld = false
                        selectedDay = nil
                    }
                ))
            if let selected {
                panel(selected)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: Layout.panel, height: 0, alignment: .bottom)
                    .offset(
                        x: panelX(scale.x(selected.day), width: proxy.size.width),
                        y: scale.y(selected.valueMinor) * proxy.size.height - DS.Spacing.m
                    )
                    .allowsHitTesting(false)
            }
        }
    }

    static func next(
        after day: Date?, in tips: [HomeBalanceModel.BalanceTip], _ direction: AccessibilityAdjustmentDirection
    ) -> Date? {
        guard !tips.isEmpty else { return nil }
        let current = day.flatMap { day in tips.firstIndex { $0.day == day } } ?? tips.count - 1
        switch direction {
        case .increment: return tips[min(current + 1, tips.count - 1)].day
        case .decrement: return tips[max(current - 1, 0)].day
        @unknown default: return day
        }
    }

    private func select(at share: CGFloat) {
        if selectedDay == nil { HapticsEngine.shared.prepare() }
        guard let nearest = tips.min(by: {
            abs(scale.x($0.day) - share) < abs(scale.x($1.day) - share)
        }), nearest.day != selectedDay else { return }
        if selectedDay != nil { HapticsEngine.shared.keyTap() }
        selectedDay = nearest.day
    }

    private func panelX(_ share: CGFloat, width: CGFloat) -> CGFloat {
        min(max(share * width - Layout.panel / 2, DS.Spacing.margin), max(width - Layout.panel, 0))
    }

    private func panel(_ tip: HomeBalanceModel.BalanceTip) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
            Text(tip.dayTitle)
                .foregroundStyle(DS.Colors.textSecondary)
            panelRow(title: "That day", value: tip.changeText)
            panelRow(title: total, value: tip.balanceText)
        }
        .font(DS.Font.role(.caption))
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, DS.Spacing.m)
        .padding(.vertical, DS.Spacing.s)
        .dsSurfaceCard(cornerRadius: DS.Radius.field, elevated: true)
    }

    private func panelRow(title: String, value: String) -> some View {
        HStack(spacing: DS.Spacing.s) {
            Text(title)
                .foregroundStyle(DS.Colors.textTertiary)
            Spacer(minLength: DS.Spacing.xs)
            Text(value)
                .fontWeight(.semibold)
                .monospacedDigit()
                .foregroundStyle(DS.Colors.textPrimary)
        }
    }
}

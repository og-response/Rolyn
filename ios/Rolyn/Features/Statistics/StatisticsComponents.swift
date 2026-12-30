import SwiftUI
import Charts

private extension StatsAggregator.Granularity {
    var axisDateFormat: Date.FormatStyle {
        switch self {
        case .day: .dateTime.day()
        case .week: .dateTime.day().month(.abbreviated)
        case .month: .dateTime.month(.abbreviated)
        }
    }
}


struct CashflowChart: View {
    var bars: [StatisticsViewModel.Bar]
    var previousBars: [StatisticsViewModel.Bar]
    var granularity: StatsAggregator.Granularity
    var maxValueMinor: Int
    var currency: Currency

    private struct GhostPoint: Identifiable {
        var id: Date { start }
        let start: Date
        let title: String
        let expenseMinor: Int
        let incomeMinor: Int
        let expenseText: String
        let incomeText: String
    }

    @State private var selectedStart: Date?
    @State private var lastHapticStart: Date?

    private let expenseGradient = LinearGradient(
        colors: [DS.Colors.spent.opacity(0.52), DS.Colors.spent],
        startPoint: .top,
        endPoint: .bottom
    )
    private let incomeGradient = LinearGradient(
        colors: [DS.Colors.leaf.opacity(0.52), DS.Colors.leaf],
        startPoint: .top,
        endPoint: .bottom
    )

    private let tooltipWidth: CGFloat = 152

    private static let ghostStroke = StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: [3, 4])

    private var unit: Calendar.Component {
        switch granularity {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        }
    }

    private var labelStride: Int {
        let target: Double = granularity == .day ? 8 : 6
        return max(1, Int(ceil(Double(bars.count) / target)))
    }

    private var axisFontSize: CGFloat {
        granularity == .day ? 14 : 12
    }

    private var barWidth: CGFloat {
        bars.count > 20 ? 5 : (bars.count > 12 ? 8 : 14)
    }

    private var ghostPoints: [GhostPoint] {
        return zip(bars, previousBars).map { current, previous in
            GhostPoint(
                start: current.start,
                title: previous.title,
                expenseMinor: previous.expenseMinor,
                incomeMinor: previous.incomeMinor,
                expenseText: previous.expenseText,
                incomeText: previous.incomeText
            )
        }
    }

    private var selectedBar: StatisticsViewModel.Bar? {
        guard let selectedStart else { return nil }
        return bars.first { $0.start == selectedStart }
    }

    var body: some View {
        let highlight = selectedBar
        return Chart {
            ghostMarks

            if let highlight {
                RuleMark(x: .value("Selected", highlight.start, unit: unit))
                    .foregroundStyle(DS.Colors.textSecondary.opacity(0.55))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
            }

            ForEach(bars) { bar in
                BarMark(
                    x: .value("Bucket", bar.start, unit: unit),
                    y: .value("Expense", bar.expenseMinor),
                    width: .fixed(barWidth)
                )
                .position(by: .value("Kind", "expense"), span: .ratio(1))
                .foregroundStyle(expenseGradient)
                .cornerRadius(7)
                .opacity(markOpacity(bar, selected: highlight))
                .accessibilityLabel(bar.title)
                .accessibilityValue("Expenses \(bar.expenseText)")

                BarMark(
                    x: .value("Bucket", bar.start, unit: unit),
                    y: .value("Income", bar.incomeMinor),
                    width: .fixed(barWidth)
                )
                .position(by: .value("Kind", "income"), span: .ratio(1))
                .foregroundStyle(incomeGradient)
                .cornerRadius(7)
                .opacity(markOpacity(bar, selected: highlight))
                .accessibilityLabel(bar.title)
                .accessibilityValue("Income \(bar.incomeText)")
            }
        }
        .chartYScale(domain: 0...max(maxValueMinor, 1), range: .plotDimension(endPadding: 9))
        .chartXScale(range: .plotDimension(padding: 9))
        .chartPlotStyle { $0.clipped() }
        .chartYAxis {
            AxisMarks(position: .trailing, values: yTicks) { tick in
                AxisGridLine().foregroundStyle(DS.Colors.separator)
                if let value = tick.as(Int.self) {
                    AxisValueLabel {
                        Text(axisAmount(value))
                            .font(DS.Font.system(size: 11))
                            .foregroundStyle(DS.Colors.textSecondary)
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: unit, count: labelStride)) { _ in
                AxisValueLabel(format: granularity.axisDateFormat, centered: true, anchor: .top)
                    .font(DS.Font.system(size: axisFontSize))
                    .foregroundStyle(DS.Colors.textSecondary)
            }
        }
        .chartLegend(.hidden)
        .chartOverlay { proxy in
            GeometryReader { geo in
                ZStack(alignment: .topLeading) {
                    Rectangle()
                        .fill(.clear)
                        .contentShape(Rectangle())
                        .gesture(ChartScrubGesture(
                            start: .horizontalDrag,
                            onChange: { scrub(to: $0.x, proxy: proxy, geo: geo) },
                            onEnd: endScrub
                        ))

                    if let highlight {
                        tooltip(for: highlight)
                            .frame(width: tooltipWidth)
                            .offset(x: tooltipX(for: highlight, proxy: proxy, geo: geo), y: 4)
                            .allowsHitTesting(false)
                    }
                }
            }
        }
        .frame(height: 156)
    }

    private var yTicks: [Int] {
        maxValueMinor > 1 ? [0, maxValueMinor / 2, maxValueMinor] : [0, 1]
    }

    private func axisAmount(_ minor: Int) -> String {
        let value = Double(minor) / pow(10, Double(currency.minorUnitExponent))
        return value.formatted(.number.notation(.compactName)
            .precision(.fractionLength(0...(value < 10 ? currency.minorUnitExponent : 1))))
    }


    @ChartContentBuilder
    private var ghostMarks: some ChartContent {
        ForEach(ghostPoints) { point in
            LineMark(
                x: .value("Bucket", point.start, unit: unit),
                y: .value("Previous expense", point.expenseMinor),
                series: .value("Series", "previousExpense")
            )
            .interpolationMethod(.stepCenter)
            .lineStyle(Self.ghostStroke)
            .foregroundStyle(DS.Colors.spent.opacity(0.62))
            .accessibilityLabel("Previous period, \(point.title)")
            .accessibilityValue("Expenses \(point.expenseText)")

            LineMark(
                x: .value("Bucket", point.start, unit: unit),
                y: .value("Previous income", point.incomeMinor),
                series: .value("Series", "previousIncome")
            )
            .interpolationMethod(.stepCenter)
            .lineStyle(Self.ghostStroke)
            .foregroundStyle(DS.Colors.leaf.opacity(0.62))
            .accessibilityLabel("Previous period, \(point.title)")
            .accessibilityValue("Income \(point.incomeText)")
        }

        if ghostPoints.count == 1, let point = ghostPoints.first {
            PointMark(
                x: .value("Bucket", point.start, unit: unit),
                y: .value("Previous expense", point.expenseMinor)
            )
            .symbolSize(26)
            .foregroundStyle(DS.Colors.spent.opacity(0.32))

            PointMark(
                x: .value("Bucket", point.start, unit: unit),
                y: .value("Previous income", point.incomeMinor)
            )
            .symbolSize(26)
            .foregroundStyle(DS.Colors.leaf.opacity(0.32))
        }
    }

    private func markOpacity(
        _ bar: StatisticsViewModel.Bar,
        selected: StatisticsViewModel.Bar?
    ) -> Double {
        guard let selected else { return 1 }
        return selected.start == bar.start ? 1 : 0.28
    }


    private func scrub(to x: CGFloat, proxy: ChartProxy, geo: GeometryProxy) {
        guard let plotFrame = proxy.plotFrame else { return }
        let plotRect = geo[plotFrame]
        guard plotRect.width > 0 else { return }
        let localX = min(max(x - plotRect.minX, 0), plotRect.width)
        guard let date: Date = proxy.value(atX: localX) else { return }
        selectNearest(to: date)
    }

    private func endScrub() {
        selectedStart = nil
        lastHapticStart = nil
    }

    private func selectNearest(to date: Date) {
        guard let nearest = bars.min(by: {
            abs($0.start.timeIntervalSince(date)) < abs($1.start.timeIntervalSince(date))
        }) else { return }

        if lastHapticStart == nil {
            HapticsEngine.shared.prepare()
        } else if lastHapticStart != nearest.start {
            HapticsEngine.shared.keyTap()
        }
        lastHapticStart = nearest.start
        selectedStart = nearest.start
    }


    private func tooltipX(
        for bar: StatisticsViewModel.Bar,
        proxy: ChartProxy,
        geo: GeometryProxy
    ) -> CGFloat {
        guard let plotFrame = proxy.plotFrame else { return 0 }
        let plotRect = geo[plotFrame]
        let center = plotRect.minX + (proxy.position(forX: bar.start) ?? plotRect.width / 2)
        return min(max(center - tooltipWidth / 2, 0), max(geo.size.width - tooltipWidth, 0))
    }

    private func tooltip(for bar: StatisticsViewModel.Bar) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(bar.title)
                .font(DS.Font.system(size: 11.5, weight: .semibold))
                .foregroundStyle(DS.Colors.textSecondary)
            tooltipRow(color: DS.Colors.spent, text: bar.expenseText)
            tooltipRow(color: DS.Colors.leaf, text: bar.incomeText)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .dsGlass(
            in: RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous),
            interactive: false,
            tint: DS.Colors.card.opacity(0.94)
        )
        .overlay {
            RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous)
                .stroke(DS.Colors.separator, lineWidth: 1)
        }
        .accessibilityHidden(true)
    }

    private func tooltipRow(color: Color, text: String) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(text)
                .font(DS.Font.system(size: 13, weight: .semibold))
                .foregroundStyle(DS.Colors.textPrimary)
                .monospacedDigit()
        }
    }
}


struct CategoryDonut: View {
    var slices: [StatisticsViewModel.CategoryRow]
    var centerAmount: String
    var centerCaption: String

    var body: some View {
        ZStack {
            Chart {
                ForEach(slices) { slice in
                    SectorMark(
                        angle: .value("Share", slice.share),
                        innerRadius: .ratio(0.76),
                        angularInset: 2
                    )
                    .cornerRadius(4)
                    .foregroundStyle(Color(hex: slice.colorHex))
                }
            }
            .chartLegend(.hidden)

            VStack(spacing: 2) {
                Text(centerAmount)
                    .font(DS.Font.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                Text(centerCaption)
                    .font(DS.Font.system(size: 16.5))
                    .foregroundStyle(DS.Colors.textTertiary)
            }
            .padding(.horizontal, 60)
        }
        .frame(height: 316)
    }
}

struct CategoryProgressRow: View {
    var row: StatisticsViewModel.CategoryRow
    var onTap: () -> Void
    var onToggleExpand: (() -> Void)?

    private var isChild: Bool { row.depth > 0 }
    private var rowHeight: CGFloat { isChild ? 44 : 50 }
    private var avatarSize: CGFloat { isChild ? 28 : 36 }
    private var titleSize: CGFloat { isChild ? 15 : 16.5 }
    private var fillOpacity: Double { isChild ? 0.10 : 0.18 }
    private var accent: Color { Color(hex: row.colorHex) }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                accent.opacity(fillOpacity)
                    .frame(width: max(geo.size.width * row.share, 46))

                HStack(spacing: 0) {
                    Button(action: onTap) { content }
                        .buttonStyle(.plain)

                    if let onToggleExpand {
                        expandButton(onToggleExpand)
                    }
                }
            }
        }
        .frame(height: rowHeight)
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous))
        .dsSurface(in: RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous))
    }

    private var content: some View {
        HStack(spacing: isChild ? 11 : 14) {
            if isChild {
                Capsule()
                    .fill(accent.opacity(0.5))
                    .frame(width: 3, height: 18)
            }

            CategoryAvatar(
                imageData: row.imageData,
                icon: row.icon,
                colorHex: row.colorHex,
                size: avatarSize
            )
            Text(row.name)
                .font(DS.Font.system(size: titleSize, weight: isChild ? .medium : .semibold))
                .foregroundStyle(isChild ? DS.Colors.textSecondary : DS.Colors.textPrimary)
                .lineLimit(1)
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 1) {
                Text(row.amountText)
                    .font(DS.Font.system(size: titleSize, weight: .semibold))
                    .foregroundStyle(isChild ? DS.Colors.textSecondary : DS.Colors.textPrimary)
                HStack(spacing: 6) {
                    if let deltaText = row.deltaText {
                        CategoryDeltaBadge(
                            text: deltaText, isUp: row.deltaIsUp, isGood: row.deltaIsGood
                        )
                    }
                    Text(row.percentText)
                        .font(DS.Font.system(size: 13))
                        .foregroundStyle(DS.Colors.textTertiary)
                }
            }
        }
        .padding(.leading, isChild ? 10 : 8)
        .padding(.trailing, onToggleExpand == nil ? 20 : 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }

    private func expandButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "chevron.down")
                .font(DS.Font.system(size: 12, weight: .bold))
                .foregroundStyle(DS.Colors.textSecondary)
                .rotationEffect(.degrees(row.isExpanded ? 180 : 0))
                .frame(width: 34, height: rowHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(row.isExpanded ? "Collapse \(row.name)" : "Expand \(row.name)")
        .animation(DS.Motion.snappy, value: row.isExpanded)
    }
}

struct CategoryDeltaBadge: View {
    var text: String
    var isUp: Bool
    var isGood: Bool

    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: isUp ? "arrow.up" : "arrow.down")
                .font(DS.Font.system(size: 9, weight: .bold))
            Text(text)
                .font(DS.Font.system(size: 12, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(isGood ? DS.Colors.green : DS.Colors.spent)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(isUp ? "Up \(text) vs previous period" : "Down \(text) vs previous period")
    }
}


struct MerchantRankRow: View {
    var row: StatisticsViewModel.MerchantRow

    private var accent: Color { DS.Colors.accent }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                accent.opacity(row.isUnattributed ? 0.06 : 0.14)
                    .frame(width: max(geo.size.width * row.share, 46))

                HStack(spacing: 12) {
                    Text(row.rank)
                        .font(DS.Font.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(DS.Colors.textTertiary)
                        .monospacedDigit()
                        .frame(width: 20, alignment: .leading)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.name)
                            .font(DS.Font.system(size: 16, weight: .semibold))
                            .foregroundStyle(
                                row.isUnattributed ? DS.Colors.textSecondary : DS.Colors.textPrimary
                            )
                            .lineLimit(1)
                        Text(row.countText)
                            .font(DS.Font.system(size: 12.5))
                            .foregroundStyle(DS.Colors.textTertiary)
                    }

                    Spacer(minLength: 8)

                    VStack(alignment: .trailing, spacing: 1) {
                        Text(row.amountText)
                            .font(DS.Font.system(size: 16, weight: .semibold))
                            .foregroundStyle(DS.Colors.textPrimary)
                            .lineLimit(1)
                        Text(row.percentText)
                            .font(DS.Font.system(size: 13))
                            .foregroundStyle(DS.Colors.textTertiary)
                    }
                }
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(height: 56)
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous))
        .dsSurface(in: RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}


struct SubscriptionRow: View {
    var row: StatisticsViewModel.RecurringRow

    var body: some View {
        HStack(spacing: 14) {
            CategoryAvatar(
                imageData: row.imageData,
                icon: row.icon,
                colorHex: row.colorHex,
                size: 36
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(row.name)
                    .font(DS.Font.system(size: 16, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .lineLimit(1)
                Text(row.caption)
                    .font(DS.Font.system(size: 12.5))
                    .foregroundStyle(DS.Colors.textTertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(row.amountText)
                .font(DS.Font.system(size: 16, weight: .semibold))
                .foregroundStyle(DS.Colors.textPrimary)
                .lineLimit(1)
        }
        .padding(.horizontal, DS.Spacing.cardPadding)
        .frame(height: 58)
        .accessibilityElement(children: .combine)
    }
}


struct BudgetBarRow: View {
    var row: StatisticsViewModel.BudgetRow

    private var statusColor: Color {
        switch row.status {
        case .over: DS.Colors.spent
        case .warning: DS.Colors.orange
        case .onTrack: DS.Colors.leaf
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                CategoryAvatar(
                    imageData: row.imageData,
                    icon: row.icon,
                    colorHex: row.colorHex,
                    size: 30
                )
                Text(row.name)
                    .font(DS.Font.system(size: 16, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(row.spentText)
                    .font(DS.Font.system(size: 15, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                Text("/ \(row.limitText)")
                    .font(DS.Font.system(size: 13))
                    .foregroundStyle(DS.Colors.textTertiary)
            }

            HStack(spacing: 10) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(DS.Colors.separator)
                        Capsule()
                            .fill(statusColor)
                            .frame(width: max(geo.size.width * row.ratio, row.ratio > 0 ? 4 : 0))
                    }
                }
                .frame(height: 6)

                Text(row.statusText)
                    .font(DS.Font.system(size: 12.5, weight: .medium))
                    .foregroundStyle(statusColor)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, DS.Spacing.cardPadding)
        .frame(height: 68)
        .accessibilityElement(children: .combine)
    }
}


struct FilterSummaryBar: View {
    var summary: String
    var onTap: () -> Void
    var onClear: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onTap) {
                HStack(spacing: 8) {
                    Image(systemName: "line.3.horizontal.decrease")
                        .font(DS.Font.system(size: 12, weight: .bold))
                    Text(summary)
                        .font(DS.Font.system(size: 13.5, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .foregroundStyle(DS.Colors.accent)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button(action: onClear) {
                Image(systemName: "xmark")
                    .font(DS.Font.system(size: 12, weight: .bold))
                    .foregroundStyle(DS.Colors.accent)
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Clear filters")
        }
        .padding(.leading, 14)
        .frame(height: 40)
        .dsGlassCapsule(interactive: false, tint: DS.Colors.leafSoft)
    }
}

struct BreakdownAxisToggle: View {
    @Binding var axis: StatisticsViewModel.BreakdownAxis
    @Namespace private var thumbNamespace

    var body: some View {
        DSGlassGroup(spacing: 4) {
            HStack(spacing: 4) {
                segment(.category, title: "Categories")
                segment(.merchant, title: "Merchants")
            }
            .padding(3)
        }
        .dsSurfaceCapsule(elevated: false)
    }

    private func segment(
        _ value: StatisticsViewModel.BreakdownAxis, title: String
    ) -> some View {
        let isActive = axis == value
        return Button {
            axis = value
            HapticsEngine.shared.keyTap()
        } label: {
            Text(title)
                .font(DS.Font.system(size: 14, weight: .semibold))
                .foregroundStyle(isActive ? DS.Colors.accent : DS.Colors.textSecondary)
                .frame(maxWidth: .infinity)
                .frame(height: 34)
                .dsGlassCapsuleID(value, in: thumbNamespace, active: isActive, tint: DS.Colors.leafSoft)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .animation(DS.Motion.snappy, value: isActive)
    }
}

struct PeriodSelector: View {
    var title: String
    var canGoBack: Bool = true
    var canGoForward: Bool
    var onPrev: () -> Void
    var onNext: () -> Void
    var onTapTitle: () -> Void = {}
    var onExport: (() -> Void)?
    var isExporting: Bool = false
    var canExport: Bool = true

    var body: some View {
        HStack(spacing: 8) {
            arrow("chevron.left", label: "Previous period", enabled: canGoBack, action: onPrev)
            Button(action: onTapTitle) {
                HStack(spacing: 8) {
                    Text(title)
                        .font(DS.Font.system(size: 16.5, weight: .semibold))
                        .foregroundStyle(DS.Colors.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Image(systemName: "chevron.down")
                        .font(DS.Font.system(size: 12, weight: .bold))
                        .foregroundStyle(DS.Colors.textPrimary)
                }
                .frame(maxWidth: .infinity)
                .frame(height: DS.Size.iconButton)
                .dsSurfaceCapsule(elevated: false)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            arrow("chevron.right", label: "Next period", enabled: canGoForward, action: onNext)
            if let onExport { exportButton(onExport) }
        }
    }

    private func exportButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                if isExporting {
                    ProgressView()
                        .controlSize(.small)
                        .tint(DS.Colors.textSecondary)
                } else {
                    Image(systemName: "square.and.arrow.up")
                        .font(DS.Font.system(size: DS.Size.iconGlyph, weight: .semibold))
                        .foregroundStyle(canExport ? DS.Colors.textPrimary : DS.Colors.textDisabled)
                }
            }
            .frame(width: DS.Size.iconButton, height: DS.Size.iconButton)
            .dsSurfaceCircle()
        }
        .buttonStyle(.plain)
        .disabled(!canExport || isExporting)
        .accessibilityLabel("Export this period")
    }

    private func arrow(_ symbol: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(DS.Font.system(size: DS.Size.iconGlyph, weight: .semibold))
                .foregroundStyle(enabled ? DS.Colors.textPrimary : DS.Colors.textDisabled)
                .frame(width: DS.Size.iconButton, height: DS.Size.iconButton)
                .dsSurfaceCircle()
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

struct KindToggle: View {
    @Binding var kind: StatsAggregator.BreakdownKind
    @Namespace private var thumbNamespace

    var body: some View {
        DSGlassGroup(spacing: 0) {
            HStack(spacing: 0) {
                segment(.income, icon: "arrow.down.left", title: "Income", color: DS.Colors.green)
                segment(.expense, icon: "arrow.up.right", title: "Expense", color: DS.Colors.spent)
            }
            .padding(4)
        }
        .background(DS.Colors.tray, in: Capsule())
    }

    private func segment(
        _ value: StatsAggregator.BreakdownKind, icon: String, title: String, color: Color
    ) -> some View {
        let active = kind == value
        return Button {
            kind = value
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(DS.Font.system(size: 13, weight: .bold))
                    .foregroundStyle(color)
                if active {
                    Text(title)
                        .font(DS.Font.system(size: 14, weight: .semibold))
                        .foregroundStyle(DS.Colors.textPrimary)
                }
            }
            .padding(.horizontal, active ? 14 : 10)
            .frame(height: DS.Size.iconButton - 8)
            .dsGlassCapsuleID(value, in: thumbNamespace, active: active)
        }
        .buttonStyle(.plain)
        .animation(DS.Motion.snappy, value: active)
    }
}

struct MiniTrend: View {
    var values: [Int]
    var color: Color
    var lineWidth: CGFloat = 2
    var showsDot: Bool = false

    var body: some View {
        GeometryReader { geo in
            let pts = points(in: geo.size)
            ZStack {
                if pts.count >= 2 {
                    area(pts, height: geo.size.height)
                        .fill(
                            LinearGradient(
                                colors: [color.opacity(0.22), .clear],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    line(pts)
                        .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
                    if showsDot, let last = pts.last {
                        Circle().fill(color).frame(width: lineWidth * 2.4, height: lineWidth * 2.4)
                            .position(last)
                    }
                } else {
                    Rectangle()
                        .fill(color.opacity(0.3))
                        .frame(height: lineWidth)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func points(in size: CGSize) -> [CGPoint] {
        guard values.count >= 2 else { return [] }
        let maxV = values.max() ?? 0
        let minV = values.min() ?? 0
        let range = Swift.max(1, maxV - minV)
        let stepX = values.count > 1 ? size.width / CGFloat(values.count - 1) : size.width
        let pad = lineWidth
        let usableH = Swift.max(1, size.height - pad * 2)
        return values.enumerated().map { index, value in
            let norm = CGFloat(value - minV) / CGFloat(range)
            return CGPoint(x: CGFloat(index) * stepX, y: pad + (1 - norm) * usableH)
        }
    }

    private func line(_ pts: [CGPoint]) -> Path {
        var path = Path()
        path.addLines(pts)
        return path
    }

    private func area(_ pts: [CGPoint], height: CGFloat) -> Path {
        var path = Path()
        guard let first = pts.first, let last = pts.last else { return path }
        path.move(to: CGPoint(x: first.x, y: height))
        path.addLine(to: first)
        for point in pts.dropFirst() { path.addLine(to: point) }
        path.addLine(to: CGPoint(x: last.x, y: height))
        path.closeSubpath()
        return path
    }
}

struct SummaryDetailView: View {
    struct Point: Identifiable, Hashable {
        let date: Date
        let value: Int
        var id: Date { date }
    }

    let title: String
    let value: String
    let delta: String?
    let deltaGoodWhenDown: Bool
    let periodText: String
    let previousPeriodText: String?
    let previousValueText: String?
    let points: [Point]
    let granularity: StatsAggregator.Granularity
    let categories: [StatisticsViewModel.CategoryRow]
    let color: Color
    var onToggleCategory: (UUID) -> Void
    var onClose: () -> Void

    var body: some View {
        ZStack(alignment: .top) {
            AuraBackground()

            VStack(spacing: 0) {
                header

                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(value.isEmpty ? "—" : value)
                            .font(DS.Font.system(size: 46, weight: .bold, design: .rounded))
                            .foregroundStyle(DS.Colors.textPrimary)
                            .minimumScaleFactor(0.4)
                            .lineLimit(1)
                            .padding(.top, 8)

                        deltaBadge

                        if points.contains(where: { $0.value != 0 }) {
                            chart
                                .frame(height: 220)
                                .padding(.top, 24)
                        } else {
                            Text("No activity in this period.")
                                .font(DS.Font.system(size: 15))
                                .foregroundStyle(DS.Colors.textSecondary)
                                .padding(.top, 24)
                        }

                        comparisonRows
                            .padding(.top, 20)

                        if !categories.isEmpty {
                            categoryCard
                                .padding(.top, 22)
                        }

                        Color.clear.frame(height: 30)
                    }
                    .padding(.horizontal, DS.Spacing.margin)
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    @ViewBuilder private var deltaBadge: some View {
        if let delta {
            let tone = DeltaTone(delta, goodWhenDown: deltaGoodWhenDown)
            HStack(spacing: 4) {
                if let arrow = tone.arrow {
                    Image(systemName: arrow)
                        .font(DS.Font.system(size: 11, weight: .bold))
                }
                Text(delta)
                    .font(DS.Font.system(size: 14, weight: .semibold))
                Text("vs last period")
                    .font(DS.Font.system(size: 14))
                    .foregroundStyle(DS.Colors.textSecondary)
            }
            .foregroundStyle(tone.color)
            .padding(.top, 10)
        }
    }

    private var chart: some View {
        Chart {
            ForEach(points) { point in
                AreaMark(x: .value("Day", point.date), y: .value("Amount", point.value))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(
                        LinearGradient(
                            colors: [color.opacity(0.22), .clear],
                            startPoint: .top, endPoint: .bottom
                        )
                    )
                LineMark(x: .value("Day", point.date), y: .value("Amount", point.value))
                    .interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(color)
            }
            if let last = points.last {
                PointMark(x: .value("Day", last.date), y: .value("Amount", last.value))
                    .symbolSize(70)
                    .foregroundStyle(color)
            }
        }
        .chartXScale(range: .plotDimension(padding: 8))
        .chartYAxis(.hidden)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: granularity == .day ? 8 : 6)) { _ in
                AxisValueLabel(format: granularity.axisDateFormat, anchor: .top)
                    .font(DS.Font.system(size: 12))
                    .foregroundStyle(DS.Colors.textTertiary)
            }
        }
    }

    private var comparisonRows: some View {
        VStack(spacing: 12) {
            comparisonRow(dotColor: color, title: periodText, value: value)
            if let previousPeriodText, let previousValueText {
                comparisonRow(dotColor: DS.Colors.textDisabled, title: previousPeriodText, value: previousValueText)
            }
        }
    }

    private func comparisonRow(dotColor: Color, title: String, value: String) -> some View {
        HStack(spacing: 10) {
            Circle().fill(dotColor).frame(width: 9, height: 9)
            Text(title)
                .font(DS.Font.system(size: 15, weight: .medium))
                .foregroundStyle(DS.Colors.textPrimary)
            Spacer(minLength: 8)
            Text(value.isEmpty ? "—" : value)
                .font(DS.Font.system(size: 15, weight: .semibold))
                .foregroundStyle(DS.Colors.textSecondary)
        }
    }

    private var categoryCard: some View {
        VStack(spacing: 0) {
            ForEach(Array(categories.enumerated()), id: \.element.id) { index, row in
                if index > 0 {
                    DS.Colors.separator.frame(height: 1).padding(.leading, 66)
                }
                if row.isExpandable {
                    Button {
                        onToggleCategory(row.categoryId)
                        HapticsEngine.shared.keyTap()
                    } label: {
                        categoryRow(row)
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(row.isExpanded ? "Expanded" : "Collapsed")
                } else {
                    categoryRow(row)
                }
            }
        }
        .padding(.vertical, 4)
        .dsSurfaceCard(cornerRadius: DS.Radius.card)
    }

    private func categoryRow(_ row: StatisticsViewModel.CategoryRow) -> some View {
        HStack(spacing: 12) {
            CategoryAvatar(
                imageData: row.imageData,
                icon: row.icon,
                colorHex: row.colorHex,
                size: 40
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(row.name)
                    .font(DS.Font.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .lineLimit(1)
                Text(row.percentText)
                    .font(DS.Font.system(size: 13))
                    .foregroundStyle(DS.Colors.textTertiary)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(row.amountText)
                    .font(DS.Font.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                if let deltaText = row.deltaText {
                    CategoryDeltaBadge(text: deltaText, isUp: row.deltaIsUp, isGood: row.deltaIsGood)
                }
            }
        }
        .padding(.leading, row.depth > 0 ? 28 : 0)
        .padding(.horizontal, 14)
        .frame(height: 60)
        .contentShape(Rectangle())
    }

    private var header: some View {
        ZStack {
            Text(title)
                .font(DS.Font.system(size: 17, weight: .semibold))
                .foregroundStyle(DS.Colors.textPrimary)
            HStack {
                Spacer()
                CircleIconButton(systemName: "arrow.down.right.and.arrow.up.left", tint: DS.Colors.textPrimary) {
                    HapticsEngine.shared.keyTap()
                    onClose()
                }
                .accessibilityLabel("Collapse")
            }
        }
        .padding(.horizontal, DS.Spacing.margin)
        .padding(.top, 10)
        .padding(.bottom, 6)
    }
}

struct DeltaTone {
    let arrow: String?
    let color: Color

    init(_ delta: String, goodWhenDown: Bool) {
        let isUp = delta.hasPrefix("+")
        guard isUp || delta.hasPrefix("-") else {
            arrow = nil
            color = DS.Colors.textTertiary
            return
        }
        arrow = isUp ? "arrow.up.right" : "arrow.down.right"
        color = (goodWhenDown ? !isUp : isUp) ? DS.Colors.green : DS.Colors.spent
    }
}

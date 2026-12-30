import SwiftUI
import Charts

struct AuraBackground: View {
    var body: some View {
        DS.Colors.background.ignoresSafeArea()
    }
}

struct BalanceSparkline: View {
    var points: [BalancePoint]
    var tips: [HomeBalanceModel.BalanceTip] = []
    var onScrubChange: (Bool) -> Void = { _ in }
    var hidesAxis: Bool = false
    var plotHeight: CGFloat = 92

    @State private var selectedDay: Date?
    @State private var lastHapticDay: Date?
    @State private var isScrubbing = false

    private enum Layout {
        static let panelWidth: CGFloat = 168
        static let panelInset: CGFloat = 2
        static let markerSize: CGFloat = 74
    }

    private var isFlat: Bool { Set(points.map(\.valueMinor)).count <= 1 }

    private var selectedTip: HomeBalanceModel.BalanceTip? {
        guard let selectedDay else { return nil }
        return tips.first { $0.day == selectedDay }
    }

    private var domain: ClosedRange<Int> {
        let values = points.map(\.valueMinor)
        guard let lowest = values.min(), let highest = values.max(), lowest != highest else {
            let value = points.first?.valueMinor ?? 0
            return (value - 1)...(value + 6)
        }
        let padding = Swift.max(1, (highest - lowest) / 5)
        return (lowest - padding)...(highest + padding)
    }

    var body: some View {
        let highlight = selectedTip
        return Chart {
            ForEach(points, id: \.day) { point in
                AreaMark(
                    x: .value("Day", point.day, unit: .day),
                    yStart: .value("Base", domain.lowerBound),
                    yEnd: .value("Balance", point.valueMinor)
                )
                .interpolationMethod(.catmullRom)
                .foregroundStyle(
                    LinearGradient(
                        stops: [
                            .init(color: DS.Colors.leaf.opacity(isFlat ? 0.12 : 0.26), location: 0),
                            .init(color: DS.Colors.leaf.opacity(isFlat ? 0.05 : 0.12), location: 0.78),
                            .init(color: .clear, location: 1.0),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

                LineMark(
                    x: .value("Day", point.day, unit: .day),
                    y: .value("Balance", point.valueMinor)
                )
                .interpolationMethod(.catmullRom)
                .lineStyle(StrokeStyle(lineWidth: isFlat ? 2 : 2.6, lineCap: .round))
                .foregroundStyle(DS.Colors.leaf.opacity(isFlat ? 0.35 : 1))
            }

            if let highlight {
                RuleMark(x: .value("Selected day", highlight.day, unit: .day))
                    .foregroundStyle(DS.Colors.textSecondary.opacity(0.55))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))

                PointMark(
                    x: .value("Selected day", highlight.day, unit: .day),
                    y: .value("Selected balance", highlight.valueMinor)
                )
                .symbolSize(Layout.markerSize)
                .foregroundStyle(DS.Colors.leaf)
            }
        }
        .chartYScale(domain: domain)
        .chartYAxis(.hidden)
        .modifier(SparklineXAxis(hidesAxis: hidesAxis))
        .chartLegend(.hidden)
        .chartOverlay { proxy in
            GeometryReader { geo in
                ZStack(alignment: .topLeading) {
                    Rectangle()
                        .fill(.clear)
                        .contentShape(Rectangle())
                        .gesture(ChartScrubGesture(
                            start: .hold,
                            onChange: { scrub(atX: $0.x, proxy: proxy, geo: geo) },
                            onEnd: endScrub
                        ))

                    if let highlight {
                        panel(highlight)
                            .frame(width: Layout.panelWidth)
                            .offset(
                                x: panelX(for: highlight, proxy: proxy, geo: geo),
                                y: Layout.panelInset
                            )
                            .allowsHitTesting(false)
                    }
                }
            }
        }
        .frame(height: plotHeight)
        .accessibilityLabel("Balance over the last days")
        .accessibilityValue(accessibilityValue)
        .accessibilityHint("Swipe up or down to walk the balance day by day")
        .accessibilityAdjustableAction(adjustSelection)
    }


    private func scrub(atX x: CGFloat, proxy: ChartProxy, geo: GeometryProxy) {
        if !isScrubbing {
            guard !tips.isEmpty else { return }
            isScrubbing = true
            onScrubChange(true)
            HapticsEngine.shared.prepare()
        }
        select(atX: x, proxy: proxy, geo: geo)
    }

    private func endScrub() {
        guard isScrubbing || selectedDay != nil else { return }
        selectedDay = nil
        lastHapticDay = nil
        guard isScrubbing else { return }
        isScrubbing = false
        onScrubChange(false)
    }

    private func select(atX x: CGFloat, proxy: ChartProxy, geo: GeometryProxy) {
        guard let plotFrame = proxy.plotFrame else { return }
        let plotRect = geo[plotFrame]
        guard plotRect.width > 0 else { return }
        let localX = min(max(x - plotRect.minX, 0), plotRect.width)
        guard let date: Date = proxy.value(atX: localX) else { return }
        selectNearest(to: date)
    }

    private func selectNearest(to date: Date) {
        guard let nearest = tips.min(by: {
            abs($0.day.timeIntervalSince(date)) < abs($1.day.timeIntervalSince(date))
        }) else { return }

        if let lastHapticDay, lastHapticDay != nearest.day {
            HapticsEngine.shared.keyTap()
        }
        lastHapticDay = nearest.day
        selectedDay = nearest.day
    }

    private func adjustSelection(_ direction: AccessibilityAdjustmentDirection) {
        guard !tips.isEmpty else { return }
        let current = selectedTip.flatMap { tips.firstIndex(of: $0) } ?? tips.count - 1
        let next: Int
        switch direction {
        case .increment: next = min(current + 1, tips.count - 1)
        case .decrement: next = max(current - 1, 0)
        @unknown default: next = current
        }
        selectNearest(to: tips[next].day)
    }

    private var accessibilityValue: String {
        guard let selectedTip else { return tips.last?.balanceText ?? "" }
        return "\(selectedTip.dayTitle), \(selectedTip.balanceText), that day \(selectedTip.changeText)"
    }


    private func panelX(
        for tip: HomeBalanceModel.BalanceTip,
        proxy: ChartProxy,
        geo: GeometryProxy
    ) -> CGFloat {
        guard let plotFrame = proxy.plotFrame else { return 0 }
        let plotRect = geo[plotFrame]
        let center = plotRect.minX + (proxy.position(forX: tip.day) ?? plotRect.width / 2)
        return min(
            max(center - Layout.panelWidth / 2, 0),
            max(geo.size.width - Layout.panelWidth, 0)
        )
    }

    private func panel(_ tip: HomeBalanceModel.BalanceTip) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(tip.dayTitle)
                .font(DS.Font.system(size: 11.5, weight: .semibold))
                .foregroundStyle(DS.Colors.textSecondary)
            panelRow(title: "That day", value: tip.changeText)
            panelRow(title: "Balance", value: tip.balanceText)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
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

    private func panelRow(title: String, value: String) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(DS.Font.system(size: 12))
                .foregroundStyle(DS.Colors.textTertiary)
            Spacer(minLength: 4)
            Text(value)
                .font(DS.Font.system(size: 13, weight: .semibold))
                .foregroundStyle(DS.Colors.textPrimary)
                .monospacedDigit()
        }
    }
}

private struct SparklineXAxis: ViewModifier {
    var hidesAxis: Bool

    func body(content: Content) -> some View {
        if hidesAxis {
            content.chartXAxis(.hidden)
        } else {
            content.chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { value in
                    AxisValueLabel(anchor: value.index == value.count - 1 ? .topTrailing : .top) {
                        if let day = value.as(Date.self) {
                            Text(Formatters.dayMonth(day))
                                .font(DS.Font.system(size: 11))
                                .foregroundStyle(DS.Colors.textTertiary)
                        }
                    }
                }
            }
        }
    }
}

struct QuickAction: Identifiable {
    let id = UUID()
    var title: String
    var icon: String
    var isEnabled: Bool = true
    var action: () -> Void = {}
}

struct QuickActionsRow: View {
    var actions: [QuickAction]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 16) {
                ForEach(actions) { action in
                    Button {
                        guard action.isEnabled else { return }
                        HapticsEngine.shared.action()
                        action.action()
                    } label: {
                        VStack(spacing: 8) {
                            Image(systemName: action.icon)
                                .font(DS.Font.system(size: 20, weight: .medium))
                                .foregroundStyle(action.isEnabled ? DS.Colors.accent : DS.Colors.textDisabled)
                                .frame(width: 62, height: 62)
                                .dsSurfaceCircle()
                            Text(action.title)
                                .font(DS.Font.system(size: 13, weight: .medium))
                                .foregroundStyle(action.isEnabled ? DS.Colors.textPrimary : DS.Colors.textDisabled)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .opacity(action.isEnabled ? 1 : 0.55)
                }
            }
            .padding(.horizontal, DS.Spacing.margin)
            .padding(.vertical, 4)
        }
    }
}

struct ActivityRow: View {
    var row: HomeViewModel.OperationRow

    private var amountColor: Color {
        if row.isTransfer { return DS.Colors.blue }
        return row.isIncome ? DS.Colors.green : DS.Colors.textPrimary
    }

    var body: some View {
        HomeRow(title: row.title, subtitle: row.subtitle, amountText: row.amountText, amountColor: amountColor) {
            CategoryAvatar(
                imageData: row.imageData,
                icon: row.iconSymbol,
                colorHex: row.iconColorHex,
                size: DS.Size.rowIcon
            )
        }
    }
}

struct GlassSection<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content.dsSurfaceCard()
    }
}

private enum PredictTone {
    static let tooltip = DS.Colors.card.opacity(0.94)
    static let line = DS.Colors.textPrimary
    static let forecast = DS.Colors.accent
    static let event = DS.Colors.leaf
    static let primaryText = DS.Colors.textPrimary
    static let secondaryText = DS.Colors.textSecondary
    static let tertiaryText = DS.Colors.textTertiary
    static let grid = DS.Colors.textPrimary.opacity(0.09)
    static let zero = DS.Colors.spent.opacity(0.55)
}

struct PredictInsightView: View {
    let viewModel: HomeViewModel
    let deps: AppDependencies
    var onDismiss: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var showPeriodPicker = false
    @State private var showMethodology = false
    @State private var showFinancialScore = false
    @State private var financialScoreModel: FinancialScoreViewModel?

    private var gridColumns: [GridItem] {
        if dynamicTypeSize.isAccessibilitySize {
            return [GridItem(.flexible(), spacing: 12)]
        }
        return [
            GridItem(.flexible(minimum: 0), spacing: 12),
            GridItem(.flexible(minimum: 0), spacing: 12),
        ]
    }

    var body: some View {
        ZStack {
            AuraBackground()

            VStack(spacing: 0) {
                header
                    .padding(.horizontal, DS.Spacing.margin)
                    .padding(.vertical, 8)

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        topPanel
                        historyHeader
                        insightTiles
                        insightNote
                    }
                    .padding(.horizontal, DS.Spacing.margin)
                    .padding(.top, 12)
                    .padding(.bottom, 24)
                }
                .scrollIndicators(.hidden)
                .clipped()
            }
        }
        .sheet(isPresented: $showPeriodPicker) {
            PeriodPickerSheet(selected: viewModel.forecast.period, allowsAllTime: false) { period in
                Task { await viewModel.forecast.selectPeriod(period) }
            }
        }
        .sheet(isPresented: $showMethodology) { methodologySheet }
        .sheet(isPresented: $showFinancialScore) {
            FinancialScoreView(deps: deps)
        }
        .task(id: deps.dataRevision) {
            let model = financialScoreModel ?? FinancialScoreViewModel(deps: deps)
            financialScoreModel = model
            await model.load()
        }
    }

    private var financialScoreEntry: some View {
        Button {
            HapticsEngine.shared.keyTap()
            showFinancialScore = true
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 6) {
                    Text("Financial Score")
                        .font(DS.Font.system(size: 16, weight: .semibold))
                        .foregroundStyle(DS.Colors.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Image(systemName: "gauge.with.dots.needle.67percent")
                        .font(DS.Font.system(size: 15, weight: .semibold))
                        .foregroundStyle(DS.Colors.textTertiary)
                }
                Spacer(minLength: 8)
                ZStack {
                    Circle()
                        .trim(from: 0, to: 0.75)
                        .stroke(DS.Colors.leafSoft, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                        .rotationEffect(.degrees(135))
                    Circle()
                        .trim(from: 0, to: 0.75 * CGFloat(financialScoreModel?.score?.total ?? 0) / 100)
                        .stroke(DS.Colors.leaf, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                        .rotationEffect(.degrees(135))
                    VStack(spacing: 0) {
                        Text(financialScoreModel?.score?.total.map(String.init) ?? "—")
                            .font(DS.Font.system(size: 32, weight: .bold, design: .rounded))
                            .foregroundStyle(DS.Colors.textPrimary)
                            .monospacedDigit()
                            .minimumScaleFactor(0.7)
                            .lineLimit(1)
                        Text("out of 100")
                            .font(DS.Font.system(size: 11, weight: .medium))
                            .foregroundStyle(DS.Colors.textTertiary)
                    }
                }
                .frame(width: 96, height: 96)
                .frame(maxWidth: .infinity)
                Spacer(minLength: 0)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: 156, alignment: .topLeading)
            .background(DS.Colors.card.opacity(0.60), in: RoundedRectangle(cornerRadius: DS.Radius.card))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Financial Score, \(financialScoreModel?.scoreText ?? "unavailable"). \(financialScoreModel?.tileCaption ?? "Loading score")")
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens score breakdown for the current budget period across all accounts")
    }

    private var topPanel: some View {
        VStack(alignment: .leading, spacing: 24) {
            forecastHero
            trajectoryCard
        }
        .padding(.bottom, 8)
    }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Forecast")
                    .font(DS.Font.system(size: 26, weight: .bold))
                    .foregroundStyle(PredictTone.primaryText)
                Text(viewModel.selectedAccountName)
                    .font(DS.Font.system(size: 13, weight: .medium))
                    .foregroundStyle(PredictTone.secondaryText)
            }
            Spacer()
            CircleIconButton(systemName: "xmark", tint: DS.Colors.textPrimary) {
                HapticsEngine.shared.keyTap()
                onDismiss()
            }
            .accessibilityLabel("Close forecast")
        }
    }

    private var historyHeader: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                Text("Your activity")
                    .font(DS.Font.system(size: 19, weight: .semibold))
                    .foregroundStyle(PredictTone.primaryText)
                Spacer(minLength: 8)
                periodSelector
            }
            if !viewModel.forecast.savedShareText.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "leaf")
                    Text(viewModel.forecast.savedShareText)
                }
                .font(DS.Font.system(size: 12, weight: .medium))
                .foregroundStyle(PredictTone.secondaryText)
            }
        }
    }

    private var periodSelector: some View {
        Button {
            HapticsEngine.shared.keyTap()
            showPeriodPicker = true
        } label: {
            HStack(spacing: 6) {
                Text(periodMenuTitle)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Image(systemName: "chevron.down")
                    .font(DS.Font.system(size: 9, weight: .semibold))
            }
            .font(DS.Font.system(size: 12, weight: .medium))
            .foregroundStyle(PredictTone.secondaryText)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Activity period, \(periodMenuTitle)")
        .animation(DS.Motion.snappy, value: viewModel.forecast.period.id)
    }

    private var periodMenuTitle: String {
        switch viewModel.forecast.period {
        case .thisWeek:
            "This Week"
        case .thisMonth:
            "This Month"
        case .thisYear:
            "This Year"
        case .custom:
            viewModel.forecast.predictionPeriodText
        default:
            viewModel.forecast.predictionPeriodText
        }
    }

    private var forecastHero: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(hasProjection ? "Expected spending" : "Recorded spending", systemImage: "arrow.up.right")
                    .font(DS.Font.system(size: 13, weight: .medium))
                    .foregroundStyle(DS.Colors.spent)
                Spacer(minLength: 8)
            }
            Text(hasProjection ? viewModel.forecast.expectedExpensesText : viewModel.forecast.projectedSpentText)
                .font(DS.Font.system(size: 44, weight: .semibold))
                .tracking(-1.5)
                .foregroundStyle(PredictTone.primaryText)
                .minimumScaleFactor(0.44)
                .lineLimit(1)
                .contentTransition(.numericText())
                .monospacedDigit()
            Text(viewModel.forecast.forecastDateRangeText)
                .font(DS.Font.system(size: 13, weight: .medium))
                .foregroundStyle(PredictTone.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var remainingBalance: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(viewModel.forecast.remainingBalanceTitle)
                    .font(DS.Font.system(size: 14, weight: .medium))
                    .foregroundStyle(PredictTone.primaryText)
                Spacer(minLength: 8)
                Image(systemName: "wallet.bifold")
                    .foregroundStyle(DS.Colors.accent)
            }
            Text(viewModel.forecast.predictedBalanceText)
                .font(DS.Font.system(size: 30, weight: .semibold))
                .tracking(-0.7)
                .foregroundStyle(viewModel.forecast.lowestBalanceIsNegative ? DS.Colors.spent : DS.Colors.accent)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .contentTransition(.numericText())
            if hasProjection {
                Text("Today \(viewModel.forecast.availableToSpendText) · includes expected income and transfers")
                    .font(DS.Font.system(size: 11, weight: .medium))
                    .foregroundStyle(PredictTone.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if hasProjection, viewModel.forecast.lowestBalanceIsNegative {
                Label(viewModel.forecast.lowestBalanceDetailText, systemImage: "exclamationmark.triangle")
                    .font(DS.Font.system(size: 12, weight: .medium))
                    .foregroundStyle(DS.Colors.spent)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.Colors.leafSoft, in: RoundedRectangle(cornerRadius: DS.Radius.card))
        .accessibilityElement(children: .combine)
    }

    private var hasProjection: Bool {
        !viewModel.forecast.predictionForecastPoints.isEmpty
    }

    private var trajectoryCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            if hasProjection || viewModel.forecast.actualSpendingPoints.count > 1 {
                PredictionSpendingChart(
                    actual: hasProjection ? [] : viewModel.forecast.actualSpendingPoints,
                    forecast: viewModel.forecast.projectedSpendingPoints,
                    low: viewModel.forecast.spendingLowPoints,
                    high: viewModel.forecast.spendingHighPoints,
                    currency: legendCurrency
                )
                HStack {
                    legend(color: DS.Colors.spent, title: "Cumulative spending", dashed: hasProjection)
                    Spacer(minLength: 8)
                    Button {
                        showMethodology = true
                    } label: {
                        Image(systemName: "info.circle")
                            .font(DS.Font.system(size: 14))
                            .foregroundStyle(PredictTone.secondaryText)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("How spending and remaining balance are estimated")
                }
                if !hasProjection {
                    Text(viewModel.forecast.forecastStateText)
                        .font(DS.Font.system(size: 12))
                        .foregroundStyle(PredictTone.secondaryText)
                }
            } else {
                forecastEmptyState
            }
            remainingBalance
        }
        .padding(.bottom, 12)
    }

    private var forecastEmptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "chart.line.uptrend.xyaxis")
                .font(DS.Font.system(size: 30, weight: .semibold))
                .foregroundStyle(PredictTone.tertiaryText)
            Text("Forecast is still learning")
                .font(DS.Font.system(size: 16, weight: .semibold))
                .foregroundStyle(PredictTone.primaryText)
            if !viewModel.forecast.forecastStateText.isEmpty {
                Text(viewModel.forecast.forecastStateText)
                    .font(DS.Font.system(size: 13, weight: .medium))
                    .foregroundStyle(PredictTone.secondaryText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 194)
        .padding(.horizontal, 8)
    }

    private var legendCurrency: Currency { viewModel.selectedAccount?.currency ?? AppSettings.shared.mainCurrency }
    private func legend(color: Color, title: String, dashed: Bool) -> some View {
        HStack(spacing: 7) {
            if dashed {
                HStack(spacing: 3) {
                    ForEach(0..<3, id: \.self) { _ in
                        Capsule()
                            .fill(color)
                            .frame(width: 5, height: 2.5)
                    }
                }
                .frame(width: 21)
            } else {
                Capsule()
                    .fill(color)
                    .frame(width: 21, height: 2.5)
            }
            Text(title)
                .font(DS.Font.system(size: 11.5, weight: .medium))
                .foregroundStyle(PredictTone.secondaryText)
                .lineLimit(1)
        }
    }

    private var insightTiles: some View {
        LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 12) {
            metricTile(
                title: "Daily spending",
                value: viewModel.forecast.dailyAverageSpendingText,
                icon: "calendar"
            )
            highlightTile(
                title: "Largest expense",
                highlight: viewModel.forecast.largestExpense
            )
            highlightTile(
                title: "Largest income",
                highlight: viewModel.forecast.largestIncome
            )
            metricTile(
                title: "Most expensive day",
                caption: viewModel.forecast.mostExpensiveDayCaptionText,
                value: viewModel.forecast.mostExpensiveDayText,
                icon: "bag"
            )
            metricTile(
                title: "No-spending streak",
                caption: viewModel.forecast.noSpendingStreakCaption,
                value: viewModel.forecast.noSpendingStreakText,
                icon: "flame.fill",
                iconColor: DS.Colors.spent,
                valueTrailing: true
            )
            metricTile(
                title: "Weekend spending",
                caption: "of spending on weekends",
                value: viewModel.forecast.weekendShareText,
                icon: "beach.umbrella",
                valueTrailing: true
            )
            metricTile(
                title: "Operations",
                value: viewModel.forecast.transactionCountText,
                icon: "list.bullet",
                valueTrailing: true
            )
            categoryStatTile(
                title: "Most used category",
                highlight: viewModel.forecast.mostUsedCategory
            )
            metricTile(
                title: "Emergency fund coverage",
                caption: viewModel.forecast.emergencyCoverageCaption,
                value: viewModel.forecast.emergencyCoverageText,
                icon: "shield.lefthalf.filled",
                iconColor: DS.Colors.orange,
                valueTrailing: true
            )
            financialScoreEntry
        }
    }

    private func metricTile(
        title: String,
        caption: String? = nil,
        value: String,
        icon: String,
        iconColor: Color = DS.Colors.textTertiary,
        valueTrailing: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(DS.Font.system(size: 14, weight: .medium))
                        .foregroundStyle(DS.Colors.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let caption, !caption.isEmpty {
                        Text(caption)
                            .font(DS.Font.system(size: 13))
                            .foregroundStyle(DS.Colors.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: icon)
                    .font(DS.Font.system(size: 12, weight: .medium))
                    .foregroundStyle(iconColor)
            }

            Spacer(minLength: 12)

            Text(value.isEmpty ? "—" : value)
                .font(DS.Font.system(size: 24, weight: .bold, design: .rounded))
                .foregroundStyle(DS.Colors.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .monospacedDigit()
                .frame(maxWidth: .infinity, alignment: valueTrailing ? .trailing : .leading)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(minHeight: 156, alignment: .topLeading)
        .background(DS.Colors.card.opacity(0.60), in: RoundedRectangle(cornerRadius: DS.Radius.card))
        .accessibilityElement(children: .combine)
    }

    private func categoryStatTile(
        title: String,
        highlight: HomeForecastModel.PredictionHighlight?
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(DS.Font.system(size: 14, weight: .medium))
                        .foregroundStyle(DS.Colors.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let highlight {
                        Text(highlight.title)
                            .font(DS.Font.system(size: 13))
                            .foregroundStyle(DS.Colors.textTertiary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if let highlight {
                    CategoryAvatar(
                        imageData: highlight.imageData,
                        icon: highlight.iconSymbol,
                        colorHex: highlight.iconColorHex,
                        size: 40,
                        cornerRadius: DS.Radius.field
                    )
                }
            }

            Spacer(minLength: 12)

            VStack(alignment: .trailing, spacing: 1) {
                if highlight != nil {
                    Text("All time")
                        .font(DS.Font.system(size: 11, weight: .medium))
                        .foregroundStyle(DS.Colors.textTertiary)
                }
                Text(highlight?.amountText ?? "—")
                    .font(DS.Font.system(size: 24, weight: .bold, design: .rounded))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .monospacedDigit()
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(minHeight: 156, alignment: .topLeading)
        .background(DS.Colors.card.opacity(0.60), in: RoundedRectangle(cornerRadius: DS.Radius.card))
        .accessibilityElement(children: .combine)
    }

    private func highlightTile(
        title: String,
        highlight: HomeForecastModel.PredictionHighlight?
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(DS.Font.system(size: 14, weight: .medium))
                .foregroundStyle(DS.Colors.textPrimary)

            Spacer(minLength: 8)

            if let highlight {
                HStack(spacing: 8) {
                    CategoryAvatar(
                        imageData: highlight.imageData,
                        icon: highlight.iconSymbol,
                        colorHex: highlight.iconColorHex,
                        size: 28
                    )
                    Text(highlight.title)
                        .font(DS.Font.system(size: 12, weight: .medium))
                        .foregroundStyle(DS.Colors.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 12)
                Text(highlight.amountText)
                    .font(DS.Font.system(size: 24, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .monospacedDigit()
            } else {
                Text("No data")
                    .font(DS.Font.system(size: 14))
                    .foregroundStyle(DS.Colors.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(minHeight: 156, alignment: .topLeading)
        .background(DS.Colors.card.opacity(0.60), in: RoundedRectangle(cornerRadius: DS.Radius.card))
        .accessibilityElement(children: .combine)
    }

    private var insightNote: some View {
        Button {
            HapticsEngine.shared.keyTap()
            showMethodology = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "wand.and.stars")
                    .font(DS.Font.system(size: 14, weight: .semibold))
                    .foregroundStyle(DS.Colors.accent)
                    .frame(width: 26, height: 26)
                    .dsGlass(
                        in: RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous),
                        interactive: false,
                        tint: DS.Colors.leafSoft
                    )
                Text("How this forecast works")
                    .font(DS.Font.system(size: 14.5, weight: .medium))
                    .foregroundStyle(DS.Colors.textPrimary)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(DS.Font.system(size: 12, weight: .semibold))
                    .foregroundStyle(DS.Colors.textTertiary)
            }
            .padding(.horizontal, 14)
            .frame(height: 52)
            .dsSurfaceCard(cornerRadius: DS.Radius.card)
            .contentShape(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var methodologySheet: some View {
        NavigationStack {
            ZStack {
                AuraBackground()
                ScrollView {
                    Text(viewModel.forecast.forecastExplanationText)
                        .font(DS.Font.system(size: 15))
                        .foregroundStyle(DS.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, DS.Spacing.margin)
                        .padding(.top, 12)
                        .padding(.bottom, 32)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle("How this forecast works")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showMethodology = false }.tint(DS.Colors.accent)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct PredictionSpendingChart: View {
    private struct ScrubPoint: Hashable {
        let day: Date
        let valueMinor: Int
        let isForecast: Bool
    }

    let actual: [BalancePoint]
    let forecast: [BalancePoint]
    let low: [BalancePoint]
    let high: [BalancePoint]
    let currency: Currency

    @State private var selectedDay: Date?
    @State private var lastHapticDay: Date?

    private let calendar = Calendar.current

    private var band: [(day: Date, low: Int, high: Int)] {
        guard low.count == high.count else { return [] }
        return zip(low, high).map { (day: $0.day, low: $0.valueMinor, high: $1.valueMinor) }
    }

    private var scrubPoints: [ScrubPoint] {
        let actualPoints = actual.map {
            ScrubPoint(day: $0.day, valueMinor: $0.valueMinor, isForecast: false)
        }
        let forecastPoints = forecast.compactMap { point -> ScrubPoint? in
            let overlapsActual = actual.contains {
                calendar.isDate($0.day, inSameDayAs: point.day)
            }
            guard !overlapsActual else { return nil }
            return ScrubPoint(day: point.day, valueMinor: point.valueMinor, isForecast: true)
        }
        return (actualPoints + forecastPoints).sorted { $0.day < $1.day }
    }

    private var selectedPoint: ScrubPoint? {
        guard let selectedDay else { return nil }
        return scrubPoints.min {
            abs($0.day.timeIntervalSince(selectedDay))
                < abs($1.day.timeIntervalSince(selectedDay))
        }
    }

    private var chartDomain: ClosedRange<Int> {
        let values = actual.map(\.valueMinor) + forecast.map(\.valueMinor) + high.map(\.valueMinor)
        let highest = values.max() ?? 0
        return 0...Money.saturatedAdd(highest, max(100, highest / 8))
    }

    private var axisDays: [Date] {
        guard let first = (actual.first ?? forecast.first)?.day,
              let last = (forecast.last ?? actual.last)?.day else { return [] }
        let days = calendar.dateComponents([.day], from: first, to: last).day ?? 0
        guard days > 1, let middle = calendar.date(byAdding: .day, value: days / 2, to: first) else {
            return first == last ? [first] : [first, last]
        }
        return [first, middle, last]
    }

    var body: some View {
        Chart {
            ForEach(band, id: \.day) { point in
                AreaMark(
                    x: .value("Day", point.day),
                    yStart: .value("Lower estimate", point.low),
                    yEnd: .value("Upper estimate", point.high)
                )
                .interpolationMethod(.linear)
                .foregroundStyle(
                    LinearGradient(
                        colors: [DS.Colors.spent.opacity(0.10), DS.Colors.spent.opacity(0.02)],
                        startPoint: .top, endPoint: .bottom
                    )
                )
            }

            if forecast.count > 1, let anchor = forecast.first {
                RuleMark(x: .value("Today", anchor.day))
                    .foregroundStyle(PredictTone.tertiaryText)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
                    .annotation(position: .top, alignment: .leading) {
                        Text("Today")
                            .font(DS.Font.system(size: 10, weight: .medium))
                            .foregroundStyle(PredictTone.secondaryText)
                    }
            }
            ForEach(actual, id: \.day) { point in
                LineMark(
                    x: .value("Day", point.day),
                    y: .value("Spending", point.valueMinor),
                    series: .value("Series", "Actual")
                )
                .interpolationMethod(.linear)
                .foregroundStyle(DS.Colors.spent)
                .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            }

            if selectedPoint == nil, forecast.isEmpty, let point = actual.last {
                PointMark(
                    x: .value("Current day", point.day),
                    y: .value("Recorded spending", point.valueMinor)
                )
                .symbolSize(52)
                .foregroundStyle(DS.Colors.spent)
            }

            ForEach(forecast, id: \.day) { point in
                LineMark(
                    x: .value("Forecast day", point.day),
                    y: .value("Expected spending", point.valueMinor),
                    series: .value("Series", "Forecast")
                )
                .interpolationMethod(.linear)
                .foregroundStyle(DS.Colors.spent)
                .lineStyle(
                    StrokeStyle(
                        lineWidth: 3,
                        lineCap: .round,
                        lineJoin: .round,
                        dash: [4, 5]
                    )
                )
            }

            if selectedPoint == nil, let point = forecast.last {
                PointMark(
                    x: .value("Forecast day", point.day),
                    y: .value("Expected spending", point.valueMinor)
                )
                .symbolSize(52)
                .foregroundStyle(DS.Colors.spent)
            }

            if let selectedPoint {
                RuleMark(x: .value("Selected day", selectedPoint.day))
                    .foregroundStyle(PredictTone.secondaryText)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))

                PointMark(
                    x: .value("Selected day", selectedPoint.day),
                    y: .value("Selected spending", selectedPoint.valueMinor)
                )
                .symbolSize(92)
                .foregroundStyle(selectedPoint.isForecast ? DS.Colors.spent : DS.Colors.spent)
                .annotation(position: .top, spacing: 10) {
                    scrubTooltip(for: selectedPoint)
                        .allowsHitTesting(false)
                }
            }
        }
        .chartYScale(domain: chartDomain)
        .chartXScale(range: .plotDimension(startPadding: 6, endPadding: 8))
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    .foregroundStyle(PredictTone.grid)
                AxisValueLabel(centered: false, anchor: .leading) {
                    if let amount = value.as(Int.self) {
                        Text(compactAxisLabel(amount))
                            .font(DS.Font.system(size: 10.5, weight: .medium))
                            .foregroundStyle(PredictTone.tertiaryText)
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: axisDays) { value in
                AxisValueLabel(
                    centered: false,
                    anchor: value.index == 0 ? .topLeading : (value.index == axisDays.count - 1 ? .topTrailing : .top)
                ) {
                    if let date = value.as(Date.self) {
                        Text(date, format: .dateTime.month(.abbreviated).day())
                            .font(DS.Font.system(size: 10.5, weight: .medium))
                            .foregroundStyle(PredictTone.tertiaryText)
                            .fixedSize()
                    }
                }
            }
        }
        .chartLegend(.hidden)
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle()
                    .fill(.clear)
                    .contentShape(Rectangle())
                    .gesture(ChartScrubGesture(
                        start: .horizontalDrag,
                        onChange: { location in
                            guard let plotFrame = proxy.plotFrame else { return }
                            let plotRect = geometry[plotFrame]
                            guard plotRect.width > 0 else { return }
                            let localX = min(max(location.x - plotRect.minX, 0), plotRect.width)
                            guard let date: Date = proxy.value(atX: localX) else { return }
                            selectNearestPoint(to: date)
                        },
                        onEnd: {
                            selectedDay = nil
                            lastHapticDay = nil
                        }
                    ))
            }
        }
        .frame(height: 210)
        .accessibilityLabel("Cumulative spending chart")
        .accessibilityValue(accessibilityValue)
        .accessibilityHint("Swipe up or down to select a day, or touch and drag horizontally across the chart")
        .accessibilityAdjustableAction(adjustSelection)
    }

    private var accessibilityValue: String {
        guard let selectedPoint else {
            return "No day selected"
        }
        let series = selectedPoint.isForecast ? "Expected" : "Actual"
        return "\(series) spending, \(Formatters.shortDate(selectedPoint.day)), \(Formatters.money(minor: selectedPoint.valueMinor, currency: currency))"
    }

    private func scrubTooltip(for point: ScrubPoint) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("\(point.isForecast ? "Expected" : "Actual") · \(Formatters.shortDate(point.day))")
                .font(DS.Font.system(size: 11.5, weight: .semibold))
                .foregroundStyle(PredictTone.secondaryText)

            Text(Formatters.money(minor: point.valueMinor, currency: currency))
                .font(DS.Font.system(size: 16, weight: .bold, design: .rounded))
                .foregroundStyle(point.isForecast ? DS.Colors.spent : DS.Colors.spent)
                .monospacedDigit()

        }
        .lineLimit(1)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous)
                .fill(DS.Colors.cardElevated)
        )
        .overlay {
            RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous)
                .strokeBorder(DS.Colors.hairline, lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.45), radius: 16, y: 7)
        .accessibilityHidden(true)
    }

    private func compactAxisLabel(_ minorValue: Int) -> String {
        let divisor = pow(10.0, Double(currency.minorUnitExponent))
        let majorValue = Double(minorValue) / divisor
        if abs(majorValue) >= 1_000_000 {
            return String(format: "%.1fm", majorValue / 1_000_000)
        }
        if abs(majorValue) >= 1_000 {
            return String(format: "%.1fk", majorValue / 1_000)
        }
        return String(format: "%.0f", majorValue)
    }

    private func selectNearestPoint(to date: Date, hapticsEnabled: Bool = true) {
        guard let nearest = scrubPoints.min(by: {
            abs($0.day.timeIntervalSince(date)) < abs($1.day.timeIntervalSince(date))
        }) else { return }

        if lastHapticDay == nil {
            HapticsEngine.shared.prepare()
        } else if hapticsEnabled,
                  let lastHapticDay,
                  !calendar.isDate(lastHapticDay, inSameDayAs: nearest.day) {
            HapticsEngine.shared.keyTap()
        }
        lastHapticDay = nearest.day
        selectedDay = nearest.day
    }

    private func adjustSelection(_ direction: AccessibilityAdjustmentDirection) {
        let points = scrubPoints
        guard !points.isEmpty else { return }

        let currentIndex = selectedPoint.flatMap { selected in
            points.firstIndex(of: selected)
        } ?? max(actual.count - 1, 0)
        let nextIndex: Int
        switch direction {
        case .increment:
            nextIndex = min(currentIndex + 1, points.count - 1)
        case .decrement:
            nextIndex = max(currentIndex - 1, 0)
        @unknown default:
            nextIndex = currentIndex
        }

        selectNearestPoint(to: points[nextIndex].day)
    }
}

import SwiftUI
import UniformTypeIdentifiers

struct StatisticsView: View {
    @State private var viewModel: StatisticsViewModel
    @State private var drillDown: DrillDown?
    @State private var expandedSummary: SummaryKind?
    @State private var pickedPeriod: StatsPeriod?
    @State private var exportURL: URL?
    @State private var exportNotice: String?
    @State private var exportCount = 0
    @State private var showsReport = false
    @State private var showsNetWorth = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private let deps: AppDependencies
    private let showsCloseButton: Bool

    init(deps: AppDependencies, showsCloseButton: Bool = true, initialTab: StatisticsViewModel.Tab = .overview) {
        self.deps = deps
        self.showsCloseButton = showsCloseButton
        let model = StatisticsViewModel(deps: deps)
        model.tab = initialTab
        _viewModel = State(initialValue: model)
    }

    private struct DrillDown: Identifiable {
        let id: String
        let categoryId: UUID
        let scope: OperationsListViewModel.CategoryScope

        init(_ row: StatisticsViewModel.CategoryRow) {
            id = row.id
            categoryId = row.categoryId
            scope = row.depth == 0 ? .includingChildren : .exact
        }
    }

    enum SummaryKind: String, Identifiable {
        case expenses, income
        var id: String { rawValue }
        var title: String { self == .expenses ? "Expenses" : "Income" }
    }

    private func summaryValue(_ kind: SummaryKind) -> String {
        kind == .expenses ? viewModel.expenseText : viewModel.incomeText
    }
    private func summaryDelta(_ kind: SummaryKind) -> String? {
        kind == .expenses ? viewModel.expenseDeltaText : viewModel.incomeDeltaText
    }
    private func summarySeries(_ kind: SummaryKind) -> [Int] {
        kind == .expenses ? viewModel.chartBars.map(\.expenseMinor) : viewModel.chartBars.map(\.incomeMinor)
    }
    private func summaryPoints(_ kind: SummaryKind) -> [SummaryDetailView.Point] {
        viewModel.chartBars.map {
            SummaryDetailView.Point(date: $0.start, value: kind == .expenses ? $0.expenseMinor : $0.incomeMinor)
        }
    }
    private func summaryColor(_ kind: SummaryKind) -> Color {
        kind == .expenses ? DS.Colors.spent : DS.Colors.leaf
    }

    private func categories(for kind: SummaryKind) -> [StatisticsViewModel.CategoryRow] {
        let matches = (kind == .expenses && viewModel.kind == .expense)
            || (kind == .income && viewModel.kind == .income)
        return matches ? viewModel.categories : []
    }

    var body: some View {
        VStack(spacing: 0) {
            navBar
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.top, 8)
                .padding(.bottom, 4)

            ScrollView {
                VStack(spacing: 0) {
                    filterBar
                    content
                }
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .clipped()
        }
        .background { AuraBackground() }
        .task(id: viewModel.refreshID) { await viewModel.start() }
        .sheet(item: $drillDown) { drill in
            OperationsListView(
                deps: deps,
                filter: .category(drill.categoryId, scope: drill.scope),
                restrictedTo: viewModel.periodRange,
                showsDoneButton: true,
                onChange: { Task { await viewModel.reload() } }
            )
        }
        .sheet(item: $expandedSummary) { kind in
            SummaryDetailView(
                title: kind.title,
                value: summaryValue(kind),
                delta: summaryDelta(kind),
                deltaGoodWhenDown: kind == .expenses,
                periodText: viewModel.periodTitle,
                previousPeriodText: viewModel.hasComparison ? viewModel.previousPeriodTitle : nil,
                previousValueText: viewModel.hasComparison
                    ? (kind == .expenses ? viewModel.previousExpenseText : viewModel.previousIncomeText)
                    : nil,
                points: summaryPoints(kind),
                granularity: viewModel.granularity,
                categories: categories(for: kind),
                color: summaryColor(kind),
                onToggleCategory: { viewModel.toggleExpanded($0) }
            ) { expandedSummary = nil }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: Binding(
            get: { viewModel.showFilterSheet },
            set: { viewModel.showFilterSheet = $0 }
        )) {
            StatisticsFilterSheet(
                accounts: viewModel.accountOptions,
                categories: viewModel.categoryOptions,
                amounts: viewModel.minAmountOptions,
                current: viewModel.filter
            ) { newFilter in
                Task { await viewModel.applyFilter(newFilter) }
            }
        }
        .sheet(isPresented: Binding(
            get: { exportURL != nil },
            set: { if !$0 { finishExport(completed: false) } }
        )) {
            if let exportURL {
                ExportShareSheet(urls: [exportURL]) { completed, _ in
                    finishExport(completed: completed)
                }
                .presentationDetents([.medium, .large])
            }
        }
        .overlay(alignment: .bottom) {
            if let exportNotice {
                Label(exportNotice, systemImage: "checkmark.circle.fill")
                    .font(DS.Font.system(size: 15, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .padding(.horizontal, 18)
                    .frame(height: DS.Size.iconButton)
                    .dsSurfaceCapsule()
                    .padding(.bottom, 24)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .task {
                        try? await Task.sleep(for: .seconds(2.5))
                        withAnimation(DS.Motion.spring) { self.exportNotice = nil }
                    }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let errorText = viewModel.errorText {
            errorTab(errorText)
        } else {
            switch viewModel.tab {
            case .overview: overviewTab
            case .categories: categoriesTab
            case .insights: insightsTab
            }
        }
    }


    private var navBar: some View {
        ZStack {
            HStack {
                if showsCloseButton {
                    CircleIconButton(systemName: "chevron.left", tint: DS.Colors.textPrimary) {
                        dismiss()
                    }
                    .accessibilityLabel("Back")
                }
                Spacer()
                filterButton
            }

            if viewModel.tab == .categories {
                KindToggle(kind: Binding(
                    get: { viewModel.kind },
                    set: { viewModel.kind = $0 }
                ))
            } else {
                Text(viewModel.tab == .insights ? "Insights" : "Statistics")
                    .font(DS.Font.system(size: 18, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .accessibilityAddTraits(.isHeader)
            }
        }
        .frame(height: DS.Size.iconButton)
    }

    private var filterButton: some View {
        CircleIconButton(
            systemName: viewModel.isFilterActive
                ? "line.3.horizontal.decrease.circle.fill"
                : "line.3.horizontal.decrease",
            iconSize: viewModel.isFilterActive ? 19 : 16,
            tint: viewModel.isFilterActive ? DS.Colors.onForest : DS.Colors.textPrimary,
            background: viewModel.isFilterActive ? DS.Colors.forest : nil
        ) {
            viewModel.showFilterSheet = true
            HapticsEngine.shared.keyTap()
        }
        .accessibilityLabel(viewModel.isFilterActive ? "Filters, on" : "Filters")
        .animation(DS.Motion.snappy, value: viewModel.isFilterActive)
    }

    @ViewBuilder
    private var filterBar: some View {
        if let summary = viewModel.filterSummary {
            FilterSummaryBar(
                summary: summary,
                onTap: { viewModel.showFilterSheet = true },
                onClear: {
                    Task { await viewModel.resetFilter() }
                    HapticsEngine.shared.keyTap()
                }
            )
            .padding(.horizontal, DS.Spacing.margin)
            .padding(.top, 12)
        }
    }


    private var overviewTab: some View {
        VStack(spacing: 0) {
            periodSelector
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.top, 12)

            DSCard {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Cashflow")
                        .font(DS.Font.system(size: 16.5))
                        .foregroundStyle(DS.Colors.textSecondary)
                        .padding(.top, DS.Spacing.cardPadding)

                    Text(viewModel.netText.isEmpty ? "—" : viewModel.netText)
                        .font(DS.Font.system(size: 36, weight: .bold, design: .rounded))
                        .foregroundStyle(DS.Colors.textPrimary)
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                        .contentTransition(.numericText())
                        .padding(.top, 6)

                    if let delta = viewModel.netDeltaText {
                        netDeltaBadge(delta, isPositive: viewModel.isNetDeltaPositive)
                            .padding(.top, 8)
                    }

                    if viewModel.maxValueMinor > 0 {
                        CashflowChart(
                            bars: viewModel.chartBars,
                            previousBars: viewModel.previousChartBars,
                            granularity: viewModel.granularity,
                            maxValueMinor: viewModel.maxValueMinor,
                            currency: viewModel.currency
                        )
                        .padding(.top, 16)
                        cashflowKey
                            .padding(.top, 12)
                    } else if viewModel.periodRange != nil, !viewModel.netText.isEmpty {
                        Text("No income or expenses in this period.")
                            .font(DS.Font.system(size: 14))
                            .foregroundStyle(DS.Colors.textSecondary)
                            .padding(.top, 12)
                    }

                    foreignNotice(alignment: .leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, DS.Spacing.cardPadding)
                .padding(.bottom, DS.Spacing.cardPadding)
            }
            .padding(.horizontal, DS.Spacing.margin)
            .padding(.top, 16)

            let summaryLayout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 12))
                : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
            summaryLayout {
                summaryCard(.expenses)
                summaryCard(.income)
            }
            .padding(.horizontal, DS.Spacing.margin)
            .padding(.top, 16)

            topCategoriesCard
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.top, 22)

            if !viewModel.recurringRows.isEmpty {
                recurringPaymentsCard
                    .padding(.horizontal, DS.Spacing.margin)
                    .padding(.top, 22)
            }

            linkCard(icon: "chart.line.uptrend.xyaxis", title: "Net worth",
                     detail: "Accounts minus debts, month by month", id: "stats.networth") { showsNetWorth = true }
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.top, 22)

            linkCard(icon: "doc.text.image", title: "Three-cycle report",
                     detail: "Takeaways, categories, balance and a plan", id: "stats.report") { showsReport = true }
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.top, 22)
        }
        .fullScreenCover(isPresented: $showsReport) { ReportView(deps: deps) }
        .sheet(isPresented: $showsNetWorth) { NetWorthView(deps: deps) }
    }

    private func linkCard(icon: String, title: String, detail: String, id: String, action: @escaping () -> Void) -> some View {
        Button {
            HapticsEngine.shared.keyTap()
            action()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(DS.Font.system(size: 18, weight: .semibold))
                    .foregroundStyle(DS.Colors.onIcon)
                    .frame(width: 40, height: 40)
                    .background(DS.Colors.Icon.teal, in: RoundedRectangle(cornerRadius: DS.Radius.icon, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(DS.Font.system(size: 16.5, weight: .semibold))
                        .foregroundStyle(DS.Colors.textPrimary)
                    Text(detail)
                        .font(DS.Font.system(size: 13.5))
                        .foregroundStyle(DS.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(DS.Font.system(size: 14, weight: .semibold))
                    .foregroundStyle(DS.Colors.textTertiary)
            }
            .padding(16)
            .dsSurfaceCard(cornerRadius: DS.Radius.card)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    private func netDeltaBadge(_ text: String, isPositive: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: isPositive ? "arrow.up.right" : "arrow.down.right")
                .font(DS.Font.system(size: 11, weight: .bold))
            Text(text)
                .font(DS.Font.system(size: 13, weight: .semibold))
            Text("vs last period")
                .font(DS.Font.system(size: 13))
                .foregroundStyle(DS.Colors.textSecondary)
        }
        .foregroundStyle(isPositive ? DS.Colors.green : DS.Colors.spent)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .dsGlassCapsule(
            interactive: false,
            tint: isPositive ? DS.Colors.leafSoft : DS.Colors.spentTint
        )
        .accessibilityElement(children: .combine)
    }

    private var cashflowKey: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { cashflowKeys }
            VStack(alignment: .leading, spacing: 6) { cashflowKeys }
        }
        .font(DS.Font.system(size: 12))
        .foregroundStyle(DS.Colors.textSecondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var cashflowKeys: some View {
        Label {
            Text("Expenses")
        } icon: {
            Circle().fill(DS.Colors.spent).frame(width: 7, height: 7)
        }
        Label {
            Text("Income")
        } icon: {
            Circle().fill(DS.Colors.leaf).frame(width: 7, height: 7)
        }
        if viewModel.hasComparison {
            Label {
                Text("Previous period")
            } icon: {
                Path { path in
                    path.move(to: CGPoint(x: 0, y: 3))
                    path.addLine(to: CGPoint(x: 15, y: 3))
                }
                .stroke(style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
                .frame(width: 15, height: 6)
            }
        }
    }

    private func summaryCard(_ kind: SummaryKind) -> some View {
        Button {
            HapticsEngine.shared.keyTap()
            viewModel.kind = kind == .expenses ? .expense : .income
            expandedSummary = kind
        } label: {
            summaryCardContent(kind)
        }
        .buttonStyle(.dsPressable)
        .accessibilityIdentifier("statistics.summary.\(kind.rawValue)")
        .accessibilityHint("Opens \(kind.title) details")
    }

    private func summaryCardContent(_ kind: SummaryKind) -> some View {
        let color = summaryColor(kind)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(kind.title)
                    .font(DS.Font.system(size: 14, weight: .medium))
                    .foregroundStyle(DS.Colors.textSecondary)
                Spacer(minLength: 4)
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(DS.Font.system(size: 12, weight: .semibold))
                    .foregroundStyle(DS.Colors.textTertiary)
                    .frame(width: 26, height: 26)
                    .accessibilityHidden(true)
            }

            Text(summaryValue(kind).isEmpty ? "—" : summaryValue(kind))
                .font(DS.Font.system(size: 21, weight: .bold, design: .rounded))
                .foregroundStyle(DS.Colors.textPrimary)
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .contentTransition(.numericText())
                .padding(.top, 6)

            if let delta = summaryDelta(kind) {
                let tone = DeltaTone(delta, goodWhenDown: kind == .expenses)
                HStack(spacing: 3) {
                    if let arrow = tone.arrow {
                        Image(systemName: arrow)
                            .font(DS.Font.system(size: 9, weight: .bold))
                    }
                    Text(delta)
                        .font(DS.Font.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(tone.color)
                .padding(.top, 3)
            }

            let values = summarySeries(kind)
            Group {
                if values.contains(where: { $0 > 0 }) {
                    MiniTrend(values: values, color: color)
                } else {
                    Text("No activity")
                        .font(DS.Font.system(size: 12))
                        .foregroundStyle(DS.Colors.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(height: 34)
            .padding(.top, 8)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsSurfaceCard(cornerRadius: DS.Radius.card)
        .contentShape(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
    }

    @ViewBuilder
    private func listCardHeader(_ title: String, trailing: String? = nil) -> some View {
        HStack {
            Text(title)
                .font(DS.Font.system(size: 16.5))
                .foregroundStyle(DS.Colors.textSecondary)
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(DS.Font.system(size: 16.5, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
            } else {
                Menu {
                    Picker("Kind", selection: Binding(
                        get: { viewModel.kind },
                        set: { viewModel.kind = $0 }
                    )) {
                        Text("Expenses").tag(StatsAggregator.BreakdownKind.expense)
                        Text("Income").tag(StatsAggregator.BreakdownKind.income)
                    }
                } label: {
                    HStack(spacing: 7) {
                        Text(viewModel.breakdownTitle)
                            .font(DS.Font.system(size: 16.5, weight: .semibold))
                            .foregroundStyle(DS.Colors.textPrimary)
                            .fixedSize()
                        Image(systemName: "chevron.up.chevron.down")
                            .font(DS.Font.system(size: 11, weight: .semibold))
                            .foregroundStyle(DS.Colors.textSecondary)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("Category type")
                .accessibilityValue(viewModel.breakdownTitle)
            }
        }
        .padding(.horizontal, DS.Spacing.cardPadding)
        .frame(minHeight: 48)
    }

    private var noDataRow: some View {
        let message = if viewModel.netText.isEmpty {
            "Loading categories…"
        } else if viewModel.isFilterActive {
            viewModel.kind == .income ? "No income matches these filters." : "No expenses match these filters."
        } else {
            viewModel.kind == .income ? "No income in this period." : "No expenses in this period."
        }

        return Text(message)
            .font(DS.Font.system(size: 15))
            .foregroundStyle(DS.Colors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, DS.Spacing.cardPadding)
            .padding(.top, 2)
            .padding(.bottom, 18)
    }

    private var topCategoriesCard: some View {
        DSCard {
            VStack(spacing: 0) {
                listCardHeader("Categories")

                if viewModel.rootCategories.isEmpty {
                    noDataRow
                } else {
                    ForEach(Array(viewModel.categories.enumerated()), id: \.element.id) { index, row in
                        if index > 0 { RowSeparator(leadingInset: 74) }
                        topCategoryRow(row)
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var recurringPaymentsCard: some View {
        DSCard {
            VStack(spacing: 0) {
                listCardHeader("Recurring payments", trailing: "Expenses")

                ForEach(Array(viewModel.recurringRows.enumerated()), id: \.element.id) { index, row in
                    if index > 0 { RowSeparator(leadingInset: 70) }
                    SubscriptionRow(row: row)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func topCategoryRow(_ row: StatisticsViewModel.CategoryRow) -> some View {
        Button {
            if row.isExpandable {
                viewModel.toggleExpanded(row.categoryId)
            } else {
                drillDown = DrillDown(row)
            }
            HapticsEngine.shared.keyTap()
        } label: {
            HStack(spacing: 14) {
                CategoryAvatar(
                    imageData: row.imageData,
                    icon: row.icon,
                    colorHex: row.colorHex,
                    size: 44
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.name)
                        .font(DS.Font.system(size: 16.5, weight: .semibold))
                        .foregroundStyle(DS.Colors.textPrimary)
                    Text(row.percentText)
                        .font(DS.Font.system(size: 13.5))
                        .foregroundStyle(DS.Colors.textTertiary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(row.amountText)
                        .font(DS.Font.system(size: 16.5, weight: .semibold))
                        .foregroundStyle(DS.Colors.textPrimary)
                    if let deltaText = row.deltaText {
                        CategoryDeltaBadge(
                            text: deltaText, isUp: row.deltaIsUp, isGood: row.deltaIsGood
                        )
                    }
                }
            }
            .padding(.leading, row.depth > 0 ? 28 : 0)
            .padding(.horizontal, DS.Spacing.margin)
            .frame(height: 62)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(row.isExpandable ? (row.isExpanded ? "Expanded" : "Collapsed") : "")
    }


    private var insightsTab: some View {
        VStack(spacing: 0) {
            periodSelector
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.top, 16)

            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                spacing: 12
            ) {
                ForEach(viewModel.insights) { tile in
                    insightTile(tile)
                }
            }
            .padding(.horizontal, DS.Spacing.margin)
            .padding(.top, 22)

            subscriptionsCard
            budgetsCard
        }
    }

    private func insightTile(_ tile: StatisticsViewModel.InsightTile) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                Text(tile.title)
                    .font(DS.Font.system(size: 14))
                    .foregroundStyle(DS.Colors.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 6)
                Image(systemName: tile.icon)
                    .font(DS.Font.system(size: 13, weight: .semibold))
                    .foregroundStyle(DS.Colors.textTertiary)
            }

            Spacer(minLength: 12)

            Text(tile.value)
                .font(DS.Font.system(size: 22, weight: .bold))
                .foregroundStyle(DS.Colors.textPrimary)
                .minimumScaleFactor(0.6)
                .lineLimit(1)

            Text(tile.caption ?? " ")
                .font(DS.Font.system(size: 12))
                .foregroundStyle(DS.Colors.textTertiary)
                .lineLimit(2, reservesSpace: true)
                .padding(.top, 4)
                .accessibilityHidden(tile.caption == nil)
        }
        .padding(16)
        .frame(height: 132, alignment: .topLeading)
        .dsSurfaceCard(cornerRadius: DS.Radius.card)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var subscriptionsCard: some View {
        if !viewModel.recurringRows.isEmpty {
            DSCard {
                VStack(spacing: 0) {
                    HStack {
                        Text("Subscriptions")
                            .font(DS.Font.system(size: 16.5))
                            .foregroundStyle(DS.Colors.textSecondary)
                        Spacer()
                        Text(viewModel.recurringCountText)
                            .font(DS.Font.system(size: 13.5))
                            .foregroundStyle(DS.Colors.textTertiary)
                    }
                    .padding(.horizontal, DS.Spacing.cardPadding)
                    .frame(height: 48)

                    VStack(alignment: .leading, spacing: 6) {
                        Text(viewModel.recurringMonthlyText)
                            .font(DS.Font.system(size: 30, weight: .bold, design: .rounded))
                            .foregroundStyle(DS.Colors.textPrimary)
                            .minimumScaleFactor(0.5)
                            .lineLimit(1)
                        Text("Committed every month")
                            .font(DS.Font.system(size: 13.5))
                            .foregroundStyle(DS.Colors.textTertiary)

                        if let shareText = viewModel.recurringShareText {
                            shareBar(viewModel.recurringShare, color: DS.Colors.accent)
                                .padding(.top, 6)
                            Text("\(viewModel.recurringPeriodText) · \(shareText)")
                                .font(DS.Font.system(size: 12.5))
                                .foregroundStyle(DS.Colors.textSecondary)
                                .lineLimit(2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, DS.Spacing.cardPadding)
                    .padding(.bottom, 14)

                    ForEach(Array(viewModel.recurringRows.enumerated()), id: \.element.id) { index, row in
                        if index > 0 { RowSeparator(leadingInset: 70) }
                        SubscriptionRow(row: row)
                    }
                }
                .padding(.bottom, 6)
            }
            .padding(.horizontal, DS.Spacing.margin)
            .padding(.top, 22)
        }
    }

    @ViewBuilder
    private var budgetsCard: some View {
        if !viewModel.budgetRows.isEmpty {
            DSCard {
                VStack(spacing: 0) {
                    HStack {
                        Text("Budgets")
                            .font(DS.Font.system(size: 16.5))
                            .foregroundStyle(DS.Colors.textSecondary)
                        Spacer()
                        Text(viewModel.budgetCaptionText)
                            .font(DS.Font.system(size: 13.5))
                            .foregroundStyle(DS.Colors.textTertiary)
                    }
                    .padding(.horizontal, DS.Spacing.cardPadding)
                    .frame(height: 48)

                    VStack(alignment: .leading, spacing: 6) {
                        Text(viewModel.budgetHeadlineText)
                            .font(DS.Font.system(size: 24, weight: .bold, design: .rounded))
                            .foregroundStyle(DS.Colors.textPrimary)
                            .minimumScaleFactor(0.5)
                            .lineLimit(1)
                        shareBar(viewModel.budgetRatio, color: DS.Colors.accent)
                        if let notice = viewModel.budgetNotice {
                            Text(notice)
                                .font(DS.Font.system(size: 12))
                                .foregroundStyle(DS.Colors.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, DS.Spacing.cardPadding)
                    .padding(.bottom, 14)

                    ForEach(Array(viewModel.budgetRows.enumerated()), id: \.element.id) { index, row in
                        if index > 0 { RowSeparator(leadingInset: 62) }
                        BudgetBarRow(row: row)
                    }
                }
                .padding(.bottom, 6)
            }
            .padding(.horizontal, DS.Spacing.margin)
            .padding(.top, 22)
        }
    }

    private func shareBar(_ ratio: Double, color: Color) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(DS.Colors.separator)
                Capsule()
                    .fill(color)
                    .frame(width: max(geo.size.width * ratio, ratio > 0 ? 6 : 0))
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }


    private var categoriesTab: some View {
        VStack(spacing: 0) {
            BreakdownAxisToggle(axis: Binding(
                get: { viewModel.breakdownAxis },
                set: { viewModel.breakdownAxis = $0 }
            ))
            .padding(.horizontal, DS.Spacing.margin)
            .padding(.top, 16)

            switch viewModel.breakdownAxis {
            case .category: categoryAxis
            case .merchant: merchantAxis
            }
        }
    }

    private var categoryAxis: some View {
        VStack(spacing: 0) {
            if viewModel.rootCategories.isEmpty {
                DSCard { emptyState(viewModel.isLoaded ? "Nothing to show for this period" : " ") }
                    .padding(.horizontal, DS.Spacing.margin)
                    .padding(.top, 40)
            } else {
                CategoryDonut(
                    slices: viewModel.rootCategories,
                    centerAmount: viewModel.totalText,
                    centerCaption: viewModel.breakdownTitle
                )
                .padding(.horizontal, 43)
                .padding(.top, 24)
            }

            foreignNotice(alignment: .center, horizontalPadding: DS.Spacing.margin)

            periodSelector
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.top, 30)

            if !viewModel.groupRows.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    breakdownHeader("Groups")
                    ForEach(viewModel.groupRows) { row in
                        CategoryProgressRow(row: row, onTap: { drillDown = DrillDown(row) }, onToggleExpand: nil)
                    }
                    breakdownHeader("Categories")
                        .padding(.top, 8)
                }
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.top, 24)
            }

            VStack(spacing: 12) {
                ForEach(viewModel.categories) { row in
                    CategoryProgressRow(
                        row: row,
                        onTap: { drillDown = DrillDown(row) },
                        onToggleExpand: expandAction(for: row)
                    )
                }
            }
            .padding(.horizontal, DS.Spacing.margin)
            .padding(.top, viewModel.groupRows.isEmpty ? 24 : 12)
            .animation(DS.Motion.snappy, value: viewModel.expanded)
        }
    }

    private func breakdownHeader(_ title: String) -> some View {
        Text(title)
            .font(DS.Font.system(size: 13, weight: .semibold))
            .foregroundStyle(DS.Colors.textSecondary)
            .padding(.horizontal, 6)
            .accessibilityAddTraits(.isHeader)
    }

    private var merchantAxis: some View {
        VStack(spacing: 0) {
            DSCard {
                VStack(spacing: 2) {
                    Text(viewModel.merchantTitle)
                        .font(DS.Font.system(size: 16.5))
                        .foregroundStyle(DS.Colors.textSecondary)
                    Text(viewModel.merchantTotalText.isEmpty ? "—" : viewModel.merchantTotalText)
                        .font(DS.Font.system(size: 30, weight: .bold, design: .rounded))
                        .foregroundStyle(DS.Colors.textPrimary)
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                    Text(viewModel.merchantHeaderText)
                        .font(DS.Font.system(size: 13.5))
                        .foregroundStyle(DS.Colors.textTertiary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, DS.Spacing.cardPadding)
            }
            .padding(.horizontal, DS.Spacing.margin)
            .padding(.top, 20)

            foreignNotice(alignment: .center, horizontalPadding: DS.Spacing.margin)

            periodSelector
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.top, 22)

            if viewModel.merchantRows.isEmpty {
                DSCard {
                    emptyState(viewModel.isLoaded ? "No merchants in this period" : " ")
                }
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.top, 24)
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(viewModel.merchantRows) { row in
                        MerchantRankRow(row: row)
                    }
                }
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.top, 24)
            }
        }
    }

    private func expandAction(for row: StatisticsViewModel.CategoryRow) -> (() -> Void)? {
        guard row.isExpandable else { return nil }
        return {
            viewModel.toggleExpanded(row.categoryId)
            HapticsEngine.shared.keyTap()
        }
    }


    private var periodSelector: some View {
        PeriodSelector(
            title: viewModel.periodTitle,
            canGoBack: viewModel.canShiftPeriod,
            canGoForward: viewModel.canGoForward,
            onPrev: { Task { await viewModel.previousPeriod() } },
            onNext: { Task { await viewModel.nextPeriod() } },
            onTapTitle: { viewModel.showPeriodPicker = true },
            onExport: exportPeriod,
            isExporting: viewModel.isPreparingExport,
            canExport: viewModel.canExport && viewModel.errorText == nil
        )
        .sheet(isPresented: Binding(
            get: { viewModel.showPeriodPicker },
            set: { viewModel.showPeriodPicker = $0 }
        ), onDismiss: {
            guard let pickedPeriod else { return }
            self.pickedPeriod = nil
            Task { await viewModel.selectPeriod(pickedPeriod) }
        }) {
            PeriodPickerSheet(selected: viewModel.period) { pickedPeriod = $0 }
        }
        .sheet(isPresented: Binding(
            get: { viewModel.showsPaywall },
            set: { viewModel.showsPaywall = $0 }
        )) { ProPaywallView() }
    }

    private func exportPeriod() {
        HapticsEngine.shared.action()
        Task {
            guard let payload = await viewModel.prepareExport() else { return }
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("Rolyn-period-" + UUID().uuidString, isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let file = directory.appendingPathComponent(payload.filename)
                try Data(payload.csv.utf8).write(to: file, options: .atomic)
                exportCount = payload.operationCount
                exportURL = file
            } catch {
                withAnimation(DS.Motion.spring) { exportNotice = "Couldn't export this period" }
            }
        }
    }

    private func finishExport(completed: Bool) {
        if let exportURL { try? FileManager.default.removeItem(at: exportURL.deletingLastPathComponent()) }
        exportURL = nil
        guard completed else { return }
        HapticsEngine.shared.saved()
        withAnimation(DS.Motion.spring) {
            exportNotice = "Exported \(ExportViewModel.operations(exportCount))"
        }
    }

    @ViewBuilder
    private func foreignNotice(
        alignment: Alignment,
        horizontalPadding: CGFloat = 0
    ) -> some View {
        if let notice = viewModel.foreignNotice {
            Text(notice)
                .font(DS.Font.system(size: 12))
                .foregroundStyle(DS.Colors.textTertiary)
                .frame(maxWidth: .infinity, alignment: alignment)
                .padding(.horizontal, horizontalPadding)
                .padding(.top, 10)
        }
    }

    private func errorTab(_ text: String) -> some View {
        VStack(spacing: 0) {
            DSCard {
                VStack(spacing: 14) {
                    Text(text)
                        .font(DS.Font.system(size: 15))
                        .foregroundStyle(DS.Colors.textSecondary)
                        .multilineTextAlignment(.center)

                    Button {
                        Task { await viewModel.retry() }
                    } label: {
                        Text("Retry")
                            .font(DS.Font.system(size: 15, weight: .semibold))
                            .foregroundStyle(DS.Colors.accent)
                            .padding(.horizontal, 22)
                            .frame(height: DS.Size.secondaryButton)
                            .dsGlassCapsule(interactive: true)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity)
                .padding(DS.Spacing.cardPadding)
            }
            .padding(.horizontal, DS.Spacing.margin)
            .padding(.top, 40)

            periodSelector
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.top, 22)
        }
    }

    private func emptyState(_ text: String) -> some View {
        Text(text)
            .font(DS.Font.system(size: 15))
            .foregroundStyle(DS.Colors.textTertiary)
            .frame(maxWidth: .infinity)
            .frame(height: 96)
    }
}

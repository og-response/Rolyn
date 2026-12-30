import Charts
import SwiftUI

/// Three month cycles read like a printed report: headline figures, then one
/// block per question — how cycles compare, where the money went, what
/// repeats, what the balance did, and what to change next.
struct ReportView: View {
    @State private var viewModel: ReportViewModel
    @Environment(\.dismiss) private var dismiss

    init(deps: AppDependencies) {
        _viewModel = State(initialValue: ReportViewModel(deps: deps))
    }

    var body: some View {
        ZStack {
            AuraBackground()

            VStack(spacing: 0) {
                navBar
                    .padding(.horizontal, DS.Spacing.margin)
                    .padding(.top, 8)
                    .padding(.bottom, 8)

                ScrollView {
                    VStack(spacing: 0) {
                        content
                    }
                    .padding(.bottom, 48)
                }
                .scrollIndicators(.hidden)
                .clipped()
            }
        }
        .task { await viewModel.start() }
        .sheet(isPresented: Binding(
            get: { viewModel.showsPaywall },
            set: { viewModel.showsPaywall = $0 }
        )) { ProPaywallView() }
    }

    // MARK: - Chrome

    private var navBar: some View {
        ZStack {
            HStack {
                CircleIconButton(systemName: "xmark", tint: DS.Colors.textPrimary) { dismiss() }
                    .accessibilityLabel("Close")
                Spacer()
                HStack(spacing: 8) {
                    CircleIconButton(systemName: "chevron.left", tint: DS.Colors.textPrimary) {
                        Task { await viewModel.previous() }
                    }
                    .accessibilityLabel("Earlier cycles")
                    CircleIconButton(
                        systemName: "chevron.right",
                        tint: viewModel.canGoForward ? DS.Colors.textPrimary : DS.Colors.textDisabled
                    ) {
                        Task { await viewModel.next() }
                    }
                    .disabled(!viewModel.canGoForward)
                    .accessibilityLabel("Later cycles")
                }
            }
            Text("Report")
                .font(DS.Font.system(size: 18, weight: .semibold))
                .foregroundStyle(DS.Colors.textPrimary)
        }
        .frame(height: DS.Size.iconButton)
    }

    @ViewBuilder
    private var content: some View {
        if let error = viewModel.errorText {
            message(error, systemImage: "exclamationmark.triangle") {
                Button("Try again") { Task { await viewModel.start() } }
                    .buttonStyle(PrimaryButtonStyle(compact: true))
            }
        } else if let report = viewModel.report {
            if report.isEmpty {
                message("No operations in these three cycles yet.", systemImage: "doc.text.magnifyingglass") {
                    EmptyView()
                }
            } else {
                sections(report)
            }
        } else {
            ProgressView()
                .padding(.top, 120)
        }
    }

    private func message<Action: View>(
        _ text: String, systemImage: String, @ViewBuilder action: () -> Action
    ) -> some View {
        VStack(spacing: 16) {
            Image(systemName: systemImage)
                .font(DS.Font.system(size: 34, weight: .regular))
                .foregroundStyle(DS.Colors.textTertiary)
            Text(text)
                .font(DS.Font.system(size: 16))
                .foregroundStyle(DS.Colors.textSecondary)
                .multilineTextAlignment(.center)
            action()
        }
        .padding(.horizontal, 40)
        .padding(.top, 120)
    }

    @ViewBuilder
    private func sections(_ report: FinancialReport) -> some View {
        overview(report)
        cycles(report)
        categories(report)
        merchants(report)
        recurring(report)
        if let balance = report.balance, balance.points.count > 1 {
            balanceSection(balance)
        }
        if !report.changes.isEmpty {
            plan(report)
        }
        ReportNote(text: AttributedString(viewModel.footnote))
            .padding(.horizontal, DS.Spacing.margin)
            .padding(.top, 32)
    }

    // MARK: - 1. Overview

    private func overview(_ report: FinancialReport) -> some View {
        ReportSection(
            eyebrow: "Financial report",
            title: "\(report.cycles.count) cycles of spending",
            subtitle: viewModel.rangeTitle
        ) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ReportKPITile(
                    title: "Spent",
                    value: viewModel.wholeMoney(report.totalExpenseMinor),
                    caption: report.operationCount == 1 ? "1 operation" : "\(report.operationCount) operations",
                    tint: ReportPalette.spending
                )
                ReportKPITile(
                    title: "Income",
                    value: viewModel.wholeMoney(report.totalIncomeMinor),
                    caption: "Transfers not included",
                    tint: ReportPalette.income
                )
                ReportKPITile(
                    title: report.totalNetMinor >= 0 ? "Kept" : "Overspent",
                    value: viewModel.wholeMoney(abs(report.totalNetMinor)),
                    caption: report.totalIncomeMinor > 0
                        ? "\(viewModel.percent(Double(report.totalNetMinor) / Double(report.totalIncomeMinor))) of income"
                        : nil,
                    tint: report.totalNetMinor >= 0 ? DS.Colors.green : DS.Colors.spent
                )
                if let top = report.categories.first {
                    ReportKPITile(
                        title: top.name,
                        value: viewModel.wholeMoney(top.totalMinor),
                        caption: "\(viewModel.percent(report.share(of: top.totalMinor))) of spending",
                        // The colour this category wears in the stacked chart below.
                        tint: top.name == ReportViewModel.otherName ? ReportPalette.muted : ReportPalette.series[0]
                    )
                }
            }

            ReportCard {
                Text("Cycle by cycle")
                    .font(DS.Font.system(size: 17, weight: .bold))
                    .foregroundStyle(DS.Colors.textPrimary)
                ReportLegend(items: [("Income", ReportPalette.income), ("Spending", ReportPalette.spending)])
                Chart(viewModel.cycleBars) { point in
                    BarMark(
                        x: .value("Cycle", point.cycle),
                        y: .value("Amount", point.valueMinor)
                    )
                    .position(by: .value("Series", point.series))
                    .foregroundStyle(point.series == "Income" ? ReportPalette.income : ReportPalette.spending)
                    .cornerRadius(4)
                    .annotation(position: .top, spacing: 4) {
                        if point.valueMinor != 0 {
                            Text(point.label)
                                .font(DS.Font.system(size: 10.5, weight: .medium))
                                .foregroundStyle(DS.Colors.textSecondary)
                        }
                    }
                }
                .chartYAxis { moneyAxis }
                .chartXAxis { categoryAxis }
                .frame(height: 220)
            }

            ReportBullets(title: "Key takeaways", lines: viewModel.takeaways)
        }
    }

    // MARK: - 2. Cycles

    private func cycles(_ report: FinancialReport) -> some View {
        ReportSection(
            eyebrow: "Comparison",
            title: "Where each cycle went",
            subtitle: "Your largest categories, stacked per cycle."
        ) {
            ReportCard {
                ReportLegend(items: viewModel.stackedNames.enumerated().map { index, name in
                    (name, stackColor(name, index: index))
                })
                Chart(viewModel.stackedBars) { point in
                    BarMark(
                        x: .value("Cycle", point.cycle),
                        y: .value("Amount", point.valueMinor),
                        width: .ratio(0.55)
                    )
                    .foregroundStyle(by: .value("Category", point.series))
                }
                .chartForegroundStyleScale(
                    domain: viewModel.stackedNames,
                    range: viewModel.stackedNames.enumerated().map { stackColor($1, index: $0) }
                )
                .chartLegend(.hidden)
                .chartYAxis { moneyAxis }
                .chartXAxis { categoryAxis }
                .frame(height: 220)
            }

            ReportTable(
                columns: [.init(title: "", alignment: .leading)]
                    + report.cycles.indices.map { .init(title: viewModel.cycleShortTitle($0), width: 70) },
                rows: [
                    .init(id: 0, cells: ["Income"] + report.cycles.map { viewModel.amount($0.incomeMinor) }),
                    .init(id: 1, cells: ["Spent"] + report.cycles.map { viewModel.amount($0.expenseMinor) }),
                    .init(id: 2, cells: ["Net"] + report.cycles.map {
                        ($0.netMinor > 0 ? "+" : "") + viewModel.amount($0.netMinor)
                    }),
                    .init(id: 3, cells: ["Operations"] + report.cycles.map { "\($0.operationCount)" }),
                ]
            )
        }
    }

    private func stackColor(_ name: String, index: Int) -> Color {
        name == ReportViewModel.otherName
            ? ReportPalette.muted.opacity(0.45)
            : ReportPalette.series[index % ReportPalette.series.count]
    }

    // MARK: - 3. Categories

    private func categories(_ report: FinancialReport) -> some View {
        ReportSection(
            eyebrow: "Categories",
            title: "What \(viewModel.wholeMoney(report.totalExpenseMinor)) is made of",
            subtitle: "Every category adds up to the total spent."
        ) {
            ReportCard {
                Chart(viewModel.categoryBars) { bar in
                    BarMark(
                        x: .value("Amount", bar.valueMinor),
                        y: .value("Category", bar.name),
                        height: .ratio(0.62)
                    )
                    .foregroundStyle(categoryColor(bar))
                    .cornerRadius(3)
                    .annotation(position: .trailing, spacing: 6) {
                        Text(bar.label)
                            .font(DS.Font.system(size: 11, weight: .medium))
                            .foregroundStyle(DS.Colors.textSecondary)
                    }
                }
                .chartXAxis(.hidden)
                .chartYAxis {
                    AxisMarks { _ in
                        AxisValueLabel()
                            .font(DS.Font.system(size: 12))
                            .foregroundStyle(DS.Colors.textSecondary)
                    }
                }
                .chartXScale(range: .plotDimension(endPadding: 44))
                .frame(height: CGFloat(viewModel.categoryBars.count) * 30 + 10)
            }

            ReportTable(
                columns: [.init(title: "Category", alignment: .leading)]
                    + report.cycles.indices.map { .init(title: viewModel.cycleShortTitle($0), width: 54) }
                    + [.init(title: "Total", width: 62)],
                rows: report.categories.enumerated().map { index, line in
                    .init(id: index, cells: [line.name]
                        + line.perCycleMinor.map(viewModel.amount)
                        + [viewModel.amount(line.totalMinor)])
                },
                total: ["Total"]
                    + report.cycles.map { viewModel.amount($0.expenseMinor) }
                    + [viewModel.amount(report.totalExpenseMinor)]
            )
            ReportNote(text: AttributedString("Amounts in \(viewModel.currencySymbol), rounded to whole units."))
        }
    }

    /// The colour a category wears in the stacked chart, so it reads as the
    /// same thing in every chart; categories outside that top set stay grey.
    private func categoryColor(_ bar: ReportViewModel.CategoryBar) -> Color {
        let names = viewModel.stackedNames
        guard bar.name != ReportViewModel.otherName, let index = names.firstIndex(of: bar.name) else {
            return ReportPalette.muted
        }
        return stackColor(bar.name, index: index)
    }

    // MARK: - 4. Merchants

    @ViewBuilder
    private func merchants(_ report: FinancialReport) -> some View {
        if !report.merchants.isEmpty {
            ReportSection(
                eyebrow: "Everyday spending",
                title: "Places you return to",
                subtitle: "Merchants ranked by what they took in total."
            ) {
                ReportTable(
                    columns: [
                        .init(title: "Merchant", alignment: .leading),
                        .init(title: "Visits", width: 46),
                        .init(title: "Avg", width: 64),
                        .init(title: "Total", width: 74),
                    ],
                    rows: report.merchants.enumerated().map { index, merchant in
                        .init(id: index, cells: [
                            merchant.name, "\(merchant.count)",
                            viewModel.money(merchant.averageMinor), viewModel.money(merchant.totalMinor),
                        ])
                    }
                )
                if let frequent = report.merchants.max(by: { $0.count < $1.count }), frequent.count > 2 {
                    ReportBullets(title: nil, lines: [viewModel.markdown(
                        "**\(viewModel.escaped(frequent.name))**: \(frequent.count) purchases for **\(viewModel.money(frequent.totalMinor))**, \(viewModel.money(frequent.averageMinor)) on average. Small, frequent purchases add up."
                    )])
                }
            }
        }
    }

    // MARK: - 5. Recurring and one-off

    private func recurring(_ report: FinancialReport) -> some View {
        ReportSection(
            eyebrow: "Fixed and one-off",
            title: "Recurring payments and large operations",
            subtitle: report.recurring.isEmpty
                ? "The largest single expenses in these cycles."
                : "Payments from your recurring rules, then the largest single expenses."
        ) {
            if !report.recurring.isEmpty {
                ReportTable(
                    columns: [.init(title: "Payment", alignment: .leading)]
                        + report.cycles.indices.map { .init(title: viewModel.cycleShortTitle($0), width: 66) },
                    rows: report.recurring.enumerated().map { index, line in
                        .init(id: index, cells: [line.name] + line.perCycleMinor.map(viewModel.amount))
                    },
                    total: ["Total"] + report.cycles.indices.map { index in
                        viewModel.amount(report.recurring.reduce(0) { Money.saturatedAdd($0, $1.perCycleMinor[index]) })
                    }
                )
            }

            ReportTable(
                columns: [
                    .init(title: "Date", width: 52, alignment: .leading),
                    .init(title: "Expense", alignment: .leading),
                    .init(title: "Amount", width: 92),
                ],
                rows: report.largestExpenses.enumerated().map { index, expense in
                    .init(
                        id: index,
                        cells: [Formatters.dayMonth(expense.date), expense.title, viewModel.money(expense.amountMinor)],
                        caption: nil
                    )
                }
            )

            if let big = report.largestExpenses.first {
                let share = report.share(of: big.amountMinor)
                ReportNote(text: viewModel.markdown(
                    "**Context:** \(viewModel.escaped(big.title)) alone is \(viewModel.percent(share)) of all spending in the report. Large purchases are easier to plan as one-off goals than to compare with everyday months."
                ))
            }
        }
    }

    // MARK: - 6. Balance

    private func balanceSection(_ balance: FinancialReport.Balance) -> some View {
        ReportSection(
            eyebrow: "Balance",
            title: "What happened to your balance",
            subtitle: "The accounts counted in your Home balance, day by day."
        ) {
            ReportCard {
                Chart {
                    ForEach(balance.points, id: \.day) { point in
                        AreaMark(x: .value("Day", point.day), y: .value("Balance", point.valueMinor))
                            .foregroundStyle(LinearGradient(
                                colors: [ReportPalette.income.opacity(0.22), ReportPalette.income.opacity(0.02)],
                                startPoint: .top, endPoint: .bottom
                            ))
                    }
                    ForEach(balance.points, id: \.day) { point in
                        LineMark(x: .value("Day", point.day), y: .value("Balance", point.valueMinor))
                            .foregroundStyle(ReportPalette.income)
                            .lineStyle(StrokeStyle(lineWidth: 2))
                    }
                    PointMark(x: .value("Day", balance.minimum.day), y: .value("Balance", balance.minimum.valueMinor))
                        .foregroundStyle(DS.Colors.spent)
                        .symbolSize(60)
                        .annotation(position: .bottom, spacing: 6, overflowResolution: .init(x: .fit, y: .fit)) {
                            Text("Low \(viewModel.wholeMoney(balance.minimum.valueMinor))")
                                .font(DS.Font.system(size: 11, weight: .semibold))
                                .foregroundStyle(DS.Colors.spent)
                        }
                }
                .chartYAxis { moneyAxis }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .month)) { _ in
                        AxisGridLine().foregroundStyle(DS.Colors.hairline)
                        AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                            .font(DS.Font.system(size: 11))
                            .foregroundStyle(DS.Colors.textTertiary)
                    }
                }
                .frame(height: 220)
            }

            HStack(spacing: 10) {
                ReportKPITile(title: "Start", value: viewModel.wholeMoney(balance.start.valueMinor),
                              caption: Formatters.dayMonth(balance.start.day), tint: ReportPalette.spending)
                ReportKPITile(title: "Lowest", value: viewModel.wholeMoney(balance.minimum.valueMinor),
                              caption: Formatters.dayMonth(balance.minimum.day), tint: DS.Colors.spent)
                ReportKPITile(title: "End", value: viewModel.wholeMoney(balance.end.valueMinor),
                              caption: Formatters.dayMonth(balance.end.day), tint: ReportPalette.income)
            }
        }
    }

    // MARK: - 7. Plan

    private func plan(_ report: FinancialReport) -> some View {
        let pair = report.comparedCycles
        return ReportSection(
            eyebrow: "Recommendations",
            title: "A plan for the next cycle",
            subtitle: pair.map {
                "How categories moved in the cycle from \(viewModel.cycleShortTitle($0.latest)) against the one from \(viewModel.cycleShortTitle($0.previous))."
            }
        ) {
            ReportCard {
                Chart(viewModel.changeBars) { bar in
                    BarMark(
                        x: .value("Change", bar.deltaMinor),
                        y: .value("Category", bar.name),
                        height: .ratio(0.6)
                    )
                    .foregroundStyle(bar.deltaMinor > 0 ? ReportPalette.rise : ReportPalette.fall)
                    .cornerRadius(3)
                    .annotation(position: bar.deltaMinor > 0 ? .trailing : .leading, spacing: 6) {
                        Text(bar.label)
                            .font(DS.Font.system(size: 11, weight: .medium))
                            .foregroundStyle(DS.Colors.textSecondary)
                    }
                }
                .chartXAxis {
                    AxisMarks(values: [0]) { _ in
                        AxisGridLine().foregroundStyle(DS.Colors.textTertiary)
                    }
                }
                .chartYAxis {
                    AxisMarks { _ in
                        AxisValueLabel()
                            .font(DS.Font.system(size: 12))
                            .foregroundStyle(DS.Colors.textSecondary)
                    }
                }
                .chartXScale(range: .plotDimension(startPadding: 56, endPadding: 56))
                .frame(height: CGFloat(viewModel.changeBars.count) * 34 + 10)
            }

            if !report.plan.isEmpty {
                ReportTable(
                    columns: [
                        .init(title: "Category", alignment: .leading),
                        .init(title: "Last", width: 70),
                        .init(title: "Limit", width: 70),
                        .init(title: "Save", width: 66),
                    ],
                    rows: report.plan.enumerated().map { index, change in
                        .init(id: index, cells: [
                            change.name, viewModel.amount(change.latestMinor),
                            viewModel.amount(change.previousMinor), viewModel.amount(change.deltaMinor),
                        ])
                    },
                    total: ["Possible saving", "", "", viewModel.amount(report.planSavingMinor)]
                )

                ReportBullets(title: "How to set it up", lines: [
                    viewModel.markdown("Fix the must-pays first: recurring payments stay as they are."),
                    viewModel.markdown("Give each growing category its own monthly budget at the level of the cycle before. That frees about **\(viewModel.money(report.planSavingMinor))** per cycle without touching anything else."),
                    viewModel.markdown("Treat large purchases as **planned one-offs** with their own savings goal, not as part of a normal month."),
                ])
            } else {
                ReportNote(text: AttributedString("No category grew between the last two finished cycles. Keep it up."))
            }
        }
    }

    // MARK: - Shared axes

    private var moneyAxis: some AxisContent {
        AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
            AxisGridLine().foregroundStyle(DS.Colors.hairline)
            AxisValueLabel {
                if let minor = value.as(Int.self) {
                    Text(viewModel.compact(minor))
                        .font(DS.Font.system(size: 11))
                        .foregroundStyle(DS.Colors.textTertiary)
                }
            }
        }
    }

    private var categoryAxis: some AxisContent {
        AxisMarks { _ in
            AxisValueLabel()
                .font(DS.Font.system(size: 12))
                .foregroundStyle(DS.Colors.textSecondary)
        }
    }
}

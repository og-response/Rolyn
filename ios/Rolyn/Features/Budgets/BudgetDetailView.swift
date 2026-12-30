import Charts
import SwiftUI

struct BudgetDetailView: View {
    private let deps: AppDependencies
    @State private var viewModel: BudgetDetailViewModel
    @State private var chartReveal: CGFloat = 0
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(budgetId: UUID, deps: AppDependencies, periodOffset: Int = 0) {
        self.deps = deps
        _viewModel = State(initialValue: BudgetDetailViewModel(
            budgetId: budgetId, deps: deps, periodOffset: periodOffset
        ))
    }

    var body: some View {
        ZStack {
            AuraBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    headline
                    chart
                    periodSwitcher
                    cards
                    operations
                }
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
        }
        .navigationTitle(viewModel.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    viewModel.showForm = true
                    HapticsEngine.shared.keyTap()
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(DS.Font.system(size: 16, weight: .semibold))
                        .foregroundStyle(DS.Colors.textPrimary)
                }
                .disabled(viewModel.budget == nil)
            }
        }
        .sheet(isPresented: $viewModel.showForm) {
            BudgetFormView(
                deps: deps,
                targets: viewModel.editableTargets,
                currency: viewModel.currentCurrency,
                editing: viewModel.budget,
                onSave: { categoryId, limitMinor, rollsOver in
                    Task { await viewModel.save(categoryId: categoryId, limitMinor: limitMinor, rollsOver: rollsOver) }
                },
                onDelete: { Task { await viewModel.deleteBudget() } }
            )
        }
        .onChange(of: viewModel.isDeleted) { _, deleted in
            if deleted { dismiss() }
        }
        .task(id: deps.dataRevision) { await viewModel.load() }
    }

    private var headline: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(viewModel.spentText)
                .font(DS.Font.system(size: 40, weight: .bold, design: .rounded))
                .foregroundStyle(DS.Colors.textPrimary)
                .minimumScaleFactor(0.6)
                .lineLimit(1)

            HStack(spacing: 8) {
                if let comparison = viewModel.comparisonText {
                    HStack(spacing: 4) {
                        Image(systemName: viewModel.isSpendingMore ? "arrow.up" : "arrow.down")
                            .font(DS.Font.system(size: 11, weight: .bold))
                        Text(comparison)
                            .font(DS.Font.system(size: 13, weight: .medium))
                    }
                    .foregroundStyle(viewModel.isSpendingMore ? DS.Colors.orange : DS.Colors.green)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .dsGlassCapsule(
                        interactive: false,
                        tint: (viewModel.isSpendingMore ? DS.Colors.orange : DS.Colors.green).opacity(0.14)
                    )
                }
                Text("of \(viewModel.limitText)")
                    .font(DS.Font.system(size: 14))
                    .foregroundStyle(DS.Colors.textSecondary)
            }
            if let carried = viewModel.carriedText {
                Text(carried)
                    .font(DS.Font.system(size: 13))
                    .foregroundStyle(DS.Colors.textSecondary)
                    .accessibilityIdentifier("budget.carried")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var chart: some View {
        Chart {
            RuleMark(y: .value("Limit", viewModel.limitMinor))
                .foregroundStyle(DS.Colors.textDisabled)
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .annotation(position: .top, alignment: .trailing) {
                    Text(viewModel.limitText)
                        .font(DS.Font.system(size: 11, weight: .medium))
                        .foregroundStyle(DS.Colors.textSecondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .dsGlassCapsule(interactive: false)
                }

            ForEach(viewModel.actual, id: \.day) { point in
                AreaMark(
                    x: .value("Day", point.day),
                    y: .value("Spent", point.valueMinor)
                )
                .interpolationMethod(.monotone)
                .foregroundStyle(
                    LinearGradient(
                        colors: [lineTint.opacity(0.28), lineTint.opacity(0.02)],
                        startPoint: .top, endPoint: .bottom
                    )
                )
            }

            ForEach(viewModel.actual, id: \.day) { point in
                LineMark(
                    x: .value("Day", point.day),
                    y: .value("Spent", point.valueMinor),
                    series: .value("Series", "Actual")
                )
                .interpolationMethod(.monotone)
                .foregroundStyle(lineTint)
                .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            }

            ForEach(viewModel.forecast, id: \.day) { point in
                LineMark(
                    x: .value("Day", point.day),
                    y: .value("Spent", point.valueMinor),
                    series: .value("Series", "Forecast")
                )
                .foregroundStyle(lineTint.opacity(0.7))
                .lineStyle(StrokeStyle(lineWidth: 2, dash: [4, 4]))
            }

            if let last = viewModel.actual.last {
                PointMark(
                    x: .value("Day", last.day),
                    y: .value("Spent", last.valueMinor)
                )
                .foregroundStyle(lineTint)
                .symbolSize(60)
            }
        }
        .chartYAxis(.hidden)
        .chartXScale(range: .plotDimension(startPadding: 10, endPadding: 10))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 5)) { value in
                AxisValueLabel(format: .dateTime.day(), centered: false, anchor: .top)
                    .font(DS.Font.system(size: 11))
                    .foregroundStyle(DS.Colors.textTertiary)
            }
        }
        .frame(height: 180)
        .mask(alignment: .leading) {
            GeometryReader { proxy in
                Rectangle().frame(width: proxy.size.width * chartReveal)
            }
        }
        .onChange(of: viewModel.actual.isEmpty, initial: true) { _, isEmpty in
            guard !isEmpty, chartReveal == 0 else { return }
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.9)) { chartReveal = 1 }
        }
        .padding(.top, 8)
    }

    private var lineTint: Color {
        switch viewModel.status {
        case .onTrack: DS.Colors.leaf
        case .warning: DS.Colors.orange
        case .over: DS.Colors.spent
        }
    }

    private var periodSwitcher: some View {
        HStack(spacing: 10) {
            arrow("chevron.left", enabled: true) {
                Task { await viewModel.shiftPeriod(-1) }
            }
            Text(viewModel.periodTitle)
                .font(DS.Font.system(size: 15, weight: .medium))
                .foregroundStyle(DS.Colors.textPrimary)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .dsGlassCapsule(interactive: false)
            arrow("chevron.right", enabled: viewModel.canGoForward) {
                Task { await viewModel.shiftPeriod(1) }
            }
        }
    }

    private func arrow(_ systemName: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button {
            action()
            HapticsEngine.shared.keyTap()
        } label: {
            Image(systemName: systemName)
                .font(DS.Font.system(size: 14, weight: .semibold))
                .foregroundStyle(enabled ? DS.Colors.textPrimary : DS.Colors.textDisabled)
                .frame(width: 44, height: 44)
                .dsSurfaceCircle()
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private var cards: some View {
        HStack(spacing: 12) {
            card(title: "Available") {
                Text(viewModel.availableText)
                    .font(DS.Font.system(size: 24, weight: .bold, design: .rounded))
                    .foregroundStyle(viewModel.isOverspent ? DS.Colors.spent : DS.Colors.textPrimary)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)

                Spacer(minLength: 8)

                BudgetProgressBar(ratio: viewModel.availableRatio, tint: lineTint)
                Text("Budget \(viewModel.limitText)")
                    .font(DS.Font.system(size: 12))
                    .foregroundStyle(DS.Colors.textTertiary)
            }

            card(title: "Forecast") {
                Text(viewModel.projectedText)
                    .font(DS.Font.system(size: 24, weight: .bold, design: .rounded))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)

                Spacer(minLength: 8)

                BudgetProgressBar(
                    ratio: viewModel.projectedRatio,
                    tint: viewModel.projectedRatio >= 1 ? DS.Colors.spent : DS.Colors.accent
                )
                VStack(alignment: .leading, spacing: 1) {
                    Text("Current pace")
                    Text(viewModel.paceText)
                        .foregroundStyle(DS.Colors.textSecondary)
                }
                .font(DS.Font.system(size: 12))
                .foregroundStyle(DS.Colors.textTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            }
        }
    }

    private func card(title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(DS.Font.system(size: 13))
                .foregroundStyle(DS.Colors.textSecondary)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 148, alignment: .topLeading)
        .dsSurfaceCard(cornerRadius: DS.Radius.card)
    }

    @ViewBuilder
    private var operations: some View {
        if !viewModel.operations.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Operations")
                    .font(DS.Font.system(size: 13, weight: .semibold))
                    .foregroundStyle(DS.Colors.textSecondary)
                    .padding(.leading, 6)
                    .accessibilityAddTraits(.isHeader)

                VStack(spacing: 0) {
                    ForEach(Array(viewModel.operations.enumerated()), id: \.element.id) { index, row in
                        operationRow(row)
                        if index < viewModel.operations.count - 1 {
                            RowSeparator(leadingInset: 58)
                        }
                    }
                }
                .dsSurfaceCard(cornerRadius: DS.Radius.card)
            }
        } else if viewModel.isLoaded {
            Text("No spending in this period yet.")
                .font(DS.Font.system(size: 14))
                .foregroundStyle(DS.Colors.textTertiary)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 24)
        }
    }

    private func operationRow(_ row: BudgetDetailViewModel.OperationRow) -> some View {
        HStack(spacing: 12) {
            CategoryAvatar(
                imageData: row.imageData,
                icon: row.icon,
                colorHex: row.colorHex,
                size: 34,
                cornerRadius: nil
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .font(DS.Font.system(size: 15.5, weight: .medium))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .lineLimit(1)
                Text(row.dateText)
                    .font(DS.Font.system(size: 12.5))
                    .foregroundStyle(DS.Colors.textTertiary)
            }
            Spacer()
            Text(row.amountText)
                .font(DS.Font.system(size: 15.5, weight: .semibold))
                .foregroundStyle(DS.Colors.textPrimary)
        }
        .padding(.horizontal, 14)
        .frame(height: 58)
    }
}

struct BudgetProgressBar: View {
    let ratio: Double
    let tint: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shownRatio = 0.0

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(tint)
                    .frame(width: max(0, min(1, shownRatio)) * proxy.size.width)
            }
        }
        .frame(height: 8)
        .dsGlass(
            in: Capsule(),
            interactive: false,
            tint: DS.Colors.tray
        )
        .onAppear {
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.7).delay(0.25)) { shownRatio = ratio }
        }
        .onChange(of: ratio) { _, newRatio in
            withAnimation(reduceMotion ? nil : DS.Motion.spring) { shownRatio = newRatio }
        }
    }
}

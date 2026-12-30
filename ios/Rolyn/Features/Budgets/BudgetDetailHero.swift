import SwiftUI

struct BudgetDetailHero: View {
    let viewModel: BudgetDetailViewModel
    @Binding var isReading: Bool
    let onShift: (Int) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable private var settings = AppSettings.shared

    private enum Layout {
        static let height: CGFloat = 308
    }

    var body: some View {
        VStack(spacing: DS.Spacing.s) {
            controls
                .padding(.horizontal, DS.Spacing.margin)
            if let overview = viewModel.overview {
                ZStack {
                    switch settings.budgetChart {
                    case .line: line(overview).transition(.opacity)
                    case .ring: ring(overview).transition(.opacity)
                    }
                }
                .frame(minHeight: Layout.height)
                notes
            }
        }
        .animation(reduceMotion ? nil : DS.Motion.spring, value: settings.budgetChart)
        .fadesUnderHeader()
    }

    private var controls: some View {
        HStack(spacing: 0) {
            Color.clear
                .frame(maxWidth: BudgetChartSwitch.width, maxHeight: 0)
                .layoutPriority(1)
            Spacer(minLength: 0)
            BudgetPeriodArrows(
                title: viewModel.periodTitle,
                canGoForward: !viewModel.isCurrentPeriod,
                identifier: "budget.period",
                onShift: onShift
            )
            .layoutPriority(2)
            Spacer(minLength: 0)
            BudgetChartSwitch(selection: $settings.budgetChart)
                .layoutPriority(2)
        }
    }

    private func line(_ overview: BudgetsViewModel.Overview) -> some View {
        VStack(spacing: DS.Spacing.m) {
            VStack(spacing: DS.Spacing.xs) {
                Text(overview.title)
                    .font(DS.Font.role(.label))
                    .foregroundStyle(DS.Colors.textSecondary)
                HeroAmount(text: overview.amountText, valueMinor: overview.leftMinor, color: figureColor(overview))
                caption(overview)
            }
            .padding(.horizontal, DS.Spacing.margin)
            .modifier(SpokenHero(overview: overview, details: spoken(overview)))
            if let trend = viewModel.trend {
                BudgetTrend(trend: trend, isCurrentPeriod: viewModel.isCurrentPeriod, isHeld: $isReading)
            }
        }
    }

    private func ring(_ overview: BudgetsViewModel.Overview) -> some View {
        VStack(spacing: DS.Spacing.m) {
            BudgetGauge(overview: overview, pace: viewModel.pace, color: figureColor(overview))
            VStack(spacing: DS.Spacing.xs) {
                caption(overview)
                if let forecast = viewModel.forecastText {
                    Text(forecast)
                        .font(DS.Font.role(.caption))
                        .monospacedDigit()
                        .foregroundStyle(DS.Colors.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
        }
        .padding(.horizontal, DS.Spacing.margin)
        .modifier(SpokenHero(overview: overview, details: spoken(overview)))
    }

    private func figureColor(_ overview: BudgetsViewModel.Overview) -> Color {
        overview.isOver ? DS.Colors.spent : DS.Colors.textPrimary
    }

    private func caption(_ overview: BudgetsViewModel.Overview) -> some View {
        captionText(overview)
            .font(DS.Font.role(.label))
            .monospacedDigit()
            .foregroundStyle(DS.Colors.textSecondary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    private func captionText(_ overview: BudgetsViewModel.Overview) -> Text {
        guard viewModel.isCurrentPeriod else { return Text(viewModel.spentText) }
        guard !overview.isOver else { return Text("\(viewModel.spentText) · \(overview.daysText)") }
        guard let perDay = overview.perDayText else { return Text(overview.daysText) }
        return Text("\(Text(perDay).foregroundStyle(DS.Colors.textPrimary)) · \(overview.daysText)")
    }

    private func spoken(_ overview: BudgetsViewModel.Overview) -> [String] {
        [
            viewModel.isCurrentPeriod && !overview.isOver ? overview.perDayText : viewModel.spentText,
            viewModel.isCurrentPeriod ? overview.daysText : nil,
            viewModel.forecastText,
        ].compactMap(\.self)
    }

    @ViewBuilder
    private var notes: some View {
        if viewModel.dueText != nil || viewModel.carriedText != nil {
            VStack(spacing: DS.Spacing.xs) {
                if let due = viewModel.dueText {
                    Text(due)
                        .accessibilityIdentifier("budget.due")
                }
                if let carried = viewModel.carriedText {
                    Text(carried)
                        .accessibilityIdentifier("budget.carried")
                }
            }
            .font(DS.Font.role(.caption))
            .monospacedDigit()
            .foregroundStyle(DS.Colors.textSecondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, DS.Spacing.margin)
        }
    }
}

private struct SpokenHero: ViewModifier {
    let overview: BudgetsViewModel.Overview
    let details: [String]

    func body(content: Content) -> some View {
        content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(overview.title)
            .accessibilityValue((["\(overview.amountText) \(overview.limitText)"] + details).joined(separator: ", "))
            .accessibilityIdentifier("budget.hero")
    }
}

struct BudgetChartSwitch: View {
    @Binding var selection: AppSettings.BudgetChart

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var thumb

    static let width = DS.Size.chip * 2 + DS.Spacing.xs * 2

    var body: some View {
        HStack(spacing: 0) {
            segment(.line, icon: "chart.line.uptrend.xyaxis", title: "Line")
            segment(.ring, icon: "circle", title: "Ring")
        }
        .padding(.horizontal, DS.Spacing.xs)
        .frame(width: Self.width, height: DS.Size.chip)
        .dsControlGlass(in: Capsule(), tint: DS.Colors.tray)
        .animation(reduceMotion ? nil : DS.Motion.spring, value: selection)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Chart")
    }

    private func segment(_ chart: AppSettings.BudgetChart, icon: String, title: String) -> some View {
        let isSelected = selection == chart
        return Button {
            guard !isSelected else { return }
            selection = chart
            HapticsEngine.shared.action()
        } label: {
            Image(systemName: icon)
                .font(DS.Font.role(.label))
                .foregroundStyle(isSelected ? DS.Colors.textPrimary : DS.Colors.textSecondary)
                .frame(width: DS.Size.chip, height: DS.Size.chip - DS.Spacing.xs * 2)
                .background {
                    if isSelected {
                        Capsule()
                            .fill(DS.Colors.trayThumb)
                            .matchedGeometryEffect(id: "thumb", in: thumb)
                    }
                }
                .frame(height: DS.Size.iconButton)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("budget.chart.\(chart.rawValue)")
    }
}

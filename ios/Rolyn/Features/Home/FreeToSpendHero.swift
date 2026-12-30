import Charts
import SwiftUI

struct FreeToSpendHero: View {
    let card: FreeToSpendCard
    let note: String?
    let onOpenForecast: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 4) {
                Text("Free to spend")
                    .font(DS.Font.system(size: 15, weight: .medium))
                    .foregroundStyle(DS.Colors.textTertiary)
                HeroAmount(text: card.amountText, valueMinor: card.amountMinor)
                pills
                    .padding(.top, 6)
                if let note { HeroNote(text: note) }
            }
            .padding(.horizontal, DS.Spacing.margin)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("home.freeToSpend")

            Button {
                HapticsEngine.shared.action()
                onOpenForecast()
            } label: {
                FreeToSpendChart(card: card)
                    .contentShape(Rectangle())
                    .accessibilityHidden(true)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, DS.Spacing.margin + 4)
            .accessibilityLabel("Balance until payday")
            .accessibilityValue(card.spokenSummary)
            .accessibilityHint("Opens the balance forecast")
        }
        .animation(reduceMotion ? nil : DS.Motion.spring, value: card)
    }

    private var pills: some View {
        HStack(spacing: 8) {
            if let perDay = card.perDayText {
                HeroPill(text: perDay, color: DS.Colors.green, fill: DS.Colors.greenTint)
            }
            if let shortfall = card.shortfallText {
                HeroPill(text: shortfall, color: DS.Colors.spent, fill: DS.Colors.spentTint)
            }
            HeroPill(text: card.daysText)
        }
    }
}

struct AccountBalanceHero: View {
    let card: HomeBalanceModel.BalanceCardModel
    let adjustableAccounts: [Account]
    let onAdjust: (Account) -> Void
    let onEdit: () -> Void
    let onShowAll: () -> Void

    private var isTotal: Bool { card.accountId == nil }

    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 4) {
                Menu {
                    adjustMenu
                    Button("Edit account", systemImage: "square.and.pencil") { onEdit() }
                } label: {
                    HStack(spacing: 6) {
                        Text(isTotal || card.title.isEmpty ? "Your balance" : card.title)
                            .font(DS.Font.system(size: 15, weight: .medium))
                        Image(systemName: "square.and.pencil")
                            .font(DS.Font.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(DS.Colors.textTertiary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(isTotal ? "Your balance" : card.title), adjust or edit account")
                .accessibilityIdentifier("home.balance.menu")

                HeroAmount(text: card.balanceWhole + card.balanceFraction, valueMinor: card.balanceMinor)

                if let note = card.note { HeroNote(text: note) }

                if !isTotal {
                    Button {
                        HapticsEngine.shared.keyTap()
                        onShowAll()
                    } label: {
                        HeroPill(text: "Show all accounts")
                            .padding(.vertical, 7)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, DS.Spacing.margin)

            BalanceSparkline(
                points: card.points,
                tips: card.tips,
                plotHeight: FreeToSpendChart.height
            )
        }
    }

    @ViewBuilder
    private var adjustMenu: some View {
        if adjustableAccounts.count == 1, let account = adjustableAccounts.first {
            Button("Adjust balance", systemImage: "plusminus") { onAdjust(account) }
        } else if !adjustableAccounts.isEmpty {
            Menu("Adjust balance", systemImage: "plusminus") {
                ForEach(adjustableAccounts) { account in
                    Button(account.name) { onAdjust(account) }
                }
            }
        }
    }
}

private struct HeroAmount: View {
    let text: String
    let valueMinor: Int

    var body: some View {
        Text(text.isEmpty ? "—" : text)
            .font(DS.Font.system(size: DS.Size.heroAmount, weight: .bold, design: .rounded))
            .tracking(-1.6)
            .monospacedDigit()
            .foregroundStyle(DS.Colors.textPrimary)
            .lineLimit(1)
            .minimumScaleFactor(0.4)
            .contentTransition(.numericText(value: Double(valueMinor)))
            .frame(maxWidth: .infinity)
    }
}

private struct HeroNote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(DS.Font.system(size: 13))
            .foregroundStyle(DS.Colors.textTertiary)
            .multilineTextAlignment(.center)
            .padding(.top, 4)
            .accessibilityIdentifier("home.balance.note")
    }
}

private struct HeroPill: View {
    let text: String
    var color: Color = DS.Colors.textPrimary
    var fill: Color = DS.Colors.tray

    var body: some View {
        Text(text)
            .font(DS.Font.system(size: 14, weight: .semibold))
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 12)
            .frame(minHeight: 30)
            .background(fill, in: Capsule())
    }
}

struct FreeToSpendChart: View {
    static let height: CGFloat = 142

    let card: FreeToSpendCard

    private enum Layout {
        static let edgeLabelShare = 0.2
        static let todayMark: CGFloat = 13
        static let endMark: CGFloat = 9
    }

    private var today: BalancePoint? { card.path.first ?? card.history.last }
    private var end: BalancePoint? { card.path.last }

    private var days: ClosedRange<Date> {
        let all = (card.history + card.path).map(\.day)
        guard let first = all.min(), let last = all.max() else { return Date.distantPast...Date.distantFuture }
        return first...last
    }

    private var balances: ClosedRange<Int> {
        let values = (card.history + card.path).map(\.valueMinor)
        guard let lowest = values.min(), let highest = values.max(), lowest != highest else {
            let value = values.first ?? 0
            return Money.saturatedSubtract(value, 1)...Money.saturatedAdd(value, 1)
        }
        let padding = max(1, Money.saturatedSubtract(highest, lowest) / 5)
        return Money.saturatedSubtract(lowest, padding)...Money.saturatedAdd(highest, padding)
    }

    private var labelledDays: [Date] {
        let span = days.upperBound.timeIntervalSince(days.lowerBound)
        guard let today, span > 0 else { return [days.lowerBound] }
        let position = today.day.timeIntervalSince(days.lowerBound) / span
        var result = [days.upperBound]
        if position > Layout.edgeLabelShare { result.append(days.lowerBound) }
        if position < 1 - Layout.edgeLabelShare { result.append(today.day) }
        return result.sorted()
    }

    var body: some View {
        Chart {
            ForEach(card.history, id: \.day) { point in
                AreaMark(
                    x: .value("Day", point.day),
                    yStart: .value("Base", balances.lowerBound),
                    yEnd: .value("Balance", point.valueMinor)
                )
                .interpolationMethod(.monotone)
                .foregroundStyle(
                    LinearGradient(
                        colors: [DS.Colors.leaf.opacity(0.34), DS.Colors.leaf.opacity(0)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

                LineMark(
                    x: .value("Day", point.day),
                    y: .value("Balance", point.valueMinor),
                    series: .value("Series", "Balance")
                )
                .interpolationMethod(.monotone)
                .lineStyle(StrokeStyle(lineWidth: 2.8, lineCap: .round))
                .foregroundStyle(DS.Colors.leaf)
            }

            ForEach(card.path, id: \.day) { point in
                LineMark(
                    x: .value("Day", point.day),
                    y: .value("Balance", point.valueMinor),
                    series: .value("Series", "After payments")
                )
                .interpolationMethod(.monotone)
                .lineStyle(StrokeStyle(lineWidth: 2.4, lineCap: .round, dash: [0.5, 6]))
                .foregroundStyle(DS.Colors.leaf)
            }

            if let end {
                PointMark(x: .value("Day", end.day), y: .value("Balance", end.valueMinor))
                    .symbol {
                        Circle()
                            .fill(DS.Colors.background)
                            .strokeBorder(DS.Colors.leaf, lineWidth: 2.4)
                            .frame(width: Layout.endMark, height: Layout.endMark)
                    }
            }

            if let today {
                PointMark(x: .value("Day", today.day), y: .value("Balance", today.valueMinor))
                    .symbol {
                        Circle()
                            .fill(DS.Colors.leaf)
                            .strokeBorder(DS.Colors.background, lineWidth: 2)
                            .frame(width: Layout.todayMark, height: Layout.todayMark)
                    }
            }
        }
        .chartXScale(domain: days, range: .plotDimension(padding: 7))
        .chartYScale(domain: balances)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .chartXAxis {
            AxisMarks(values: labelledDays) { value in
                if let day = value.as(Date.self) {
                    AxisValueLabel(anchor: anchor(for: day), collisionResolution: .disabled) {
                        Text(label(for: day))
                            .font(DS.Font.system(size: 12, weight: day == today?.day ? .semibold : .regular))
                            .foregroundStyle(day == today?.day ? DS.Colors.textPrimary : DS.Colors.textTertiary)
                    }
                }
            }
        }
        .frame(height: Self.height)
    }

    private func label(for day: Date) -> String {
        if day == today?.day { return "Today" }
        if day == days.upperBound { return card.endLabel }
        return Formatters.dayMonth(day)
    }

    private func anchor(for day: Date) -> UnitPoint {
        if day == days.lowerBound { return .topLeading }
        if day == days.upperBound { return .topTrailing }
        return .top
    }
}

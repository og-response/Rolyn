import Charts
import SwiftUI

struct OlynChartCard: View {
    let chart: OlynChart

    private var seriesNames: [String] {
        chart.points.reduce(into: [String]()) { if !$0.contains($1.series) { $0.append($1.series) } }
    }

    private func value(_ point: OlynChart.Point) -> Double {
        NSDecimalNumber(decimal: Money(amountMinor: point.minor, currency: chart.currency).decimalValue).doubleValue
    }

    private func compact(_ amount: Double) -> String {
        amount.formatted(.number.notation(.compactName).precision(.significantDigits(1...3)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(chart.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                Spacer()
                Text(chart.currency.code)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(DS.Colors.textSecondary)
            }
            switch chart.style {
            case .groupedBars: groupedBars
            case .ranking: ranking
            case .line: line
            }
        }
        .padding(14)
        .background(DS.Colors.card, in: RoundedRectangle(cornerRadius: DS.Radius.field))
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(chart.title)
        .accessibilityValue(chart.points.map {
            "\($0.label), \($0.series): \(Formatters.money(minor: $0.minor, currency: chart.currency))"
        }.joined(separator: "; "))
        .accessibilityIdentifier("olyn.chart")
    }

    private var groupedBars: some View {
        Chart(chart.points, id: \.self) { point in
            BarMark(x: .value("Period", point.label), y: .value("Amount", value(point)))
                .foregroundStyle(by: .value("Series", point.series))
                .position(by: .value("Series", point.series))
                .cornerRadius(4)
        }
        .chartForegroundStyleScale(domain: seriesNames, range: [DS.Colors.spent, DS.Colors.green])
        .chartYAxis { AxisMarks { mark in
            AxisGridLine().foregroundStyle(DS.Colors.textTertiary.opacity(0.3))
            AxisValueLabel { if let amount = mark.as(Double.self) { Text(compact(amount)) } }
        } }
        .chartLegend(position: .top, alignment: .leading)
        .frame(height: 190)
    }

    private var ranking: some View {
        let maximum = chart.points.map(value).max() ?? 1
        return VStack(spacing: 10) {
            ForEach(chart.points, id: \.self) { point in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(point.label).font(.footnote).foregroundStyle(DS.Colors.textPrimary).lineLimit(1)
                        Spacer()
                        Text(Formatters.money(minor: point.minor, currency: chart.currency))
                            .font(.footnote.weight(.semibold)).monospacedDigit()
                            .foregroundStyle(DS.Colors.textPrimary)
                    }
                    GeometryReader { proxy in
                        Capsule().fill(DS.Colors.spent.opacity(0.85))
                            .frame(width: max(4, proxy.size.width * value(point) / maximum))
                    }
                    .frame(height: 6)
                }
            }
        }
    }

    private var line: some View {
        Chart(chart.points, id: \.self) { point in
            AreaMark(x: .value("Month", point.label), y: .value("Amount", value(point)))
                .foregroundStyle(DS.Colors.accent.opacity(0.18))
                .interpolationMethod(.monotone)
            LineMark(x: .value("Month", point.label), y: .value("Amount", value(point)))
                .foregroundStyle(DS.Colors.accent)
                .interpolationMethod(.monotone)
                .lineStyle(StrokeStyle(lineWidth: 2.5))
            PointMark(x: .value("Month", point.label), y: .value("Amount", value(point)))
                .foregroundStyle(DS.Colors.accent)
                .symbolSize(28)
        }
        .chartYAxis { AxisMarks { mark in
            AxisGridLine().foregroundStyle(DS.Colors.textTertiary.opacity(0.3))
            AxisValueLabel { if let amount = mark.as(Double.self) { Text(compact(amount)) } }
        } }
        .frame(height: 170)
    }
}

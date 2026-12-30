import SwiftUI

struct OlynAnalysisCard: View {
    let analysis: OlynAnalysis

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(analysis.heading)
                    .font(.headline)
                    .foregroundStyle(DS.Colors.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                if let period = analysis.reports.first?.periodLabel {
                    Text(verbatim: period)
                        .font(.caption)
                        .foregroundStyle(DS.Colors.textSecondary)
                }
            }
            ForEach(Array(analysis.reports.enumerated()), id: \.offset) { index, report in
                if index > 0 { rule }
                summary(report, showCurrency: analysis.reports.count > 1)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.Colors.card, in: RoundedRectangle(cornerRadius: DS.Radius.field))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(analysis.plainText)
        .accessibilityIdentifier("olyn.reply")
    }

    private func summary(_ report: OlynSpendingAnalysis, showCurrency: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if showCurrency {
                Text(verbatim: report.spending.currency.code)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(DS.Colors.textSecondary)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(analysis.spendingTitle)
                    .font(.subheadline)
                    .foregroundStyle(DS.Colors.textSecondary)
                Text(verbatim: OlynAnalysis.format(report.spending))
                    .font(.title2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(DS.Colors.textPrimary)
            }
            rule
            VStack(spacing: 9) {
                amountRow(analysis.incomeTitle, report.income)
                amountRow(analysis.netTitle, report.income - report.spending, emphasized: true)
            }
            if let previous = report.previousComparableSpending {
                VStack(alignment: .leading, spacing: 4) {
                    amountRow(analysis.comparisonTitle, previous)
                    Text(analysis.language.text("Change in expenses", "Изменение расходов", "Zmiana wydatków", "Зміна витрат")
                         + " · " + OlynAnalysis.format(report.spending - previous, signed: true))
                        .font(.caption)
                        .foregroundStyle(DS.Colors.textSecondary)
                }
            } else if analysis.period == .current {
                Text(analysis.missingComparison)
                    .font(.caption)
                    .foregroundStyle(DS.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !report.categories.isEmpty {
                rule
                Text(analysis.categoriesTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                VStack(spacing: 8) {
                    ForEach(Array(report.categories.prefix(3).enumerated()), id: \.offset) { _, category in
                        amountRow(category.name, category.spending)
                    }
                }
            }
        }
    }

    private var rule: some View {
        Rectangle().fill(DS.Colors.separator).frame(height: 1)
    }

    private func amountRow(_ caption: String, _ money: Money, emphasized: Bool = false) -> some View {
        let label = Text(verbatim: caption)
            .font(emphasized ? .subheadline.weight(.semibold) : .subheadline)
            .foregroundStyle(emphasized ? DS.Colors.textPrimary : DS.Colors.textSecondary)
        let value = Text(verbatim: OlynAnalysis.format(money, signed: emphasized))
            .font(emphasized ? .headline : .subheadline.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(emphasized && money.isNegative ? DS.Colors.spent : DS.Colors.textPrimary)
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                label.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                value.fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                label
                value
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

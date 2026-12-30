import Foundation

struct OlynAnalysis: Equatable, Sendable {
    let period: OlynRequest.AnalysisPeriod
    let language: OlynLanguage
    let reports: [OlynSpendingAnalysis]

    var heading: String {
        if case .history(let window) = period {
            return language.text("Analysis", "Анализ", "Analiza", "Аналіз") + " · " + window.label(in: language)
        }
        if period == .previous {
            return language.text("Previous period analysis", "Анализ за прошлый период",
                                 "Analiza poprzedniego okresu", "Аналіз за минулий період")
        }
        return language.text("Current period analysis", "Анализ за текущий период",
                             "Analiza bieżącego okresu", "Аналіз за поточний період")
    }

    var empty: String {
        language.text("There are no recorded transactions for this period in the selected accounts.",
                      "За этот период в выбранных счетах нет записанных операций.",
                      "W tym okresie nie ma zapisanych operacji na wybranych kontach.",
                      "За цей період у вибраних рахунках немає записаних операцій.")
    }

    var spendingTitle: String { language.text("Expenses", "Расходы", "Wydatki", "Витрати") }
    var incomeTitle: String { language.text("Income", "Доходы", "Dochody", "Доходи") }
    var netTitle: String { language.text("Net", "Разница", "Różnica", "Різниця") }
    var comparisonTitle: String {
        language.text("Same point last period", "Тот же отрезок прошлого периода",
                      "Ten sam etap poprzedniego okresu", "Такий самий відрізок минулого періоду")
    }
    var missingComparison: String {
        language.text("No comparable transactions from the previous period.", "Нет операций за сопоставимый отрезок прошлого периода.",
                      "Brak operacji w porównywalnej części poprzedniego okresu.", "Немає операцій за зіставний відрізок минулого періоду.")
    }
    var categoriesTitle: String {
        language.text("Top expense categories", "Крупнейшие категории расходов",
                      "Największe kategorie wydatków", "Найбільші категорії витрат")
    }

    @MainActor
    var plainText: String {
        guard let first = reports.first else { return empty }
        return ([heading, first.periodLabel].compactMap { $0 } + reports.map { report in
            var lines = [
                report.spending.currency.code,
                "\(spendingTitle) · \(Self.format(report.spending))",
                "\(incomeTitle) · \(Self.format(report.income))",
                "\(netTitle) · \(Self.format(report.income - report.spending, signed: true))"
            ]
            if let previous = report.previousComparableSpending {
                lines.append("\(comparisonTitle) · \(Self.format(previous)) (\(Self.format(report.spending - previous, signed: true)))")
            } else if period == .current {
                lines.append(missingComparison)
            }
            if !report.categories.isEmpty {
                lines.append(categoriesTitle)
                lines += report.categories.prefix(3).map { "\($0.name) · \(Self.format($0.spending))" }
            }
            return lines.joined(separator: "\n")
        }).joined(separator: "\n\n")
    }

    @MainActor
    static func format(_ money: Money, signed: Bool = false) -> String {
        Formatters.money(minor: money.amountMinor, currency: money.currency, forceSign: signed)
    }
}

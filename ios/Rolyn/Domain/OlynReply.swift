import Foundation

struct OlynSpendingAnalysis: Equatable, Sendable {
    struct Category: Equatable, Sendable {
        let name: String
        let spending: Money
    }

    let spending: Money
    let income: Money
    let categories: [Category]
    let previousComparableSpending: Money?
    let periodLabel: String?
}

extension AssistantContext {
    @MainActor
    func olynReply(to question: OlynRequest.Question, language: OlynLanguage = .english) throws -> String {
        switch question {
        case .help:
            return language.scopeReply + " " + language.text(
                "Try “Analyze my spending” or “How do I import a statement?”",
                "Попробуй «проведи анализ расходов» или «как импортировать выписку?»",
                "Spróbuj „przeanalizuj moje wydatki” lub „jak zaimportować wyciąg?”",
                "Спробуй «проаналізуй мої витрати» або «як імпортувати виписку?»"
            )
        case let .guide(topic):
            return topic.reply(in: language)
        case let .analysis(period, language):
            return try olynAnalysis(period: period, language: language).plainText
        case .spending: return try olynMetric(.spending, period: .current, language: language)
        case .income: return try olynMetric(.income, period: .current, language: language)
        case .topSpending: return try olynMetric(.topSpending, period: .current, language: language)
        case let .previousMetric(metric): return try olynMetric(metric, period: .previous, language: language)
        case let .historicalMetric(metric, window): return try olynMetric(metric, period: .history(window), language: language)
        case .balance, .accountBalances:
            let payload = try olynObject(balancesJSON())
            let lines: [String]
            let heading: String
            if question == .accountBalances {
                let accounts = payload["accounts"] as? [[String: Any]] ?? []
                lines = accounts.map { "\(Self.olynLabel($0["name"])) · \(Self.olynMoney($0["balance"]))" }
                heading = language.text("Balances by account", "Баланс по счетам", "Salda kont", "Баланс за рахунками")
            } else {
                let balances = payload["totalsByCurrency"] as? [[String: String]] ?? []
                lines = balances.map(Self.olynMoney)
                heading = language.text("Saved balance in the current scope", "Баланс по выбранным счетам",
                                        "Saldo wybranych kont", "Баланс вибраних рахунків")
            }
            return Self.olynList(heading, lines, empty: language.text(
                "No accounts contribute to the balance in this scope.", "В выбранных счетах нет данных для баланса.",
                "Brak danych o saldzie wybranych kont.", "Немає даних про баланс вибраних рахунків."
            ))
        case .budgets:
            let budgets = try olynObject(budgetsJSON())["budgets"] as? [[String: Any]] ?? []
            let lines = budgets.prefix(8).map { row in
                let used = Self.olynMoney(row["spendingInSelectedAccounts"])
                let limit = Self.olynMoney(row["workspaceLimit"])
                let remaining = Self.olynMoney(row["remainingAgainstSelectedSpending"])
                let label = language.text("remaining", "осталось", "pozostało", "залишилося")
                return "\(Self.olynLabel(row["category"])) · \(used) / \(limit) · \(label) \(remaining)"
            }
            return Self.olynList(language.text(
                "Budgets this cycle · spending in selected accounts", "Бюджеты за текущий период · траты по выбранным счетам",
                "Budżety w tym okresie · wydatki z wybranych kont", "Бюджети за поточний період · витрати з вибраних рахунків"
            ), lines, empty: language.text(
                "There are no applicable budgets in this workspace.", "В этом рабочем пространстве нет бюджетов.",
                "W tym obszarze roboczym nie ma budżetów.", "У цьому робочому просторі немає бюджетів."
            ))
        case .subscriptions:
            let saved = try olynObject(subscriptionsJSON())
            let totals = (saved["monthlyTotalsByCurrency"] as? [[String: String]] ?? []).map(Self.olynMoney)
            let lines = (saved["subscriptions"] as? [[String: Any]] ?? []).prefix(8).map { row in
                let date = olynReportingDate(row["nextCharge"], language: language)
                return [Self.olynLabel(row["name"]), Self.olynMoney(row["monthlyEquivalent"]), date]
                    .compactMap { $0 }.joined(separator: " · ")
            }
            return Self.olynList(language.text("Saved subscriptions per month", "Подписки в месяц",
                                                "Subskrypcje miesięcznie", "Підписки на місяць")
                                 + " · " + totals.joined(separator: " · "), lines, empty: language.text(
                "There are no subscriptions saved in this workspace.", "В этом рабочем пространстве нет подписок.",
                "W tym obszarze roboczym nie ma subskrypcji.", "У цьому робочому просторі немає підписок."
            ))
        case .loan, .overpayment:
            let extra: String
            if case let .overpayment(amount) = question { extra = amount } else { extra = "0" }
            let loan = try olynObject(loanJSON(extraMonthly: extra))
            guard loan["available"] as? Bool == true,
                  let result = loan["scenario"] as? [String: Any] else {
                return language.text(
                    "There is no saved loan in this scope. Add one under Settings → Loans.",
                    "Здесь нет сохранённого кредита. Его можно добавить в Settings → Loans.",
                    "Nie ma tu zapisanego kredytu. Dodaj go w Settings → Loans.",
                    "Тут немає збереженого кредиту. Додай його в Settings → Loans."
                )
            }
            var lines = ["\(language.text("Balance", "Остаток", "Saldo", "Залишок")) · \(Self.olynMoney(loan["balance"]))"]
            if case .overpayment = question {
                lines.append("\(language.text("Extra each month", "Доплата в месяц", "Nadpłata miesięczna", "Доплата на місяць")) · \(Self.olynMoney(loan["extraMonthly"]))")
            }
            if result["fullyRepaid"] as? Bool == true, let months = result["months"] as? Int {
                let payoff = olynReportingDate(result["payoffDate"], language: language) ?? "\(months)"
                lines.append("\(language.text("Estimated payoff", "Ожидаемое погашение", "Szacowana spłata", "Очікуване погашення")) · \(payoff)")
                lines.append("\(language.text("Estimated interest", "Прогноз процентов", "Szacowane odsetki", "Прогноз відсотків")) · \(Self.olynMoney(result["interest"]))")
                if case .overpayment = question, let savings = Self.olynAmount(loan["interestSaved"]), savings.amountMinor > 0 {
                    lines.append("\(language.text("Interest saved", "Экономия на процентах", "Oszczędność na odsetkach", "Економія на відсотках")) · \(Self.olynFormat(savings))")
                }
            } else {
                lines.append(language.text("The balance is still above zero after 50 years at these payments.",
                    "При таких платежах долг сохраняется через 50 лет.", "Przy takich ratach dług pozostaje po 50 latach.",
                    "За таких платежів борг залишається через 50 років."))
            }
            return Self.olynList(language.text("Loan estimate based on your saved terms", "Расчёт по условиям кредита в Rolyn",
                                                "Szacunek na podstawie warunków kredytu", "Розрахунок за умовами кредиту в Rolyn"), lines, empty: "")
        }
    }

    @MainActor
    private func olynMetric(
        _ metric: OlynRequest.PeriodMetric, period: OlynRequest.AnalysisPeriod, language: OlynLanguage
    ) throws -> String {
        let reports = try olynSpendingAnalysis(period: period, language: language, includeEmpty: period == .current)
        let lines: [String]
        let heading: String
        switch metric {
        case .spending:
            heading = language.text("Recorded expenses this cycle", "Расходы за текущий период", "Wydatki w tym okresie", "Витрати за поточний період")
            if case .history = period {
                lines = reports.flatMap { report in
                    [Self.olynFormat(report.spending)] + report.categories.prefix(3).map {
                        "• \($0.name) · \(Self.olynFormat($0.spending))"
                    }
                }
            } else {
                lines = reports.map { Self.olynFormat($0.spending) }
            }
        case .income:
            heading = language.text("Recorded income this cycle", "Доходы за текущий период", "Dochody w tym okresie", "Доходи за поточний період")
            lines = reports.map { Self.olynFormat($0.income) }
        case .topSpending:
            heading = language.text("Top expense categories this cycle", "Крупнейшие категории расходов", "Największe kategorie wydatków", "Найбільші категорії витрат")
            lines = reports.flatMap { $0.categories.map { "\($0.name) · \(Self.olynFormat($0.spending))" } }
        }
        let previous: String
        switch metric {
        case .spending: previous = language.text("Expenses last period", "Расходы за прошлый период", "Wydatki w poprzednim okresie", "Витрати за минулий період")
        case .income: previous = language.text("Income last period", "Доходы за прошлый период", "Dochody w poprzednim okresie", "Доходи за минулий період")
        case .topSpending: previous = language.text("Top expense categories last period", "Крупнейшие категории прошлого периода", "Największe kategorie poprzedniego okresu", "Найбільші категорії минулого періоду")
        }
        let title: String
        let periodLines: [String]
        if case .history(let window) = period {
            let name = switch metric {
            case .spending: language.text("Expenses", "Расходы", "Wydatki", "Витрати")
            case .income: language.text("Income", "Доходы", "Dochody", "Доходи")
            case .topSpending: language.text("Top expense categories", "Крупнейшие категории расходов",
                                             "Największe kategorie wydatków", "Найбільші категорії витрат")
            }
            title = name + " · " + window.label(in: language)
            periodLines = reports.first?.periodLabel.map { [$0] } ?? []
        } else {
            title = period == .previous ? previous : heading
            periodLines = []
        }
        return Self.olynList(title, lines.isEmpty ? [] : periodLines + lines, empty: language.text(
            "There are no recorded amounts in this period.", "За этот период нет записанных сумм.",
            "Brak zapisanych kwot w tym okresie.", "За цей період немає записаних сум."
        ))
    }

    func olynSpendingAnalysis(
        period: OlynRequest.AnalysisPeriod, language: OlynLanguage, includeEmpty: Bool = false
    ) throws -> [OlynSpendingAnalysis] {
        let reports = try olynObject(spendingJSON())["reportsByCurrency"] as? [[String: Any]] ?? []
        return reports.compactMap { report in
            let totals: [String: Any]
            let categoryRows: [[String: Any]]
            if case .history = period {
                guard let history = report["history"] as? [String: Any] else { return nil }
                totals = history
                categoryRows = history["categories"] as? [[String: Any]] ?? []
            } else {
                let cycles = report["cycles"] as? [[String: Any]] ?? []
                let index = cycles.count - (period == .previous ? 2 : 1)
                guard cycles.indices.contains(index) else { return nil }
                totals = cycles[index]
                let byCycle = report["topCategoriesByCycle"] as? [[[String: Any]]] ?? []
                categoryRows = byCycle.indices.contains(index) ? byCycle[index] : []
            }
            guard let spending = Self.olynAmount(totals["spending"]),
                  let income = Self.olynAmount(totals["income"]), spending.currency == income.currency else { return nil }
            let previous = period == .current ? Self.olynAmount(report["spendingAtSamePointLastCycle"]) : nil
            let sameCurrencyPrevious = previous?.currency == spending.currency ? previous : nil
            guard includeEmpty || (totals["operations"] as? Int ?? 0) > 0 || sameCurrencyPrevious != nil else { return nil }
            let categories: [OlynSpendingAnalysis.Category] = categoryRows.compactMap { row in
                guard let amount = Self.olynAmount(row["spending"]), amount.currency == spending.currency else { return nil }
                return .init(name: Self.olynLabel(row["name"]), spending: amount)
            }
            let dates = ["from", "recordedThrough"].compactMap { olynReportingDate(totals[$0], language: language) }
            return OlynSpendingAnalysis(
                spending: spending, income: income, categories: categories,
                previousComparableSpending: sameCurrencyPrevious,
                periodLabel: dates.count == 2 ? dates.joined(separator: " – ") : nil
            )
        }
    }

    func olynAnalysis(period: OlynRequest.AnalysisPeriod, language: OlynLanguage) throws -> OlynAnalysis {
        let reports = try olynSpendingAnalysis(period: period, language: language)
        return OlynAnalysis(period: period, language: language, reports: reports)
    }

    func olynObject(_ json: String) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              object["error"] == nil else { throw CocoaError(.coderReadCorrupt) }
        return object
    }

    @MainActor
    private static func olynMoney(_ raw: Any?) -> String {
        olynAmount(raw).map { olynFormat($0) } ?? "—"
    }

    static func olynAmount(_ raw: Any?) -> Money? {
        guard let fields = raw as? [String: String], let code = fields["currency"],
              let value = fields["amount"], let decimal = Decimal(string: value, locale: Locale(identifier: "en_US_POSIX"))
        else { return nil }
        return Money(validating: decimal, currency: CurrencyCatalog.currency(code: code))
    }

    @MainActor
    private static func olynFormat(_ money: Money, forceSign: Bool = false) -> String {
        Formatters.money(minor: money.amountMinor, currency: money.currency, forceSign: forceSign)
    }

    private static func olynLabel(_ value: Any?) -> String {
        let source = value as? String ?? ""
        // Store-provided names are displayed as literal labels with no markup.
        let plain = source.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        let label = String(String.UnicodeScalarView(plain).prefix(72))
        return label.isEmpty ? "Unnamed" : label
    }

    private static func olynList(_ title: String, _ lines: [String], empty: String) -> String {
        lines.isEmpty ? empty : ([title, ""] + lines).joined(separator: "\n")
    }
}

extension OlynRequest.Guide {
    func reply(in language: OlynLanguage) -> String {
        switch self {
        case .expense:
            language.text("In Olyn AI, enter a positive amount, its currency and a short name, such as 200 zł coffee. Tap Save expense. You can also use + on Home.",
                          "В Olyn AI напиши сумму, валюту и название, например «200 zł кофе», и нажми Save expense. Можно также нажать + на главном экране.",
                          "W Olyn AI wpisz kwotę, walutę i nazwę, np. „200 zł kawa”, i zapisz wydatek. Możesz też użyć + na ekranie głównym.",
                          "В Olyn AI введи суму, валюту й назву, наприклад «200 zł кава», і збережи витрату. Можна також натиснути + на головному екрані.")
        case .budgets:
            language.text("Open Settings → Budgets to view or add a budget for a category.",
                          "Открой Settings → Budgets, чтобы посмотреть бюджеты или задать лимит для категории.",
                          "Otwórz Settings → Budgets, aby sprawdzić budżety lub ustawić limit kategorii.",
                          "Відкрий Settings → Budgets, щоб переглянути бюджети або встановити ліміт для категорії.")
        case .subscriptions:
            language.text("Open Statistics → Subscriptions to see recurring charges. Select a subscription to check its saved schedule.",
                          "Открой Statistics → Subscriptions, чтобы посмотреть регулярные списания и сохранённый график.",
                          "Otwórz Statistics → Subscriptions, aby zobaczyć opłaty cykliczne i ich harmonogram.",
                          "Відкрий Statistics → Subscriptions, щоб переглянути регулярні списання та їхній графік.")
        case .loan:
            language.text("Open Settings → Loans and save the balance, interest rate and payment. You can then ask Olyn about the payoff or a monthly overpayment.",
                          "Открой Settings → Loans и сохрани остаток, ставку и платёж. После этого Olyn сможет рассчитать срок погашения и эффект доплаты.",
                          "Otwórz Settings → Loans i zapisz saldo, oprocentowanie oraz ratę. Potem zapytaj Olyn o spłatę lub nadpłatę.",
                          "Відкрий Settings → Loans і збережи залишок, ставку й платіж. Після цього Olyn зможе оцінити строк погашення й доплату.")
        case .importData:
            language.text("Open Settings → Import, choose your bank statement and review the detected operations before importing.",
                          "Открой Settings → Import, выбери банковскую выписку и проверь распознанные операции перед импортом.",
                          "Otwórz Settings → Import, wybierz wyciąg bankowy i sprawdź wykryte operacje przed importem.",
                          "Відкрий Settings → Import, вибери банківську виписку й перевір розпізнані операції перед імпортом.")
        case .backup:
            language.text("Open Settings → Data management and select Local backup or iCloud Drive backup.",
                          "Открой Settings → Data management и выбери Local backup или iCloud Drive backup.",
                          "Otwórz Settings → Data management i wybierz Local backup albo iCloud Drive backup.",
                          "Відкрий Settings → Data management і вибери Local backup або iCloud Drive backup.")
        }
    }
}

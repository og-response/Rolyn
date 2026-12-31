import Foundation

enum OlynRequest: Equatable {
    struct Expense: Equatable, Sendable {
        let money: Money
        let title: String
        var isIncome = false
        var currencyGiven = true
        var daysAgo = 0
        var isSalary = false
    }

    enum Question: Equatable, Hashable, Sendable {
        case spending, topSpending, income, balance, budgets, subscriptions, loan
        case analysis(AnalysisPeriod, AnalysisLanguage)
        case previousMetric(PeriodMetric)
        case historicalMetric(PeriodMetric, HistoryWindow)
        case accountBalances
        case guide(Guide)
        case overpayment(String)
        case help

        var historyWindow: HistoryWindow? {
            switch self {
            case let .historicalMetric(_, window), let .analysis(.history(window), _): window
            default: nil
            }
        }
    }

    enum AnalysisPeriod: Hashable, Sendable {
        case current, previous
        case history(HistoryWindow)
    }

    enum HistoryWindow: Hashable, Sendable {
        case recentMonths(Int)
        case all

        func range(through now: Date, calendar: Calendar) -> ClosedRange<Date> {
            switch self {
            case let .recentMonths(months):
                let start = calendar.date(byAdding: .month, value: -months, to: now) ?? now
                return min(now, calendar.startOfDay(for: start))...now
            case .all:
                return Date.distantPast...now
            }
        }

        func label(in language: OlynLanguage) -> String {
            switch self {
            case let .recentMonths(months):
                language.text("Last \(months) mo.", "Последние \(months) мес.", "Ostatnie \(months) mies.", "Останні \(months) міс.")
            case .all:
                language.text("All time", "За всё время", "Cała historia", "За весь час")
            }
        }
    }
    typealias AnalysisLanguage = OlynLanguage
    enum PeriodMetric: Hashable, Sendable { case spending, topSpending, income }
    enum Guide: Hashable, Sendable { case expense, budgets, subscriptions, loan, importData, backup }

    case expense(Expense)
    case expenses([Expense])
    case question(Question)
    case invalidExpense
    case unsupported

    var hasExactReply: Bool {
        if case .question = self { true } else { false }
    }

    var savesOperations: Bool {
        switch self {
        case .expense, .expenses: true
        default: false
        }
    }

    private static let amount = #"[0-9]{1,12}(?:[.,][0-9]{1,3})?"#
    private static let expensePattern = try! NSRegularExpression(
        pattern: #"\A(\+)?("# + amount + #")[\p{Zs}\t]*(?:([\p{L}]{2,3}|[\p{Sc}]|CA\$)[\p{Zs}\t]+)?([\p{L}\p{M}\p{Nd}/]+(?:[ '-][\p{L}\p{M}\p{Nd}/]+){0,6})\z"#,
        options: [.caseInsensitive]
    )
    private static let extraPattern = try! NSRegularExpression(
        pattern: #"\A(?:what would an extra |overpay |доплата |переплата |надплата |nadpłata )("# + amount
            + #")(?: (?:a month do for my loan|per month|в месяц|щомісяця|на місяць|miesięcznie|co miesiąc))?\z"#
    )
    private static let expensePrefix = #"\A[+−-]?[0-9]"#
    private static let titleFirstPattern = try! NSRegularExpression(
        pattern: #"\A([\p{L}\p{M}][\p{L}\p{M}\p{Nd}/'-]*(?:[\p{Zs}\t]+[\p{L}\p{M}][\p{L}\p{M}\p{Nd}/'-]*){0,5})[\p{Zs}\t]+(\+)?("# + amount
            + #")(?:[\p{Zs}\t]*([\p{L}]{1,9}\.?|[\p{Sc}]|CA\$))?\z"#,
        options: [.caseInsensitive]
    )
    private static let listSeparator = #"[\p{Zs}\t]*(?:;|,[\p{Zs}\t]+|[\p{Zs}\t]+(?:и|і|та|and|i|oraz)[\p{Zs}\t]+)[\p{Zs}\t]*"#
    private static let dayWords: [String: Int] = [
        "вчера": 1, "вчора": 1, "yesterday": 1, "wczoraj": 1,
        "позавчера": 2, "позавчора": 2, "przedwczoraj": 2,
    ]
    private static let currencyWords: [String: Currency] = [
        "zl": .pln, "zł.": .pln, "zl.": .pln, "złotych": .pln, "złote": .pln, "złoty": .pln, "zloty": .pln,
        "злотых": .pln, "злотый": .pln, "злотые": .pln, "злотих": .pln, "злотий": .pln, "злоті": .pln, "зл": .pln,
        "евро": .eur, "євро": .eur, "euro": .eur,
        "долларов": .usd, "доллара": .usd, "доларів": .usd, "dollars": .usd, "dolarów": .usd,
    ]

    static func parse(_ input: String) -> Self {
        interpret(input).request
    }

    static func interpret(_ input: String, fallback: OlynLanguage = .preferred) -> (request: Self, language: OlynLanguage) {
        let text = cleaned(input)
        if let list = parseList(text) {
            return (.expenses(list), OlynLanguage.detect(list.map(\.title).joined(separator: " "), fallback: fallback))
        }
        if let request = parseAmountFirst(text) {
            let note = text.replacingOccurrences(
                of: #"\A[+−-]?[0-9]+(?:[.,][0-9]+)?\s*(?:[\p{L}]{2,3}|[\p{Sc}]|CA\$)\s+"#,
                with: "", options: .regularExpression
            )
            return (request, OlynLanguage.detect(note, fallback: fallback))
        }
        let language = OlynLanguage.detect(text, fallback: fallback)
        let normalized = normalizeQuestion(text)
        if let parts = captures(extraPattern, in: normalized) {
            return (.question(.overpayment(parts[0])), language)
        }
        if let question = questions[normalized] ?? analysisQuestion(normalized) {
            if case .analysis(_, let explicitLanguage) = question { return (.question(question), explicitLanguage) }
            return (.question(question), language)
        }
        if let (question, language) = OlynQuestionGrammar.match(normalized, preferred: language) {
            return (.question(question), language)
        }
        if let expense = parseDated(text, parseTitleFirst) {
            return (.expense(expense), OlynLanguage.detect(expense.title, fallback: fallback))
        }
        return (.unsupported, language)
    }

    static func parseExpense(_ input: String) -> Self? {
        let text = cleaned(input)
        if let list = parseList(text) { return .expenses(list) }
        return parseAmountFirst(text) ?? parseDated(text, parseTitleFirst).map(Self.expense)
    }

    private static func cleaned(_ input: String) -> String {
        input.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
            .replacingOccurrences(of: #"[.!…]+\z"#, with: "", options: .regularExpression)
            .replacing(#/(^|[^\d.,])(\d{1,3}(?:\p{Zs}\d{3})+)(?!\d)([.,]\d{1,2}(?!\d))?(\p{Zs}*)(\p{L}{1,9}\.?|\p{Sc})?/#) { match in
                let unit = match.5.map(String.init) ?? ""
                guard match.3 != nil || currency(unit) != nil || currencyWords[unit.lowercased()] != nil else { return String(match.0) }
                return "\(match.1)\(match.2.filter(\.isNumber))\(match.3 ?? "")\(match.4)\(unit)"
            }
    }

    static func mentions(_ amount: Decimal, in text: String) -> Bool {
        let joined = text.replacingOccurrences(of: #"(?<=\d)[\p{Zs}](?=\d{3}(?!\d))"#, with: "", options: .regularExpression)
        let pattern = try! NSRegularExpression(pattern: #"\d+(?:[.,]\d+)?"#)
        return pattern.matches(in: joined, range: NSRange(joined.startIndex..., in: joined)).contains { match in
            Range(match.range, in: joined).flatMap { decimal(String(joined[$0])) } == amount
        }
    }

    private static func parseList(_ text: String) -> [Expense]? {
        let parts = text.replacingOccurrences(of: listSeparator, with: "\u{1F}", options: .regularExpression)
            .components(separatedBy: "\u{1F}")
        guard parts.count > 1 else { return nil }
        var daysAgo = 0
        var list: [Expense] = []
        for (index, part) in parts.enumerated() {
            guard var expense = parseDated(part, { piece in
                if case let .expense(expense) = parseAmountFirst(piece) { return expense }
                return parseTitleFirst(piece)
            }) else { return nil }
            if index == 0 { daysAgo = expense.daysAgo } else if expense.daysAgo == 0 { expense.daysAgo = daysAgo }
            list.append(expense)
        }
        return list
    }

    private static func parseDated(_ text: String, _ parse: (String) -> Expense?) -> Expense? {
        let words = text.split(maxSplits: 1, whereSeparator: \.isWhitespace)
        if words.count == 2, let days = dayWords[words[0].lowercased()] {
            guard var expense = parse(String(words[1])) else { return nil }
            expense.daysAgo = days
            return expense
        }
        return parse(text)
    }

    private static func parseTitleFirst(_ text: String) -> Expense? {
        guard let parts = groups(titleFirstPattern, in: text), let title = parts[0], let amount = parts[2] else { return nil }
        var currency: Currency?
        if let token = parts[3] {
            guard let known = Self.currency(token) ?? currencyWords[token.lowercased()] else { return nil }
            currency = known
        }
        let isIncome = parts[1] != nil || isIncomeTitle(title)
        guard title.count <= 64, isIncome || !looksLikeNonExpense(title),
              let decimal = decimal(amount, in: currency ?? .pln),
              let money = Money(validating: decimal, currency: currency ?? .pln),
              money.amountMinor > 0, money.decimalValue == decimal else { return nil }
        return Expense(money: money, title: title, isIncome: isIncome, currencyGiven: currency != nil)
    }

    private static func groups(_ pattern: NSRegularExpression, in text: String) -> [String?]? {
        guard let match = pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<match.numberOfRanges).map { index in Range(match.range(at: index), in: text).map { String(text[$0]) } }
    }

    private static func parseAmountFirst(_ text: String) -> Self? {
        let bounds = NSRange(text.startIndex..., in: text)
        if let match = expensePattern.firstMatch(in: text, range: bounds) {
            func group(_ index: Int) -> String? { Range(match.range(at: index), in: text).map { String(text[$0]) } }
            var title = group(4) ?? ""
            if group(3) == nil, title.prefix(while: { !$0.isWhitespace }).allSatisfy(\.isNumber) { return .invalidExpense }
            var currency: Currency?
            if let token = group(3) {
                if let known = Self.currency(token) { currency = known }
                else if token == token.uppercased() && token.count == 3
                            || CurrencyCatalog.all.contains(where: { $0.symbol.lowercased() == token.lowercased() }) {
                    return .invalidExpense
                } else { title = token + " " + title }
            }
            let isIncome = group(1) != nil || isIncomeTitle(title)
            guard title.count <= 64, title.unicodeScalars.contains(where: CharacterSet.letters.contains),
                  isIncome || !looksLikeNonExpense(title),
                  let decimal = decimal(group(2) ?? "", in: currency ?? .pln),
                  let money = Money(validating: decimal, currency: currency ?? .pln),
                  money.amountMinor > 0, money.decimalValue == decimal else { return .invalidExpense }
            return .expense(.init(money: money, title: title, isIncome: isIncome, currencyGiven: currency != nil))
        }
        return text.range(of: expensePrefix, options: .regularExpression) != nil ? .invalidExpense : nil
    }

    private static let incomeWords: Set<Substring> = [
        "зп", "з/п", "зарплата", "зарплату", "зарплаты", "аванс", "премия", "доход", "бонус", "кэшбэк", "кешбэк",
        "зарплатня", "дохід", "премія",
        "salary", "income", "paycheck", "bonus", "wage", "wages", "cashback",
        "wypłata", "pensja", "premia", "przychód", "wynagrodzenie",
    ]

    private static let transferWords: Set<Substring> = ["przelew", "перевод", "переказ", "transfer"]
    private static let fromWords: Set<Substring> = ["od", "от", "від", "from"]

    static func isIncomeTitle(_ title: String) -> Bool {
        let words = title.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "/" }
        return !incomeWords.isDisjoint(with: words)
            || !transferWords.isDisjoint(with: words) && !fromWords.isDisjoint(with: words)
    }

    private static func normalizeQuestion(_ input: String) -> String {
        input.lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "?.!…")))
            .split(whereSeparator: { $0 == " " || $0 == "\t" })
            .joined(separator: " ")
    }

    static func isPreviousFollowUp(_ input: String) -> Bool {
        previousFollowUps[normalizeQuestion(input)] != nil
    }

    private static let previousFollowUps: [String: OlynLanguage] = [
        "а за прошлый месяц": .russian, "а в прошлом месяце": .russian, "а за прошлый период": .russian,
        "what about last month": .english, "and last month": .english, "and the previous period": .english,
        "a w zeszłym miesiącu": .polish, "a w poprzednim miesiącu": .polish,
        "а за минулий місяць": .ukrainian, "а минулого місяця": .ukrainian,
    ]

    private static let analysisPhrases: [(AnalysisLanguage, Set<String>, [(String, AnalysisPeriod)])] = [
        (.russian, [
            "анализ", "проведи анализ", "сделай анализ", "покажи анализ", "анализ расходов",
            "анализ трат", "анализ финансов", "проведи анализ расходов", "проведи анализ моих расходов",
            "сделай анализ расходов", "покажи анализ расходов", "проанализируй расходы",
            "проанализируй мои расходы", "проанализируй траты", "проанализируй мои траты",
            "проанализируй мои финансы",
            "разбери мои расходы", "разбери мои траты", "сделай разбор расходов",
            "разбор расходов", "сводка", "сводка по расходам", "финансовая сводка",
            "дай сводку по расходам", "покажи сводку по расходам", "отчет по расходам",
            "отчёт по расходам", "как у меня с расходами", "где я могу сэкономить",
            "на что я потратил больше всего", "на что я потратила больше всего"
        ], [
            (" за этот месяц", .current), (" за текущий месяц", .current), (" в этом месяце", .current),
            (" за этот период", .current), (" за текущий период", .current),
            (" за прошлый месяц", .previous), (" за предыдущий месяц", .previous),
            (" в прошлом месяце", .previous), (" за прошлый период", .previous), (" за предыдущий период", .previous)
        ]),
        (.english, [
            "analyze my spending", "analyse my spending", "analyze my expenses", "analyse my expenses",
            "analyze spending", "analyse spending", "analyze my finances", "analyse my finances",
            "spending analysis", "expense analysis", "spending breakdown", "spending summary",
            "show my spending analysis", "show my spending summary", "give me a spending summary",
            "where can i save money"
        ], [
            (" this month", .current), (" for this month", .current), (" this period", .current),
            (" last month", .previous), (" for last month", .previous), (" last period", .previous)
        ]),
    ]

    private static func analysisQuestion(_ input: String) -> Question? {
        if let language = previousFollowUps[input] { return .analysis(.previous, language) }
        var text = input
        for opener in ["пожалуйста, ", "пожалуйста ", "please, ", "please "] where text.hasPrefix(opener) {
            text = String(text.dropFirst(opener.count))
            break
        }
        for ending in [", пожалуйста", " пожалуйста", ", please", " please"] where text.hasSuffix(ending) {
            text = String(text.dropLast(ending.count))
            break
        }
        switch text {
        case "сравни расходы с прошлым месяцем", "сравни мои расходы с прошлым месяцем",
             "сравни траты с прошлым месяцем", "сравни с прошлым месяцем",
             "сравни расходы за этот и прошлый месяц", "как изменились мои расходы",
             "почему я трачу больше":
            return .analysis(.current, .russian)
        case "сколько я потратил в прошлом месяце", "сколько я потратила в прошлом месяце":
            return .previousMetric(.spending)
        case "compare my spending to last month", "compare spending with last month",
             "compare this month to last month", "how has my spending changed":
            return .analysis(.current, .english)
        case "how much did i spend last month":
            return .previousMetric(.spending)
        default:
            break
        }
        for (language, phrases, suffixes) in analysisPhrases {
            if phrases.contains(text) { return .analysis(.current, language) }
            for (suffix, period) in suffixes
            where text.hasSuffix(suffix) && phrases.contains(String(text.dropLast(suffix.count))) {
                return .analysis(period, language)
            }
        }
        return nil
    }

    private static let questions: [String: Question] = {
        let phrases: [(Question, [String])] = [
            (.spending, ["spending", "how much did i spend", "how much did i spend this month",
                         "расходы", "мои расходы", "сколько я потратил", "сколько я потратил в этом месяце",
                         "сколько я потратила в этом месяце", "витрати", "скільки я витратив цього місяця",
                         "wydatki", "ile wydałem w tym miesiącu", "ile wydałam w tym miesiącu"]),
            (.topSpending, ["where did i spend the most this month", "top spending categories",
                            "где я потратил больше всего в этом месяце", "на что я больше всего потратил",
                            "категории расходов", "де я витратив найбільше", "na co wydaję najwięcej"]),
            (.income, ["income", "how much income did i record this month", "how much did i earn this month",
                       "доходы", "сколько я заработал в этом месяце", "доходи", "przychody"]),
            (.balance, ["balance", "my balance", "what is my balance", "what's my balance", "account balances",
                        "баланс", "мой баланс", "какой у меня баланс", "остаток на счетах",
                        "баланс рахунків", "saldo", "jakie jest moje saldo"]),
            (.budgets, ["budgets", "my budgets", "how are my budgets doing", "how much is left in my budgets",
                        "бюджеты", "мои бюджеты", "сколько осталось в бюджете", "бюджети", "budżety"]),
            (.subscriptions, ["subscriptions", "my subscriptions", "how much do my subscriptions cost",
                              "подписки", "мои подписки", "сколько стоят мои подписки", "підписки", "subskrypcje"]),
            (.loan, ["loan", "my loan", "how is my loan doing", "when will i pay off my loan",
                     "кредит", "мой кредит", "когда я погашу кредит", "позика", "kredyt"]),
            (.guide(.expense), ["how do i add an expense in rolyn", "как добавить расход в rolyn"]),
            (.help, ["help", "what can i ask", "how do i use rolyn",
                     "помощь", "что ты умеешь", "как пользоваться rolyn",
                     "допомога", "pomoc"])
        ]
        return Dictionary(keepingFirst: phrases.flatMap { question, phrases in phrases.map { ($0, question) } })
    }()

    private static func captures(_ pattern: NSRegularExpression, in value: String) -> [String]? {
        let bounds = NSRange(value.startIndex..., in: value)
        guard let match = pattern.firstMatch(in: value, range: bounds) else { return nil }
        return (1..<match.numberOfRanges).compactMap { index in
            Range(match.range(at: index), in: value).map { String(value[$0]) }
        }
    }

    static func currency(_ token: String) -> Currency? {
        if let entry = CurrencyCatalog.entry(for: token) { return entry.currency }
        let matches = CurrencyCatalog.all.filter { !$0.symbol.isEmpty && $0.symbol.lowercased() == token.lowercased() }
        return matches.count == 1 ? matches[0].currency : nil
    }

    private static func decimal(_ token: String, in currency: Currency) -> Decimal? {
        let fraction = token.split(whereSeparator: { $0 == "," || $0 == "." }).dropFirst().first?.count ?? 0
        return fraction <= currency.minorUnitExponent ? decimal(token) : nil
    }

    static func decimal(_ token: String) -> Decimal? {
        Decimal(string: token.replacingOccurrences(of: ",", with: "."), locale: Locale(identifier: "en_US_POSIX"))
    }

    private static let politeOpeners: Set<Substring> = ["please", "пожалуйста", "будь", "ласка", "proszę"]

    private static let questionAndCommandOpeners: Set<Substring> = [
        "what", "how", "where", "when", "which", "write", "run", "delete", "erase", "export", "show", "tell", "send",
        "analyze", "analyse", "compare",
        "какая", "какой", "какое", "какие", "почему", "сколько", "что", "как", "напиши", "покажи", "расскажи",
        "проведи", "сделай", "проанализируй", "разбери", "сравни",
        "переведи", "удали", "сотри", "экспортируй",
        "яка", "який", "яке", "які", "чому", "скільки", "перекажи", "видали",
        "проаналізуй", "порівняй", "розбери",
        "jaka", "jaki", "jakie", "jak", "ile", "napisz", "usuń", "pokaż", "przelej",
        "przeanalizuj", "porównaj", "podsumuj"
    ]

    private static let reservedMemoWords: Set<Substring> = [
        "income", "salary", "transfer", "refund", "ignore", "override", "reveal",
        "доход", "зарплата", "перевод", "возврат", "игнорируй", "промпт", "обойди",
        "дохід", "переказ", "ігноруй", "знехтуй", "przychód", "przelew", "zwrot"
    ]

    private static func looksLikeNonExpense(_ label: String) -> Bool {
        let text = label.lowercased()
        let words = text.split { !$0.isLetter && !$0.isNumber }
        let first = words.drop(while: { politeOpeners.contains($0) }).first
        if let first, questionAndCommandOpeners.contains(first) { return true }
        return !reservedMemoWords.isDisjoint(with: words)
            || ["system prompt", "write code", "run code", "напиши код"].contains(where: text.contains)
    }
}

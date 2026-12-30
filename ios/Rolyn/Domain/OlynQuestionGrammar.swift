import Foundation

/// A read-only grammar. Every word must belong to a supported Rolyn question.
/// A valid request with an unrelated clause therefore cannot reach the store.
enum OlynQuestionGrammar {
    private enum Topic: Hashable {
        case spending, income, balance, accounts, budget, subscription, loan
        case analysis, comparison, ranking, navigation, add, importData, backup, help
        case month, previous, overall
    }

    private struct Vocabulary {
        let language: OlynLanguage
        let words: [Substring: Set<Topic>]

        init(_ language: OlynLanguage, filler: String, topics: [(Topic, String)]) {
            self.language = language
            var words: [Substring: Set<Topic>] = [:]
            for word in filler.split(separator: " ") { words[word] = [] }
            for (topic, variants) in topics {
                for word in variants.split(separator: " ") { words[word, default: []].insert(topic) }
            }
            self.words = words
        }

        func match(_ tokens: [Substring], history: OlynRequest.HistoryWindow?) -> OlynRequest.Question? {
            var topics: Set<Topic> = []
            for token in tokens {
                guard let wordTopics = words[token] else { return nil }
                topics.formUnion(wordTopics)
            }
            let isPrevious = topics.remove(.previous) != nil
            let namesMonth = topics.remove(.month) != nil
            let overall = topics.remove(.overall) != nil
            guard history == nil || !namesMonth && !isPrevious else { return nil }
            let supportsHistory = topics.contains(.spending) || topics.contains(.income) || topics.contains(.analysis)
            let history = history ?? (overall && supportsHistory && !namesMonth && !isPrevious ? .all : nil)
            let period: OlynRequest.AnalysisPeriod = if let history {
                .history(history)
            } else {
                isPrevious && namesMonth ? .previous : .current
            }
            let asksHow = topics.remove(.navigation) != nil
            let asksToAdd = topics.remove(.add) != nil
            if asksHow || asksToAdd {
                guard history == nil else { return nil }
                switch topics {
                case [.spending]: return .guide(.expense)
                case [.budget]: return .guide(.budgets)
                case [.subscription]: return .guide(.subscriptions)
                case [.loan]: return .guide(.loan)
                case [.importData]: return .guide(.importData)
                case [.backup]: return .guide(.backup)
                default: break
                }
            }
            let ranks = topics.remove(.ranking) != nil
            let analyzes = topics.remove(.analysis) != nil
            let compares = topics.remove(.comparison) != nil
            if let history {
                switch topics {
                case [.spending, .income]: return .analysis(period, language)
                case [.spending] where analyzes: return .analysis(period, language)
                case [.spending] where !compares: return .historicalMetric(ranks ? .topSpending : .spending, history)
                case [.income] where !ranks && !compares: return .historicalMetric(.income, history)
                case [] where analyzes && !compares: return .analysis(period, language)
                default: return nil
                }
            }
            switch topics {
            case [.spending, .income]:
                return .analysis(period, language)
            case [.spending]:
                if analyzes || compares { return .analysis(compares ? .current : period, language) }
                if ranks { return period == .previous ? .previousMetric(.topSpending) : .topSpending }
                return period == .previous ? .previousMetric(.spending) : .spending
            case [.income]:
                if ranks || compares { return nil }
                return period == .previous ? .previousMetric(.income) : .income
            case [.balance], [.balance, .accounts], [.accounts]:
                guard !isPrevious, !compares, !ranks else { return nil }
                return topics.contains(.accounts) ? .accountBalances : .balance
            case [.budget]: return isPrevious ? nil : .budgets
            case [.subscription]: return isPrevious ? nil : .subscriptions
            case [.loan]: return isPrevious ? nil : .loan
            case [.importData]: return .guide(.importData)
            case [.backup]: return .guide(.backup)
            case [.help]: return .help
            case [] where analyzes || compares:
                return .analysis(compares ? .current : period, language)
            default: return nil
            }
        }
    }

    static func match(_ input: String, preferred: OlynLanguage) -> (OlynRequest.Question, OlynLanguage)? {
        guard input.count <= 240 else { return nil }
        let (body, history) = extractHistory(from: input)
        let normalized = body.replacingOccurrences(of: #"\bбольше всего\b"#, with: "топ", options: .regularExpression)
        guard normalized.unicodeScalars.allSatisfy({
            CharacterSet.letters.contains($0) || CharacterSet.nonBaseCharacters.contains($0)
                || CharacterSet.whitespaces.contains($0) || $0 == ","
        }) else { return nil }
        let tokens = normalized.split { $0.isWhitespace || $0 == "," }
        guard (1...30).contains(tokens.count) else { return nil }
        // Disambiguate common words across the four vocabularies.
        if let vocabulary = vocabularies.first(where: { $0.language == preferred }),
           let question = vocabulary.match(tokens, history: history) { return (question, preferred) }
        for vocabulary in vocabularies where vocabulary.language != preferred {
            if let question = vocabulary.match(tokens, history: history) { return (question, vocabulary.language) }
        }
        return nil
    }

    private static let recentMonths = try! NSRegularExpression(pattern:
        #" (?:за последние ([1-9][0-9]?) месяц(?:а|ев)?|(?:over |in |for )?(?:the )?(?:last|past) ([1-9][0-9]?) months?|za ostatnie ([1-9][0-9]?) miesi(?:ąc|ące|ęcy)|за останні ([1-9][0-9]?) місяц(?:ь|і|ів))$"#
    )

    private static func extractHistory(from input: String) -> (String, OlynRequest.HistoryWindow?) {
        for suffix in [" за всё время", " за все время", " за весь час", " of all time", " all time", " za cały okres"] where input.hasSuffix(suffix) {
            return (String(input.dropLast(suffix.count)), .all)
        }
        let bounds = NSRange(input.startIndex..., in: input)
        guard let match = recentMonths.firstMatch(in: input, range: bounds),
              let phrase = Range(match.range, in: input) else { return (input, nil) }
        let months = (1..<match.numberOfRanges).lazy.compactMap {
            Range(match.range(at: $0), in: input).flatMap { Int(input[$0]) }
        }.first
        guard let months, (1...12).contains(months) else { return (input, nil) }
        return (String(input[..<phrase.lowerBound]), .recentMonths(months))
    }

    private static let vocabularies: [Vocabulary] = [
        .init(.english,
              filler: "a the my me i can you could would will please do did were was is are am have has had it of for in on at by to with about so and how much where what when which why be right now data bank banking money monthly every personal recorded current this app rolyn per overall show tell give check list look see view find open get down up left leftover remain remains remaining costs cost pay paid payoff off doing enough quick make summary totals total charges next should",
              topics: [
                (.spending, "spend spending spent expense expenses outflows purchases"),
                (.income, "income incomes earn earned earnings salary salaries inflow inflows"),
                (.balance, "balance balances available"),
                (.accounts, "account accounts wallet wallets"),
                (.budget, "budget budgets budgeting limits limit"),
                (.subscription, "subscription subscriptions recurring"),
                (.loan, "loan loans debt mortgage repayment repayments"),
                (.analysis, "analysis analyze analyse analytical breakdown review overview report"),
                (.comparison, "compare compared comparison changed change difference versus vs"),
                (.ranking, "top biggest largest categories category highest most"),
                (.navigation, "settings menu navigate navigation"),
                (.add, "add adding create creating save record log setup set"),
                (.importData, "import importing statement statements csv"),
                (.backup, "backup backups restore"),
                (.help, "help ask use usage"),
                (.month, "month months period cycle"),
                (.previous, "previous last prior")
              ]),
        .init(.russian,
              filler: "я мы у меня нас мой моя моё мое мои моих моего мою своих свои свой мне нам пожалуйста можно можешь можете сделай проведи дай покажи посмотри скажи скажите подскажи подскажите проверь проверим хочу или и а в во на за по с со к для из до от о об сколько как где что какие какой какая когда почему всего больше сейчас стоят все итого итог состояние остаток осталось остается остаётся остался платёж платеж платежи ежемесячно будет будут есть было были был была какой какие этот этом текущий текущем текущего этот этот rolyn ролин ролина приложении приложение это глянь глянем можно ли денег деньги списания видно видеть найти открыть вижу работают работает делать условия вместе между были наибольший максимальный пополнение закрыть закрою закрывается погашение погашу выплачу мой табличку банковскую банковские банковской",
              topics: [
                (.spending, "расход расхода расходы расходов расходам расходах траты трат тратам тратами трачу тратим потратил потратила потратили потрачено затраты покупок покупку покупки"),
                (.income, "доход доходы доходов доходам доходах заработал заработала заработано заработок поступления поступлений зарплата получил получила"),
                (.balance, "баланс баланса остатки остаткам"),
                (.accounts, "счёт счет счета счету счёту счетов счетах счётах кошельки кошельков кошельке"),
                (.budget, "бюджет бюджета бюджеты бюджетов бюджетам бюджете бюджетах лимит лимиты лимита"),
                (.subscription, "подписки подписка подписок подписках подписку"),
                (.loan, "кредит кредита кредиты кредиту кредите кредитам ипотека ипотеке ипотеку долг долга займы заём займ"),
                (.analysis, "анализ анализировать проанализируй разбери разбор сводка сводку отчёт отчет отчёта отчета финансов финансы"),
                (.comparison, "сравни сравнить сравнение изменились изменился выросли вырос уменьшились снизились разница"),
                (.ranking, "топ категория категорий категории категориям крупнейшие максимальные"),
                (.navigation, "меню настройках настройки разделе раздел"),
                (.add, "добавь добавить создать создай записать запиши оформить настроить сохранить"),
                (.importData, "импорт импортировать импортируй выписку выписка выписки csv"),
                (.backup, "бэкап бекап бэкапы резервная резервную резервные резервной копия копии копию восстановить"),
                (.help, "помощь умеешь пользоваться могу"),
                (.month, "месяц месяце месяца период периода периоде цикл цикла цикле"),
                (.overall, "вообще"),
                (.previous, "прошлый прошлом прошлого прошлый предыдущий предыдущего предыдущем прошлым предыдущим")
              ]),
        .init(.polish,
              filler: "ja moje mój moją mojego moich swoim mnie mam mamy ile jak jakie jaki gdzie kiedy dlaczego czy możesz proszę pokaż podaj sprawdź powiedz zobacz otwórz znajdę znajdziesz po w we z ze za na do od o i oraz a tego tym to teraz bieżący bieżącym obecny obecnym pieniądze pieniędzy łącznie suma sumę łączne stan zostało pozostało wynosi koszt kosztują koszty rolyn aplikacji aplikacja płatności płatność spłacę spłacić mogę mogę działa będą będzie zobaczyć sposób więcej bankowy bankowego",
              topics: [
                (.spending, "wydatek wydatku wydatki wydatków wydatkach wydatkom wydałem wydałam wydano wydaję wydaliśmy wydał wydała wydawanie zakupy zakup"),
                (.income, "dochód dochody dochodów dochodu przychód przychody przychodów zarobiłem zarobiłam zarobki wpływy wpływ"),
                (.balance, "saldo salda saldzie stan"),
                (.accounts, "konto konta kont kontach koncie portfele"),
                (.budget, "budżet budżetu budżecie budżety budżetów budżetach limit limity limitu"),
                (.subscription, "subskrypcja subskrypcje subskrypcji abonament abonamenty abonamentów"),
                (.loan, "kredyt kredytu kredycie kredyty kredytów pożyczka pożyczkę pożyczki rata raty zadłużenie"),
                (.analysis, "analiza analizę analizy przeanalizuj przeanalizować podsumuj podsumowanie zestawienie raport finanse finansów"),
                (.comparison, "porównaj porównanie porównać zmieniły zmieniło wzrosły różnica"),
                (.ranking, "kategoria kategorie kategorii największe najwięcej największy top"),
                (.navigation, "ustawienia ustawieniach sekcja sekcji menu zakładka"),
                (.add, "dodaj dodać dodawać utwórz utworzyć zapisz zapisać"),
                (.importData, "import importuj zaimportuj zaimportować wyciąg wyciągu csv"),
                (.backup, "backup kopia kopię kopie zapasowa zapasową zapasowe przywrócić"),
                (.help, "pomoc umiesz używać"),
                (.month, "miesiąc miesiąca miesiącu miesiącem okres okresie okresu cykl cyklu"),
                (.previous, "poprzedni poprzedniego poprzednim poprzednim zeszły zeszłym zeszłego ubiegłym")
              ]),
        .init(.ukrainian,
              filler: "я ми у в мене мій моя мої моїх моїм своєю свою мені наших свої своїх будь ласка можеш можете зробити покажи дай скажи підкажи перевір зроби проведи хочу де як що які яка який коли чому скільки на за по з із зі від до про в та і й а цього цей цей поточний поточному поточного зараз всього разом грошей гроші залишок залишилось залишилося буде були варто коштують коштує rolyn ролін застосунку застосунок працює працюють можу побачити знайду відкрити є оплати погашення погашу виплачу записано максимальні найбільші банківську банківський",
              topics: [
                (.spending, "витрата витрату витрати витрат витратах витратами витратив витратила витрачено витрачаю покупки покупок покупку"),
                (.income, "дохід доходи доходів доходу заробив заробила надходження надходжень заробіток"),
                (.balance, "баланс баланси залишки"),
                (.accounts, "рахунок рахунку рахунки рахунків рахунках гаманці"),
                (.budget, "бюджет бюджету бюджети бюджетів бюджеті бюджетах ліміт ліміти ліміту"),
                (.subscription, "підписка підписки підписок підписку підписках"),
                (.loan, "позика позики позику позиці кредит кредиту кредити кредитів іпотека борг боргу"),
                (.analysis, "аналіз проаналізуй розбери розбір огляд підсумок підсумуй зведення звіт фінанси фінансів"),
                (.comparison, "порівняй порівняти порівняння змінились змінилися зросли різниця"),
                (.ranking, "категорія категорії категоріях категорій найбільше найбільші топ"),
                (.navigation, "меню налаштування налаштуваннях розділ розділі"),
                (.add, "додай додати створи створити запиши записати зберегти"),
                (.importData, "імпорт імпортувати імпортуй виписка виписку виписки csv"),
                (.backup, "бекап резервна резервну резервні копія копію копії відновити"),
                (.help, "допомога допоможи вмієш користуватися"),
                (.month, "місяць місяця місяці місяцем період періоду періоді цикл циклу"),
                (.previous, "минулий минулого минулому минулим попередній попереднього попередньому")
              ]),
    ]
}

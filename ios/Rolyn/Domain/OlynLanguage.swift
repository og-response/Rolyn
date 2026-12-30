import Foundation
import NaturalLanguage

enum OlynLanguage: String, CaseIterable, Sendable {
    case english = "en"
    case russian = "ru"
    case polish = "pl"
    case ukrainian = "uk"

    var locale: Locale { Locale(identifier: rawValue) }

    static var preferred: Self {
        Locale.preferredLanguages.lazy.compactMap {
            Locale(identifier: $0).language.languageCode?.identifier
        }.compactMap(Self.init(rawValue:)).first ?? .english
    }

    static func detect(_ input: String, fallback: Self = .preferred) -> Self {
        let text = input.lowercased()
        let words = text.split { !$0.isLetter }.map(String.init)
        let ukrainian = Set(["дохід", "доходи", "витрати", "позика", "допомога", "скільки", "українською"])
        if !ukrainian.isDisjoint(with: words) || text.contains(where: { "іїєґ".contains($0) }) { return .ukrainian }
        if text.contains(where: { "ыэъё".contains($0) }) { return .russian }
        if text.contains(where: { "ąćęłńóśźż".contains($0) }) { return .polish }

        let recognizer = NLLanguageRecognizer()
        recognizer.processString(input)
        if let code = recognizer.dominantLanguage?.rawValue, let language = Self(rawValue: code) {
            return language
        }
        if text.unicodeScalars.contains(where: { (0x0400...0x04FF).contains($0.value) }) {
            return fallback == .ukrainian ? .ukrainian : .russian
        }
        return fallback
    }

    func text(_ english: String, _ russian: String, _ polish: String, _ ukrainian: String) -> String {
        switch self {
        case .english: english
        case .russian: russian
        case .polish: polish
        case .ukrainian: ukrainian
        }
    }

    var scopeReply: String {
        text(
            "I can help with recorded expenses, income, balances, budgets, subscriptions and loans in Rolyn. To add an expense, try 200 zł coffee.",
            "Я отвечаю на вопросы о Rolyn: расходы, доходы, баланс, бюджеты, подписки и кредиты. Для записи расхода напиши «200 zł кофе».",
            "Pomagam w sprawach Rolyn: wydatki, dochody, saldo, budżety, subskrypcje i kredyty. Aby dodać wydatek, wpisz „200 zł kawa”.",
            "Я відповідаю на запитання про Rolyn: витрати, доходи, баланс, бюджети, підписки й кредити. Щоб додати витрату, напиши «200 zł кава»."
        )
    }

    var analysisExample: String {
        text("Analyze my spending", "Проведи анализ расходов", "Przeanalizuj moje wydatki", "Проаналізуй мої витрати")
    }

    var expenseFormatReply: String {
        text(
            "Use a positive amount, currency and short name, such as 200 zł coffee.",
            "Укажи положительную сумму, валюту и короткое название. Например, «200 zł кофе».",
            "Podaj dodatnią kwotę, walutę i krótką nazwę, np. „200 zł kawa”.",
            "Укажи додатну суму, валюту й коротку назву. Наприклад, «200 zł кава»."
        )
    }
}

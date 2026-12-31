import Foundation

extension OlynConnectionError {
    func text(_ name: String, _ language: OlynLanguage) -> String {
        switch self {
        case .key:
            language.text("\(name) did not accept the key. Check it or create a new one.",
                          "\(name) не принял ключ. Проверь его или создай новый.",
                          "\(name) nie przyjął klucza. Sprawdź go albo utwórz nowy.",
                          "\(name) не прийняв ключ. Перевір його або створи новий.")
        case .credit:
            language.text("Your \(name) account has no credit left. Top it up on its site.",
                          "На твоём счёте \(name) закончились деньги. Пополни его на сайте сервиса.",
                          "Na Twoim koncie \(name) skończyły się środki. Doładuj je na stronie usługi.",
                          "На твоєму рахунку \(name) закінчилися гроші. Поповни його на сайті сервісу.")
        case .busy:
            language.text("\(name) is busy or your limit is used up. Try again in a minute.",
                          "\(name) перегружен, или твой лимит исчерпан. Попробуй через минуту.",
                          "\(name) jest przeciążony albo limit się skończył. Spróbuj za minutę.",
                          "\(name) перевантажений, або твій ліміт вичерпано. Спробуй за хвилину.")
        case .model:
            language.text("\(name) has no such model for this key. Choose another one.",
                          "У \(name) нет такой модели для этого ключа. Выбери другую.",
                          "\(name) nie ma takiego modelu dla tego klucza. Wybierz inny.",
                          "У \(name) немає такої моделі для цього ключа. Вибери іншу.")
        case .address:
            language.text("No AI server answers at this address. Check it and try again.",
                          "По этому адресу сервер ИИ не отвечает. Проверь адрес и попробуй ещё раз.",
                          "Pod tym adresem nie odpowiada serwer AI. Sprawdź adres i spróbuj ponownie.",
                          "За цією адресою сервер ШІ не відповідає. Перевір адресу і спробуй ще раз.")
        case .insecure:
            language.text("This address needs https.", "Для этого адреса нужен https.",
                          "Ten adres wymaga https.", "Для цієї адреси потрібен https.")
        case .offline:
            language.text("No internet connection.", "Нет подключения к интернету.",
                          "Brak połączenia z internetem.", "Немає підключення до інтернету.")
        case .noAnswer:
            language.text("\(name) took too long or sent an empty answer. Try again or choose another model.",
                          "\(name) отвечал слишком долго или прислал пустой ответ. Попробуй ещё раз или выбери другую модель.",
                          "\(name) odpowiadał zbyt długo albo przysłał pustą odpowiedź. Spróbuj ponownie lub wybierz inny model.",
                          "\(name) відповідав надто довго або надіслав порожню відповідь. Спробуй ще раз або вибери іншу модель.")
        case let .reply(message):
            "\(name): \(message)"
        }
    }
}

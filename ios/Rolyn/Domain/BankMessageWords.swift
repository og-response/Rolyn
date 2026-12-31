import Foundation

enum BankMessageWords {
    static func sentences(of text: String) -> [NSRange] {
        let whole = NSRange(text.startIndex..., in: text)
        var start = 0
        var result: [NSRange] = []
        for end in sentenceEnd.matches(in: text, range: whole).map(\.range.upperBound) + [whole.upperBound] where end > start {
            result.append(NSRange(location: start, length: end - start))
            start = end
        }
        return result
    }

    static func asksToConfirm(_ text: String) -> Bool { has(request, text) }

    static func isNotDone(_ sentence: String) -> Bool {
        has(announced, sentence) || (has(cancelled, sentence) && isIncome(sentence) != true)
    }

    static func withoutNextCharge(_ text: String) -> String {
        sentences(of: text).map { (text as NSString).substring(with: $0) }
            .filter { !isNotDone($0) || !(has(next, $0) || !BankAmount.written(in: $0).isEmpty) }
            .joined()
    }

    static func isIncome(_ sentence: String) -> Bool? {
        if has(returned, sentence) || has(received, sentence) { return true }
        guard has(refund, sentence) else { return nil }
        if has(sender, sentence) { return true }
        if has(recipient, sentence) { return false }
        return has(loan, sentence) ? nil : true
    }

    static func mentionsConversion(_ text: String) -> Bool { has(conversion, text) }

    static func mentionsFee(_ text: String) -> Bool { has(fee, text) }

    static func mentionsSalary(_ text: String) -> Bool { has(salary, text) }

    private static func has(_ expression: NSRegularExpression, _ text: String) -> Bool {
        expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    private static let sentenceEnd = try! NSRegularExpression(
        pattern: #"\n|(?<!(?i:\b(?:sp|ul|al|nr|no|godz|kw|tel|dn|ok|św|os)))[.!?]\s+(?=[\p{Lu}\d])"#
    )

    private static let request = words(
        #"(?<!\p{L})(?:potwierd[źz](?:i[ćc])?|zatwierd[źz](?:i[ćc])?|autoryzuj|autoryzowa[ćc]|zaakceptuj|zaakceptowa[ćc])(?!\p{L})"#,
        #"(?<!(?:we|hereby|not|n't|n’t|this is to|writing to)\s)(?<!\p{L})(?:confirm|approve|authori[sz]e)(?!\p{L})"#,
        #"(?<!\p{L})(?:подтверди(?:те|ть)?|підтверд(?:и|ь|ьте|іть|ити))(?!\p{L})"#,
        "do potwierdzenia|do autoryzacji|kod (?:blik|sms|autoryzacyjny)",
        "(?:verification|security|one[- ]time|your) (?:pass)?code",
        #"(?<!\p{L})(?:ваш|твой|твій|одноразов\p{L}+|sms|смс|никому|нікому|не сообщайте|не повідомляйте)[\s-]+код(?!\p{L})"#,
        #"(?<!\p{L})код\s*(?:подтвержд|підтвердж|авториз|для|blik|sms|:?\s*\d{4})"#,
        "odrzucon|declined|rejected|отклон|відхилен"
    )

    private static let announced = words(
        #"(?<!\p{L})(?:jutro|tomorrow|завтра|pobierzemy)(?!\p{L})"#,
        "zostanie (?:pobran|obci[ąa][żz]on|[śs]ci[ąa]gni|potr[ąa]con|zwr[óo]con)",
        "will be (?:charged|debited|taken|refunded|returned)",
        "(?:будет|буде) (?:списан|возвращ|поверн)"
    )

    private static let cancelled = words("anulowan|cancell?ed|отмен[её]н|скасован")

    private static let next = words(#"(?<!\p{L})(?:kolejn|nast[ęe]pn|next(?!\p{L})|следующ|наступн)"#)

    private static let returned = words(
        #"(?<!\p{L})(?<!(?:nie|not|не)\s)(?:zwr[óo]con|refunded|reversed|returned|возвращ[её]н|повернут|повернен)"#
    )

    private static let received = opening("wpływ|wplyw|wpłynęł|wplynel|uznanie|cashback|зачислен|поступлен|зарахуван|надходжен")
    private static let refund = opening("zwrot|refund|возврат")
    private static let sender = words(#"(?<!\p{L})(?:od|from|от|від)\s+(?=\p{L})"#)
    private static let recipient = words(
        #"(?<!\p{L})(?:do|to|odbiorca:?|to:|получатель:?|одержувач:?)\s+(?!(?:twoj|twój|pan|pań|kart|kont|rachun|your|the|card|account)\p{L}*)(?=\p{L})"#
    )
    private static let loan = words(#"(?<!\p{L})(?:po[żz]yczk|kredyt|d[łl]ug|loan|debt|долг|за[йе]м|кредит|борг|позик)"#)
    private static let conversion = words("przewalut|przelicz|oryginaln|convert|conversion|exchange rate|original amount|equivalent|конверт",
                                          #"(?<!\p{L})(?:kurs|курс)(?!\p{L})"#)
    private static let fee = words(#"(?<!\p{L})(?:prowizj|op[łl]at|fees?(?!\p{L})|commission|surcharge|комисси|комісі)"#)
    private static let salary = words(
        #"(?<!\p{L})(?:wynagrodzeni|pensj|salary|payroll|paycheck|wages|зарплат|заработн|заробітн)"#
    )

    private static func opening(_ openings: String) -> NSRegularExpression {
        words(#"^\s*(?:\p{L}+:\s*)?(?:"# + openings + ")")
    }

    private static func words(_ patterns: String...) -> NSRegularExpression {
        try! NSRegularExpression(pattern: patterns.joined(separator: "|"), options: [.caseInsensitive])
    }
}

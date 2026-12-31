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
        has(announced, sentence) || has(released, sentence) || (has(terms, sentence) && !has(done, sentence))
            || (has(cancelled, sentence) && isIncome(sentence) != true)
    }

    static func isDone(_ sentence: String) -> Bool { has(done, sentence) || isIncome(sentence) == true }

    static func isPayment(_ sentence: String) -> Bool {
        isCertain(sentence) || opensWithFee(sentence)
    }

    static func isCertain(_ sentence: String) -> Bool {
        isDone(sentence) || has(payment, sentence)
    }

    static func isDoubtful(_ text: String) -> Bool { has(doubt, text) }

    static func introducesAmount(_ word: String) -> Bool {
        has(introduction, word) || (word.first?.isLowercase == true && !has(numbered, word))
    }

    static func asksToPay(_ text: String) -> Bool { has(bill, text) }

    static func withoutNextCharge(_ text: String) -> String {
        sentences(of: text).map { (text as NSString).substring(with: $0) }
            .filter { !isNotDone($0) || !(has(next, $0) || !BankAmount.written(in: $0).isEmpty) }
            .joined()
    }

    static func isIncome(_ sentence: String) -> Bool? {
        if has(returned, sentence) || has(received, sentence) || has(sentToYou, sentence) { return true }
        if has(person, sentence) || has(arrival, sentence) || has(salary, sentence), !has(bill, sentence), !has(recipient, sentence), !has(beneficiary, sentence), !has(spending, sentence) { return true }
        guard has(refund, sentence) else { return nil }
        if has(sender, sentence) { return true }
        if has(recipient, sentence) { return false }
        return has(loan, sentence) ? nil : true
    }

    static func mentionsConversion(_ text: String) -> Bool { has(conversion, text) }

    static func mentionsFee(_ text: String) -> Bool { has(fee, text) }

    static func opensWithFee(_ sentence: String) -> Bool { has(feeLine, sentence) }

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
        "do potwierdzenia|do autoryzacji|kod (?:do|blik|sms|autoryzacyjny)",
        "(?:verification|security|one[- ]time|your) (?:pass)?code",
        #"(?<!\p{L})(?:ваш|твой|твій|одноразов\p{L}+|sms|смс|никому|нікому|не сообщайте|не повідомляйте)[\s-]+код(?!\p{L})"#,
        #"(?<!\p{L})код\s*(?:подтвержд|підтвердж|авториз|для|blik|sms|:?\s*\d{4})"#,
        #"(?<!\p{L})(?<!(?:auth|approval|authori[sz]ation)\s)(?:kod|code):?\s+\d{4,8}(?!\d)"#,
        #"(?<!\p{L})(?:has[łl]o|password|пароль)(?!\p{L})"#,
        #"(?<!\p{L})(?:odpisz|czy to ty|reply (?:yes|y|no)|was (?:this|it) you|это (?:были )?вы|це (?:були )?ви)(?!\p{L})"#,
        "odrzucon|declined|rejected|отклон|відхилен"
    )

    private static let announced = words(
        #"(?<!\p{L})(?:jutro|tomorrow|завтра|pobierzemy|dostaniesz|otrzymasz|you(?:['’]ll| will) (?:get|receive)|отримаєте|получите)(?!\p{L})"#,
        "zostanie (?:pobran|obci[ąa][żz]on|[śs]ci[ąa]gni|potr[ąa]con|zwr[óo]con)",
        "will be (?:charged|debited|taken|refunded|returned)",
        "(?:будет|буде) (?:списан|возвращ|поверн)",
        #"(?<!\p{L})(?:wyniesie|wynios[ąa]|wzro[śs]nie|b[ęe]dzie (?:wynosi|kosztowa)|will (?:cost|rise|increase)|составит|складе|становитиме)"#
    )

    private static let hold = #"(?<!\p{L})(?:pre-?\s?authori[sz]ation|hold(?!\p{L})|blokad|preautoryzacj|холд|блокировк|блокуванн)"#

    private static let released = words(
        hold + #"[^\n]*(?<!\p{L})(?<!(?:nie|not|не)\s)(?:released|lifted|removed|expired|zwolnion|zdj[ęe]t|usuni[ęe]t|wygas[łl]|снят|знят)"#,
        #"(?<!\p{L})(?:released|lifted|removed|zwolnion|zdj[ęe]t|usuni[ęe]t|снят|знят)\p{L}*\s+(?:\p{L}+\s+){0,2}"# + hold,
        "odblokowan|разблокирован|розблокован"
    )

    private static let done = words(
        #"(?<!\p{L})(?<!(?:nie|not|n't|n’t|be|не)\s)(?:pobran|obci[ąa][żz]on|potr[ąa]con|zap[łl]acon|op[łl]acon|wyp[łl]acon|rozliczon|kupion|zaksi[ęe]gowan|zrealizowan|wykonan|zaakceptowan|zatwierdzon|sp[łl]acon|(?:pobra|obci[ąa][żz]y|rozliczy|przela|op[łl]aci|zap[łl]aci)li[śs]my)"#,
        #"(?<!\p{L})(?<!(?:not|n't|n’t|be)\s)(?:charged|debited|collected|paid|spent|withdrawn|credited|received)(?!\p{L})"#,
        #"(?<!\p{L})(?<!не\s)(?:списан|оплачен|зачислен|сплачен|зарахован)"#
    )

    private static let payment = opening(
        "(?:(?:nowa|twoja|your|new|card|online|direct|contactless|mobile|zbli[żz]eniow\\p{L}*|internetow\\p{L}*|mobiln\\p{L}*|бесконтактн\\p{L}*|безконтактн\\p{L}*) )*(?:p[łl]atno[śs][ćc]|zakup|transakcj|obci[ąa][żz]eni|wyp[łl]at|przelew|bilet|ticket|"
            + "payment|purchase|transaction|withdrawal|transfer|debit|оплат|покупк|списан|перевод|переказ|платеж|платіж|(?:karta|card|карта|картка) [*x]*\\d{2,4}(?!\\d))"
    )

    private static let doubt = words(
        #"(?<!\p{L})(?:limit|nieudan|nie powiod|nie zosta|brak [śs]rodk|zaplanowan|termin|przypomin|je[śs]li|czeka|wstrzyman|zablokowan|pr[óo]b[aęy]|pro[śs]b)"#,
        #"(?<!\p{L})(?:fail|unsuccessful|insufficient|scheduled|pending|due(?!\p{L})|reminder|minimum|attempt|blocked|if(?!\p{L})|not(?!\p{L}))"#,
        #"(?<!\p{L})(?:ліміт|лимит|не(?!\p{L})|невдал|неудач|недостат|заплан|якщо|если|до сплати|к оплате)"#
    )

    private static let terms = words(
        #"^\s*(?:\p{L}+:\s*)?(?:\p{L}+\s+){0,3}(?:limit|ліміт|лимит)"#,
        #"^\s*(?:\p{L}+\s+){0,2}(?:win|ofert|offer|promocj|акці|акция)(?!\p{L}*\s*\d)"#,
        #"^\s*(?:\p{L}+\s+){0,2}(?:wygraj|zgarnij|odbierz|zyskaj|oszcz[ęe]d[źz]|earn|save up to|get up to|виграй|выиграй|отримай|получи)(?!\p{L})"#,
        #"(?<!\p{L})(?:(?:new|subscription|regular) price|price (?:from|per)|per (?:month|year)|matures|loka(?:t|c)\p{L}+|now[aey] cen|cena od|новая цена|нова ціна)"#
    )

    private static let bill = words(
        #"(?<!\p{L})(?:do zap[łl]aty|niezap[łl]acon|unpaid|outstanding|zap[łl]a[ćc](?!\p{L})|op[łl]a[ćc](?!\p{L})|termin p[łl]atno[śs]ci|pay (?:by|before|now)|(?:over)?due(?!\s+to|\p{L}))"#,
        #"(?<!\p{L})(?:сплатіть|до сплати|несплачен|неоплачен|оплатите|к оплате|заборгован|задолженн)"#,
        #"(?<!\p{L})(?:pro[śs]b\p{L}* o (?:p[łl]atno|przelew|zap[łl]at)|payment request|request(?:s|ed) |asks? you|pros[iz]\p{L}* ci[ęe]|czeka na|zaloguj|log in|claim|просит|запит на)"#
    )

    private static let numbered = words(
        "^(?:sklep|stacj|pok[oó]j|bilet|stoli|lini|peron|kas|ulic|store|shop|room|station|table|ticket|line|gate|магазин|квит|билет|кас)"
    )

    private static let introduction = words(
        "^(?:kwot|sum|warto[śs]|p[łl]atno|zap[łl]a|zakup|przelew|przela|wp[łl]|wyp[łl]|obci|uznani|zwrot|pobran|transakcj|na$|za$)",
        "^(?:amount|total|payment|paid|purchase|transfer|refund|charged|debited|credited|received|spent|sent|withdr|of$|for$)",
        "^(?:сум|оплат|платеж|платіж|покупк|перевод|переказ|списан|зачислен|зарахуван|поступлен|надходжен|возврат|поверненн|на$)"
    )

    private static let cancelled = words("anulowan|cancell?ed|отмен[её]н|скасован")

    private static let next = words(#"(?<!\p{L})(?:kolejn|nast[ęe]pn|next(?!\p{L})|следующ|наступн)"#)

    private static let returned = words(
        #"(?<!\p{L})(?<!(?:nie|not|не)\s)(?:zwr[óo]con|refunded|reversed|returned|возвращ[её]н|повернут|повернен)"#
    )

    private static let received = opening(
        "wpływ|wplyw|wpłynęł|wplynel|uznanie|cashback|зачислен|поступлен|зарахуван|надходжен|"
            + #"przelew przychodz|incoming|money in(?!\p{L})|входящ|вхідн|you(?:['’]ve| have)? received (?:a (?:payment|transfer)|(?:[A-Z]{3}|US\$|[€£$])?\s?\d)|"#
            + "wp[łl]ata (?:w[łl]asn|got[óo]wk|we wp[łl]atomac|w bankomac|przez bankomat)|cash deposit|пополнение (?:карт|сч[её]т)|поповнення (?:карт|рахунк)"
    )
    private static let sentToYou = words(
        #"(?<!\p{L})(?:карт|счет|счёт|рахун)\p{L}*\s+(?:[*\d]+\s+)?(?:поповнен|пополнен)"#,
        #"(?<!\p{L})(?:(?:sent|paid|transferred) you|(?:przes[łl]a|przela|odda|zwr[óo]ci|wys[łl]a)[łl]a? ci|(?:отправила?|перев[её]ла?|перевел) вам|(?:надіслала?|переказала?) вам|вам (?:переказа|надісла|перев|отправ|прислал)\p{L}*)(?!\p{L})"#
    )
    private static let person = words(
        #"(?<!\p{L})(?:od|from|от|від)\s+(?!(?:your|my|account|card|kart|kont|rachun|visa|mastercard|ваш|счет|счёт|рахун|карт)\p{L}*)(?-i:\p{Lu})"#,
        #"(?<!\p{L})(?:sender|nadawca|отправитель|відправник):?\s"#
    )
    private static let arrival = words(
        #"(?<!\p{L})(?:wp[łl]yn[ąaęe]|credited(?!\p{L})|(?:deposit|payment|transfer|money|funds) received|надійш|поступил)"#,
        #"(?<!\p{L})(?:odda[łl]|zwr[óo]ci[łl]|refunded)\p{L}?\s.*(?<!\p{L})(?:na twoj|na twój|na kart|na kont|to your)"#
    )
    private static let spending = words(
        #"(?<!\p{L})(?:pobra|obci[ąa][żz]|zap[łl]a|zakup|kupi|zam[óo]wien|faktur|charged|debited|paid|purchase|bought|order|invoice|списан|оплат|покупк|купл|сплачен)"#
    )
    private static let beneficiary = words(#"(?<!\p{L})(?:dla|for|для|na rzecz)\s"#)
    private static let refund = opening("zwrot|refund|возврат")
    private static let sender = words(#"(?<!\p{L})(?:od|from|от|від)\s+(?=\p{L})"#)
    private static let recipient = words(
        #"(?<!\p{L})(?:do|to|odbiorca:?|to:|получатель:?|одержувач:?)\s+(?!(?:twoj|twój|pan|pań|kart|kont|rachun|your|the|card|account)\p{L}*)(?=\p{L})"#
    )
    private static let loan = words(#"(?<!\p{L})(?:po[żz]yczk|kredyt|d[łl]ug|loan|debt|долг|за[йе]м|кредит|борг|позик)"#)
    private static let conversion = words("przewalut|przelicz|oryginaln|convert|conversion|exchange rate|original amount|equivalent|конверт",
                                          #"(?<!\p{L})(?:kurs(?:ie|u|em)?|курс(?:у|ом)?)(?!\p{L})"#)
    private static let fee = words(#"(?<!\p{L})(?:prowizj|op[łl]at|fees?(?!\p{L})|commission|surcharge|комисси|комісі)"#)
    private static let feeLine = opening("prowizj|op[łl]at|(?:\\p{L}+ )?fee(?!\\p{L})|commission|комисси|комісі")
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

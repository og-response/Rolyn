import XCTest
@testable import Rolyn

@MainActor
final class BankNotificationReaderTests: XCTestCase {
    private let mbank = BankNotificationReader.text(title: "Nowa operacja kartą", subtitle: " ",
                                                    body: "24,50 PLN w BOLT.EU/O/1234567890 WARSAW\n")
    private var saved: [OlynRequest.Expense] = []

    private func reader(_ extract: @escaping (String) async throws -> [BankNotificationOperation]) -> BankNotificationReader {
        BankNotificationReader(extract: extract, save: { [unowned self] operation in
            saved.append(operation)
            return OlynExpenseReceipt(id: UUID(), title: operation.title, money: operation.money, accountName: "Test",
                                      categoryName: nil, categoryIcon: "receipt", categoryColor: 0, isIncome: operation.isIncome)
        })
    }

    func testNotificationTextKeepsEveryFilledLine() {
        XCTAssertEqual(mbank, "Nowa operacja kartą\n24,50 PLN w BOLT.EU/O/1234567890 WARSAW")
    }

    func testCardPaymentIsSavedAsExpense() async throws {
        let reply = try await reader { _ in
            [BankNotificationOperation(isOperation: true, amount: "24,50", merchant: "Bolt", isIncome: false)]
        }.record(mbank)
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved.first?.money.decimalValue, Decimal(string: "24.5"))
        XCTAssertEqual(saved.first?.money.currency.code, "PLN")
        XCTAssertEqual(saved.first?.isIncome, false)
        XCTAssertEqual(reply, "Saved 24.5 PLN · Bolt")
    }

    func testCodesAndAdsSaveNothing() async throws {
        let reply = try await reader { _ in
            [BankNotificationOperation(isOperation: false, amount: "", merchant: "", isIncome: false)]
        }.record("Nowa oferta\nKredyt gotówkowy do 50 000 zł. Sprawdź!")
        XCTAssertTrue(saved.isEmpty)
        XCTAssertEqual(reply, "Not a payment. Nothing saved.")
    }

    func testANumberWithoutCurrencyIsNeverSavedEvenIfTheModelCallsItAPayment() async throws {
        let reply = try await reader { _ in
            [BankNotificationOperation(isOperation: true, amount: "482 913", merchant: "", isIncome: false)]
        }.record("Twój numer klienta to 482 913.")
        XCTAssertTrue(saved.isEmpty)
        XCTAssertEqual(reply, "No amount with a currency in this message. Nothing saved.")
    }

    func testConfirmationRequestsAndDeclinesNeverReachTheModel() async throws {
        for text in ["Potwierdź transakcję\nPotwierdź płatność 24,50 PLN w BOLT.EU w aplikacji mBank.",
                     "Transakcja odrzucona\n24,50 PLN w BOLT.EU", "Confirm payment of EUR 12.50 at Lidl"] {
            let reply = try await reader { _ in XCTFail("model must not run"); throw CancellationError() }.record(text)
            XCTAssertEqual(reply, "Not a payment yet. Nothing saved.")
        }
        XCTAssertTrue(saved.isEmpty)
        XCTAssertFalse(BankNotificationReader.isNotYetAPayment(mbank))
    }

    func testAConfirmedPaymentIsNotMistakenForARequestToConfirm() {
        for text in ["Potwierdzenie płatności BLIK: 67,00 PLN, KINO", "Transaction approved: USD 18.20 at BLUE CAFE",
                     "Payment of EUR 12.50 at Lidl confirmed", "We confirm your payment of EUR 20.00 to CORNER CAFE",
                     "This is to confirm your payment of EUR 20.00", "Код операции 1234: оплата 200,00 грн",
                     "EUR 9.90 paid at BOOK HOUSE. If you did not approve this, call us",
                     "Zaplacono 320,00 PLN w STREAMIO. Kolejna rata zostanie pobrana 5 lutego",
                     "Zamowienie anulowane. Zwrot 59,99 PLN od KSIEGARNIA LUNA", "Zwrot 59,99 PLN za anulowane zamowienie",
                     "Blokada 24,50 PLN w KSIEGARNIA LUNA", "Zaplacono 45,00 PLN. Do zaplaty zostalo 100,00 PLN", "Zaplacono z limitu 45,00 PLN w KINO LUNA",
                     "Parking 6,00 PLN, bilet 2,20 PLN: oplacone karta",
                     "Pre-authorisation of EUR 80.00 was released. EUR 75.00 was charged by HOTEL ALPINA"] {
            XCTAssertFalse(BankNotificationReader.isNotYetAPayment(text), text)
        }
        for text in ["Kod SMS 482913 do potwierdzenia płatności 45,99 PLN w ZABKA", "Your one-time code is 482913 for EUR 12.50 at Lidl",
                     "Twój kod BLIK to 482 913", "Подтвердите оплату 24,50 PLN",
                     "Jutro pobierzemy 43,00 PLN za STREAMIO", "Rata 320,00 PLN zostanie pobrana 5 stycznia",
                     "EUR 12.50 will be charged on 5 January", "Rata 320,00 PLN dla LUNA SP. Z O.O. zostanie pobrana 5 stycznia",
                     "Prosimy potwierdzić transakcję 24,50 PLN", "Нужно подтвердить оплату 24,50 PLN",
                     "Щоб підтвердити оплату 240,00 грн, відкрийте застосунок", "Код: 482913. Оплата 24,50 PLN",
                     "Open the app to confirm EUR 12.50", "Transakcja 45,99 PLN w KINO LUNA zostala anulowana",
                     "Pre-authorisation of EUR 80.00 at HOTEL ALPINA was released", "Blokada 80,00 PLN w HOTEL MIRA zostala zwolniona",
                     "Zwolniono blokade 80,00 PLN, HOTEL MIRA", "Блокування 500,00 грн знято",
                     "Invoice 2026/12 for EUR 120.00 is ready. Pay by 10 January", "Маєте борг 540,00 грн, сплатіть до 5 січня",
                     "Od 1 lutego oplata za karte wyniesie 7,00 PLN", "Zmiana limitu wyplat na 1 000,00 PLN zostala zapisana",
                     "New subscription price from February: EUR 12.99 per month",
                     "Masz niezaplacona fakture na 164,20 PLN", "Minimum payment EUR 25.00 is due 15 January",
                     "Prosba o platnosc 45,00 PLN od MARTA LIS czeka na Ciebie", "Win EUR 500.00! Reply YES",
                     "Haslo do platnosci 88,00 PLN: 551203", "Kod do wyplaty 200,00 PLN: 551203",
                     "Zaloguj sie i odbierz zwrot 200,00 PLN", "Kod 551203 potwierdza przelew 60,00 PLN",
                     "Odbierz 50,00 PLN za polecenie konta", "Oszczedz 100,00 PLN na zakupach w RTV LUNA",
                     "Dostaniesz 30,00 PLN zwrotu za pierwsza platnosc telefonem", "Czy to Ty? Platnosc 700,00 PLN w RTV LUNA. Odpisz TAK lub NIE", "Odsetki od lokaty wyniosa 45,00 PLN"] {
            XCTAssertTrue(BankNotificationReader.isNotYetAPayment(text), text)
        }
    }

    func testEveryPaymentInOneMessageIsSavedOnce() async throws {
        let reply = try await reader { _ in
            [BankNotificationOperation(isOperation: true, amount: "12,30", merchant: "Costa", isIncome: false),
             BankNotificationOperation(isOperation: true, amount: "58,90", merchant: "Rossmann", isIncome: false),
             BankNotificationOperation(isOperation: true, amount: "58,90", merchant: "Rossmann", isIncome: false)]
        }.record("Płatność 12,30 PLN w COSTA. Płatność 58,90 PLN w ROSSMANN.")
        XCTAssertEqual(saved.map(\.money.amountMinor), [1230, 5890])
        XCTAssertEqual(reply, "Saved 12.3 PLN · Costa\nSaved 58.9 PLN · Rossmann")
    }

    func testAFailureAfterASavedPaymentNamesTheOneThatIsMissing() async throws {
        var calls = 0
        let reply = try await BankNotificationReader(
            extract: { _ in
                [BankNotificationOperation(isOperation: true, amount: "12,30", merchant: "Costa", isIncome: false),
                 BankNotificationOperation(isOperation: true, amount: "20,00", merchant: "Lidl", isIncome: false)]
            },
            save: { expense in
                calls += 1
                guard calls == 1 else { throw OlynExpenseError.noAccount("EUR") }
                return OlynExpenseReceipt(id: UUID(), title: expense.title, money: expense.money, accountName: "Test",
                                          categoryName: nil, categoryIcon: "receipt", categoryColor: 0, isIncome: false)
            }
        ).record("Płatność 12,30 PLN w COSTA. Płatność 20,00 EUR w LIDL.")
        XCTAssertTrue(reply.hasPrefix("Saved 12.3 PLN · Costa\nNot saved: 20 EUR · Lidl. "), reply)
    }

    private func payment(_ amount: String, _ merchant: String, isIncome: Bool = false) -> BankNotificationOperation {
        BankNotificationOperation(isOperation: true, amount: amount, merchant: merchant, isIncome: isIncome)
    }

    private func savedAmounts(_ text: String, _ operations: [BankNotificationOperation]) async throws -> [String] {
        saved = []
        _ = try await reader { _ in operations }.record(text)
        return saved.map { "\($0.isIncome ? "+" : "")\($0.money.amountMinor) \($0.money.currency.code)" }
    }

    func testAPaymentAndItsConversionAreSavedOnceInTheCurrencyOfTheAccount() async throws {
        let messages = [("Transakcja karta 25,00 USD w BOOK HOUSE. Kwota po przewalutowaniu 98,40 PLN.", "25,00", "98,40"),
                        ("Zaplacono karta 25,00 USD (98,40 PLN) w BOOK HOUSE.", "25,00", "98,40")]
        for (text, first, second) in messages {
            for (home, minor) in [(Currency.pln, 9840), (.usd, 2500), (.eur, 2500)] {
                saved = []
                var bank = reader { [self] _ in [payment(first, "Book House"), payment(second, "Book House")] }
                bank.accountCurrency = { home }
                _ = try await bank.record(text)
                XCTAssertEqual(saved.map(\.money.amountMinor), [minor], "\(text) \(home.code)")
            }
        }
    }

    func testAConversionIsUsedWhenThereIsNoAccountInTheFirstCurrency() async throws {
        var tried: [String] = []
        let reply = try await BankNotificationReader(
            extract: { [self] _ in [payment("10,00", "Corner Cafe")] },
            save: { expense in
                tried.append(expense.money.currency.code)
                guard expense.money.currency == .pln else { throw OlynExpenseError.noAccount("EUR") }
                return OlynExpenseReceipt(id: UUID(), title: expense.title, money: expense.money, accountName: "Test",
                                          categoryName: nil, categoryIcon: "receipt", categoryColor: 0, isIncome: false)
            }
        ).record("Zaplacono karta 10,00 EUR (43,21 PLN) w CORNER CAFE.")
        XCTAssertEqual(tried, ["EUR", "PLN"])
        XCTAssertEqual(reply, "Saved 43.21 PLN · Corner Cafe")
    }

    func testAFeeAndAnotherShopInAnotherCurrencyAreSeparatePayments() async throws {
        let shops = try await savedAmounts("Platnosc 12,30 PLN w CORNER CAFE. Platnosc 20,00 EUR w BOOK HOUSE.",
                                           [payment("12,30", "Corner Cafe"), payment("20,00", "Book House")])
        XCTAssertEqual(shops, ["1230 PLN", "2000 EUR"])
        let fee = try await savedAmounts("Platnosc 25,00 USD w BOOK HOUSE, prowizja 2,00 PLN.",
                                         [payment("25,00", "Book House"), payment("2,00", "Book House")])
        XCTAssertEqual(fee, ["2500 USD", "200 PLN"])
        var home = reader { [self] _ in [payment("40,00", "Hotel Mira"), payment("172,80", ""), payment("3,00", "")] }
        home.accountCurrency = { .pln }
        saved = []
        _ = try await home.record("Platnosc karta 40,00 EUR w HOTEL MIRA. Przeliczono na 172,80 PLN. Prowizja 3,00 PLN.")
        XCTAssertEqual(saved.map(\.money.amountMinor), [17_280, 300])
    }

    func testMoneySentToAPersonIsNotIncomeAndMoneyBackIs() async throws {
        let sent = try await savedAmounts("Zwrot pozyczki 200,00 PLN do ANNA NOWAK zrealizowany.", [payment("200,00", "Anna Nowak", isIncome: true)])
        XCTAssertEqual(sent, ["20000 PLN"])
        let returned = try await savedAmounts("Platnosc BLIK 45,99 PLN w KINO LUNA zostala zwrocona.", [payment("45,99", "Kino Luna")])
        XCTAssertEqual(returned, ["+4599 PLN"])
        let received = try await savedAmounts("Konto osobiste: +2 500,00 PLN od JAN KOWALSKI", [payment("2 500,00", "Jan Kowalski")])
        XCTAssertEqual(received, ["+250000 PLN"])
    }

    func testANoteAboutTheNextChargeDoesNotHideThePayment() async throws {
        var seen = ""
        _ = try await reader { [self] text in
            seen = text
            return [payment("43,00", "Streamio"), payment("45,00", "Streamio")]
        }.record("Zaplacono 43,00 PLN za STREAMIO. 5 lutego pobierzemy 45,00 PLN.")
        XCTAssertEqual(saved.map(\.money.amountMinor), [4300])
        XCTAssertFalse(seen.contains("45,00"))
    }

    func testEveryPaymentIsTriedEvenIfTheFirstCannotBeSaved() async throws {
        let messages = "Platnosc 20,00 EUR w BOOK HOUSE. Platnosc 12,30 PLN w CORNER CAFE."
        let save: (OlynRequest.Expense) async throws -> OlynExpenseReceipt = { expense in
            guard expense.money.currency == .pln else { throw OlynExpenseError.noAccount("EUR") }
            return OlynExpenseReceipt(id: UUID(), title: expense.title, money: expense.money, accountName: "Test",
                                      categoryName: nil, categoryIcon: "receipt", categoryColor: 0, isIncome: false)
        }
        let both = BankNotificationReader(extract: { [self] _ in [payment("20,00", "Book House"), payment("12,30", "Corner Cafe")] }, save: save)
        let reply = try await both.record(messages)
        XCTAssertEqual(reply, "Not saved: 20 EUR · Book House. Add a EUR account to this workspace first.\nSaved 12.3 PLN · Corner Cafe")
        do {
            _ = try await BankNotificationReader(extract: { [self] _ in [payment("20,00", "Book House")] }, save: save).record(messages)
            XCTFail("expected an error")
        } catch is OlynExpenseError {}
    }

    func testEqualPaymentsAreCountedOnlyWhenTheMessageRepeatsThem() async throws {
        let ticket = payment("4,40", "Tramwaje")
        let messages: [(String, [BankNotificationOperation], Int)] = [
            ("Bilet 4,40 PLN w TRAMWAJE. Bilet 4,40 PLN w TRAMWAJE.", [ticket], 2),
            ("Bilet 4,40 PLN w TRAMWAJE. Bilet 4,40 PLN w TRAMWAJE.", [ticket, ticket], 2),
            ("Platnosc 4,40 PLN w TRAMWAJE 8:01. Platnosc 4,40 PLN w TRAMWAJE 8:45.", [ticket, ticket], 2),
            ("Platnosc 4,40 PLN\nTRAMWAJE: platnosc karta 4,40 PLN", [ticket, ticket], 1),
            ("Bilet 4,40 PLN w TRAMWAJE\nBilet 4,40 PLN w TRAMWAJE", [ticket, ticket], 1),
            ("Bilet 4,40 PLN w TRAMWAJE. Z karty pobrano 4,40 PLN.", [ticket, ticket], 1),
        ]
        for (text, operations, count) in messages {
            let amounts = try await savedAmounts(text, operations)
            XCTAssertEqual(amounts, Array(repeating: "440 PLN", count: count), text)
        }
    }

    private func savedWithoutTheModel(_ text: String) async throws -> [String] {
        saved = []
        _ = try await reader { _ in throw BankNotificationReader.Failure.unreadable }.record(text)
        return saved.map { "\($0.isIncome ? "+" : "")\($0.money.amountMinor) \($0.money.currency.code) \($0.title)" }
    }

    func testAClearMessageIsSavedEvenIfTheModelRefusesIt() async throws {
        let messages = [
            ("Pobrano oplate 12,00 PLN za prowadzenie rachunku.", ["1200 PLN Bank"]),
            ("Obciazenie 410,00 PLN, CZYNSZ LIPOWA. Saldo rachunku po operacji: -120,00 PLN", ["41000 PLN CZYNSZ LIPOWA"]),
            ("Withdrawal of GBP 60.00 at ATM MARKET SQUARE. ATM fee GBP 1.75.", ["6000 GBP ATM MARKET SQUARE", "175 GBP Bank"]),
            ("Przelew przychodzacy 85,00 PLN od EWA MAK", ["+8500 PLN EWA MAK"]),
            ("Karta *1190: 19,90 PLN DROGERIA MALWA 30.12.2026 17:22", ["1990 PLN DROGERIA MALWA"]),
        ]
        for (text, expected) in messages {
            let result = try await savedWithoutTheModel(text)
            XCTAssertEqual(result, expected, text)
        }
    }

    func testAnUnclearMessageThatTheModelRefusesSavesNothing() async throws {
        for text in ["Payment of EUR 45.00 at BOOK HOUSE failed.", "Platnosc 24,50 PLN nie powiodla sie.", "Wez kredyt do 50 000,00 PLN!",
                     "Zaplaciles 45,00 PLN, zostalo 500,00 PLN", "Kod rabatowy na 20,00 PLN"] {
            do {
                let result = try await savedWithoutTheModel(text)
                XCTFail("\(text) saved \(result)")
            } catch BankNotificationReader.Failure.unreadable {}
        }
    }

    func testAFeeInItsOwnSentenceIsSavedEvenIfTheModelMissesIt() async throws {
        let withFee = try await savedAmounts("Wyplata 200,00 PLN bankomat LIPOWA 5. Prowizja 5,00 PLN.", [payment("200,00", "Bankomat")])
        XCTAssertEqual(withFee, ["20000 PLN", "500 PLN"])
    }

    func testASecondAmountWithoutAShopOrAPaymentWordIsNotAPayment() async throws {
        let result = try await savedAmounts("Zakup 36,00 PLN KOLEJ LIPA. Na koncie masz 512,30 PLN.", [payment("36,00", "Kolej Lipa"), payment("512,30", "")])
        XCTAssertEqual(result, ["3600 PLN"])
        let both = try await savedAmounts("Zakup 36,00 PLN KOLEJ LIPA. Bilet 4,40 PLN TRAMWAJE.", [payment("36,00", "Kolej Lipa"), payment("4,40", "Tramwaje")])
        XCTAssertEqual(both, ["3600 PLN", "440 PLN"])
    }

    func testAClearPaymentIsSavedEvenIfTheModelTakesTheWrongNumberOrNone() async throws {
        let wrongNumber = try await savedAmounts("Zaakceptowano platnosc karta 1190. Zaplacono 61,30 PLN, OPTYK LIPA.", [payment("1190", "Optyk Lipa")])
        XCTAssertEqual(wrongNumber, ["6130 PLN"])
        let none = try await savedAmounts("Przyszly pieniadze: 420,00 PLN od ZOFIA KOT.", [])
        XCTAssertEqual(none, ["+42000 PLN"])
        let notDone = try await savedAmounts("Platnosc 45,99 PLN w KINO LUNA", [])
        XCTAssertEqual(notDone, [])
    }

    func testAnAmountInAnotherSentenceNeedsItsOwnShopOrPaymentWord() async throws {
        let shop = "Kiosk Luna"
        let onAccount = try await savedAmounts("KIOSK LUNA: GBP 80.00 paid. On your account: GBP 412.00.", [payment("80.00", shop), payment("412.00", shop)])
        XCTAssertEqual(onAccount, ["8000 GBP"])
        let sameSentence = try await savedAmounts("KIOSK LUNA: GBP 80.00 and GBP 12.00 paid", [payment("80.00", shop), payment("12.00", shop)])
        XCTAssertEqual(sameSentence, ["8000 GBP", "1200 GBP"])
        let ownShop = try await savedAmounts("KIOSK LUNA GBP 80.00 paid\nCAFE MALLOW GBP 12.00", [payment("80.00", shop), payment("12.00", "Cafe Mallow")])
        XCTAssertEqual(ownShop, ["8000 GBP", "1200 GBP"])
    }

    func testTheModelIsAskedAgainOnlyWhenTheTextDoesNotSayThatMoneyMoved() async throws {
        let messages: [(String, String, [String], [Int])] = [
            ("Nowa kolekcja w RTV LUNA juz od 100,00 PLN!", "100,00", ["Nowa kolekcja w RTV LUNA juz od 100,00 PLN!"], []),
            ("EUR 3.80 KIOSK MALLOW card 1190", "3.80", ["EUR 3.80 KIOSK MALLOW card 1190"], [380]),
            ("Zaplacono 45,00 PLN w KINO LUNA", "45,00", [], [4500]),
        ]
        for (text, amount, expected, minors) in messages {
            saved = []
            var questions: [String] = []
            var bank = reader { [self] _ in [payment(amount, "Luna")] }
            bank.hasMoneyMoved = { question in
                questions.append(question)
                return !question.hasPrefix("Nowa kolekcja")
            }
            _ = try await bank.record(text)
            XCTAssertEqual(questions, expected, text)
            XCTAssertEqual(saved.map(\.money.amountMinor), minors, text)
        }
    }

    func testAConversionThatTheModelLeavesOutIsStillUsed() async throws {
        var bank = reader { [self] _ in [payment("12,00", "Cafe Berlin")] }
        bank.accountCurrency = { .pln }
        _ = try await bank.record("Zaplacono 12,00 EUR w CAFE BERLIN, po kursie 4,33 to 51,96 PLN.")
        XCTAssertEqual(saved.map(\.money), [Money(amountMinor: 5196, currency: .pln)])
    }

    func testASalaryIsRecognisedByTheMessage() async throws {
        _ = try await savedAmounts("Uznanie rachunku 6 340,00 PLN. Nadawca: LUNA SP Z O O, wynagrodzenie za listopad.",
                                   [payment("6 340,00", "Luna", isIncome: true)])
        XCTAssertEqual(saved.map(\.isSalary), [true])
        _ = try await savedAmounts("Wplyw 300,00 PLN od MARTA LIS", [payment("300,00", "Marta Lis", isIncome: true)])
        XCTAssertEqual(saved.map(\.isSalary), [false])
    }

    func testARefundIsIncomeEvenIfTheModelMissesIt() async throws {
        _ = try await reader { _ in
            [BankNotificationOperation(isOperation: true, amount: "59,99", merchant: "Zalando", isIncome: false)]
        }.record("Zwrot 59,99 PLN na kartę *4321 od ZALANDO.")
        XCTAssertEqual(saved.map(\.isIncome), [true])
    }

    func testUnreadableAmountSavesNothing() async throws {
        _ = try await reader { _ in
            [BankNotificationOperation(isOperation: true, amount: "several", merchant: "Bolt", isIncome: false)]
        }.record(mbank)
        XCTAssertTrue(saved.isEmpty)
    }

    func testAPaymentAlreadySavedRepliesWithoutFailing() async throws {
        let reply = try await BankNotificationReader(
            extract: { _ in [BankNotificationOperation(isOperation: true, amount: "24,50", merchant: "Bolt", isIncome: false)] },
            save: { _ in throw BankCapture.Duplicate() }
        ).record(mbank)
        XCTAssertEqual(reply, "Already saved: 24.5 PLN · Bolt")
    }

    func testEmptyNotificationIsRejected() async {
        do {
            _ = try await reader { _ in XCTFail("model must not run"); throw CancellationError() }.record("")
            XCTFail("expected empty")
        } catch {
            XCTAssertEqual(error as? BankNotificationReader.Failure, .empty)
        }
    }

    func testAppleIntelligenceReadsACardNotification() async throws {
        try LiveAppleModel.require()
        _ = try await reader(BankNotificationReader.onDevice).record(mbank)
        XCTAssertEqual(saved.map(\.money), [Money(amountMinor: 2450, currency: .pln)])
        XCTAssertEqual(saved.first?.isIncome, false)
    }

    func testAppleIntelligenceSavesNothingFromABlikCode() async throws {
        try LiveAppleModel.require()
        let code = "Kod BLIK\nTwój kod BLIK to 482 913. Ważny 2 minuty."
        _ = try await reader(BankNotificationReader.onDevice).record(code)
        XCTAssertTrue(saved.isEmpty)
    }

    func testAppleIntelligenceSavesAnIncomingTransferAsIncome() async throws {
        try LiveAppleModel.require()
        let text = "Nowy przelew przychodzący\nWpływ 2 500,00 PLN od JAN KOWALSKI, tytuł: zwrot"
        _ = try await reader(BankNotificationReader.onDevice).record(text)
        XCTAssertEqual(saved.first?.isIncome, true)
        XCTAssertEqual(saved.first?.money, Money(amountMinor: 250000, currency: .pln))
    }

    func testAppleIntelligenceSavesNothingFromAConfirmationRequest() async throws {
        try LiveAppleModel.require()
        let text = "Potwierdź transakcję\nPotwierdź płatność 24,50 PLN w BOLT.EU w aplikacji mBank."
        _ = try await reader(BankNotificationReader.onDevice).record(text)
        XCTAssertTrue(saved.isEmpty)
    }

    func testBalanceNeverReachesTheModelOrTheLedger() async throws {
        let text = "Płatność BLIK 45,99 PLN w ZABKA\nDostępne 1 204,10 PLN"
        var seen: [String] = []
        let reply = try await reader { input in
            seen.append(input)
            return [BankNotificationOperation(isOperation: true, amount: "1 204,10", merchant: "Zabka", isIncome: false)]
        }.record(text)
        XCTAssertFalse(seen.joined().contains("1 204,10"))
        XCTAssertEqual(saved.map(\.money.amountMinor), [4599])
        XCTAssertEqual(reply, "Saved 45.99 PLN · ZABKA")
    }

    func testPaymentNextToABalanceIsSavedWithoutTheBalance() async throws {
        let text = "Płatność BLIK 45,99 PLN w ZABKA\nDostępne 45,99 PLN"
        _ = try await reader { _ in
            [BankNotificationOperation(isOperation: true, amount: "45,99", merchant: "Zabka", isIncome: false)]
        }.record(text)
        XCTAssertEqual(saved.map { $0.money.decimalValue }, [Decimal(string: "45.99")!])
    }
}

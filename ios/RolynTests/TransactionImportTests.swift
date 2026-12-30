import XCTest
@testable import Rolyn

final class CSVParserTests: XCTestCase {

    func testSimpleRows() {
        let rows = CSVParser.rows(from: "a,b,c\n1,2,3")
        XCTAssertEqual(rows, [["a", "b", "c"], ["1", "2", "3"]])
    }

    func testQuotedFieldWithComma() {
        let rows = CSVParser.rows(from: "a,b\n\"one, two\",3")
        XCTAssertEqual(rows[1], ["one, two", "3"])
    }

    func testEscapedQuotes() {
        let rows = CSVParser.rows(from: "a\n\"say \"\"hi\"\"\"")
        XCTAssertEqual(rows[1], ["say \"hi\""])
    }

    func testNewlineInsideQuotes() {
        let rows = CSVParser.rows(from: "a,b\n\"line1\nline2\",x")
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[1][0], "line1\nline2")
    }

    func testDelimiterDetectionIgnoresOtherDelimitersInsideMultilineField() {
        let csv = "a;b;c\n1;\"line one\ncomma,comma,comma,comma\";3"
        XCTAssertEqual(CSVParser.detectDelimiter(in: csv), ";")
        XCTAssertEqual(CSVParser.rows(from: csv)[1], ["1", "line one\ncomma,comma,comma,comma", "3"])
    }

    func testCRLFAndBlankLines() {
        let rows = CSVParser.rows(from: "a,b\r\n1,2\r\n\r\n3,4\r\n")
        XCTAssertEqual(rows, [["a", "b"], ["1", "2"], ["3", "4"]])
    }

    func testBOMStripped() {
        let dictionaries = CSVParser.dictionaries(from: "\u{FEFF}Date,Amount\n2026-01-01,10")
        XCTAssertEqual(dictionaries.first?["Date"], "2026-01-01",
                       "a BOM must not stick to the first column name")
    }

    func testDetectsSemicolonAndTabDelimiters() {
        XCTAssertEqual(CSVParser.rows(from: "a;b;c\n1;2;3")[1], ["1", "2", "3"])
        XCTAssertEqual(CSVParser.rows(from: "a\tb\n1\t2")[1], ["1", "2"])
        XCTAssertEqual(CSVParser.detectDelimiter(in: "a,b\n1,2"), ",")
    }

    func testDelimiterInsideQuotesIsNotCounted() {
        let rows = CSVParser.rows(from: "\"a;b;c\",d\n1,2")
        XCTAssertEqual(rows[0], ["a;b;c", "d"], "the delimiter is a comma; semicolons are inside a field")
    }

    func testDetectsDelimiterAfterStatementPreamble() {
        let csv = "Provider name\nProfile;\nDate;Amount;Description\n2026-01-01;-10,00;Shop"
        XCTAssertEqual(CSVParser.detectDelimiter(in: csv), ";")
    }

    func testToleratesUnescapedQuoteInsideQuotedStatementField() {
        let csv = "Date;Amount;Description\n2026-01-01;-10,00;\"Supermarket \"Name/City\""
        XCTAssertEqual(
            CSVParser.rows(from: csv)[1],
            ["2026-01-01", "-10,00", "Supermarket \"Name/City"]
        )
    }

    func testToleratesQuotedMerchantNameWithoutEscaping() {
        let csv = "Date;Description;Amount;Balance\n2026-01-15;\"Supermarket \"Example\"\";-12,50;2 000,00;"
        XCTAssertEqual(
            CSVParser.rows(from: csv)[1],
            ["2026-01-15", "Supermarket \"Example\"", "-12,50", "2 000,00", ""]
        )
    }

    func testShortRowGetsEmptyValues() {
        let dictionaries = CSVParser.dictionaries(from: "a,b,c\n1,2")
        XCTAssertEqual(dictionaries[0]["c"], "")
    }
}

final class TransactionImporterTests: XCTestCase {

    private let header = "Date,Type,Amount,Currency,Wallet,Category,Comment,Tags,Author,Destination wallet,Destination amount,Created at"

    private func plan(_ lines: String...) throws -> ImportPlan {
        try TransactionImporter.parse(csv: ([header] + lines).joined(separator: "\n"))
    }

    func testCSVResourceLimitsRejectOversizedCellBeforeBuildingImportPlan() {
        let csv = "Date,Amount,Comment\n2026-01-01,1,123456789"
        XCTAssertThrowsError(try TransactionImporter.parse(
            csv: csv,
            limits: .init(maxCellCharacters: 8)
        )) { error in
            XCTAssertEqual(
                error as? ImportResourceError,
                .limitExceeded("A CSV cell is too long.")
            )
        }


        XCTAssertThrowsError(try TransactionImporter.parse(
            csv: "Date,Amount\n2026-01-01,1",
            limits: .init(maxFileBytes: 8)
        )) { error in
            XCTAssertEqual(
                error as? ImportResourceError,
                .fileTooLarge(kind: "CSV", maximumBytes: 8)
            )
        }
    }

    func testCSVResourceLimitsRejectTooManyRowsAndColumns() {
        XCTAssertThrowsError(try TransactionImporter.parse(
            csv: "Date,Amount\n2026-01-01,1\n2026-01-02,2",
            limits: .init(maxRows: 2)
        )) { error in
            XCTAssertEqual(
                error as? ImportResourceError,
                .limitExceeded("The CSV has too many rows.")
            )
        }

        XCTAssertThrowsError(try TransactionImporter.parse(
            csv: "Date,Amount,Comment\n2026-01-01,1,ok",
            limits: .init(maxColumns: 2)
        )) { error in
            XCTAssertEqual(
                error as? ImportResourceError,
                .limitExceeded("The CSV has too many cells.")
            )
        }
    }

    func testParsesExpenseRow() throws {
        let result = try plan("2026-06-18,expense,18.50,PLN,Primary Account,Zabka,,,fixture-user,,,2026-06-28 16:40")
        XCTAssertEqual(result.rows.count, 1)
        let row = result.rows[0]
        XCTAssertEqual(row.kind, .expense)
        XCTAssertEqual(row.money.amountMinor, 1_850)
        XCTAssertEqual(row.money.currency.code, "PLN")
        XCTAssertEqual(row.walletName, "Primary Account")
        XCTAssertEqual(row.categoryName, "Zabka")
    }

    func testParsesIncomeWithIntegerAmount() throws {
        let result = try plan("2026-06-18,income,5000,PLN,Primary Account,Salary,,,fixture-user,,,2026-06-28 16:40")
        XCTAssertEqual(result.rows[0].kind, .income)
        XCTAssertEqual(result.rows[0].money.amountMinor, 500_000)
    }

    func testGroupedAmountUsesRowCurrencyExponent() throws {
        let usd = try plan("2026-06-18,income,\"1,234\",USD,Cash,Salary,,,,,,")
        XCTAssertEqual(usd.rows[0].money.amountMinor, 123_400)

        let jpy = try plan("2026-06-18,income,\"1,234\",JPY,Cash,Salary,,,,,,")
        XCTAssertEqual(jpy.rows[0].money.amountMinor, 1_234)
    }

    func testOutOfRangeAmountIsReportedInsteadOfBecomingIntMin() throws {
        let result = try plan("2026-06-18,income,92233720368547758.08,PLN,Cash,Salary,,,,,,")
        XCTAssertTrue(result.rows.isEmpty)
        XCTAssertEqual(result.problems.count, 1)
    }

    func testNegativeAdjustmentBecomesExpense() throws {
        let result = try plan("2026-07-19,adjustment,-800,PLN,Zloty cash,,,,fixture-user,,,2026-07-19 18:16")
        XCTAssertEqual(result.rows[0].kind, .expense, "a negative adjustment is an expense")
        XCTAssertEqual(result.rows[0].money.amountMinor, 80_000, "the amount is stored unsigned")
    }

    func testPositiveAdjustmentBecomesIncome() throws {
        let result = try plan("2026-07-19,adjustment,500,PLN,Cash,,,,fixture-user,,,2026-07-19 18:16")
        XCTAssertEqual(result.rows[0].kind, .income)
    }

    func testEmptyCategoryUsesMerchantSuggestion() throws {
        let result = try plan("2026-07-18,expense,42,PLN,Primary Account,,Pizza,,fixture-user,,,2026-07-18 12:06")
        XCTAssertEqual(result.rows[0].categoryName, "Pizza")
        XCTAssertEqual(result.rows[0].suggestedCategoryParentName, "Food & Drinks")
        XCTAssertEqual(result.rows[0].comment, "Pizza")
        XCTAssertEqual(result.newCategories, [], "merchant suggestions map onto the seeded categories")
    }

    func testRecognizesCommonPolishMerchantsAndParents() {
        let cases: [(String, String, String)] = [
            ("MCDONALDS 100 /WARSZAWA", "McDonald’s", "Food & Drinks"),
            ("JMP S.A. BIEDRONKA 123", "Biedronka", "Food & Drinks"),
            ("UBR* PENDING.UBER.COM", "Uber", "Transport"),
            ("MPK KRAKOW MKK", "MPK Kraków", "Transport"),
            ("Bershka.com /M", "Bershka", "Fashion"),
            ("jakdojade.pl /Poznan", "Jakdojade", "Transport"),
            ("Supercell /Helsinki", "Supercell", "Subscriptions"),
            ("Ziko Apteka 100 /WARSZAWA", "Ziko Apteka", "Health & Wellness"),
            ("POLENERGIA DYSTRYBUCJA", "Polenergia", "Home"),
            ("STARBUCKS 123 /DUBLIN", "Starbucks", "Food & Drinks"),
            ("ACTION A001 /WARSZAWA", "Action", "Home"),
        ]
        for (description, merchant, parent) in cases {
            let suggestion = MerchantCategorizer.suggestion(for: description, kind: .expense)
            XCTAssertEqual(suggestion?.merchantName, merchant)
            XCTAssertEqual(suggestion?.parentName, parent)
        }
        XCTAssertNil(MerchantCategorizer.suggestion(
            for: "PRZELEW UNKNOWN RECIPIENT", kind: .expense
        ))
    }

    func testCreatesMerchantForUnknownLocalCardBusiness() {
        let suggestion = MerchantCategorizer.suggestion(
            for: "Foto-Example       /WARSZAWA   DATA TRANSAKCJI: 2026-05-01",
            operationDescription: "ZAKUP PRZY UŻYCIU KARTY",
            kind: .expense
        )

        XCTAssertEqual(suggestion?.merchantName, "Foto-Example")
        XCTAssertEqual(suggestion?.parentName, "Uncategorized")
    }

    func testRemovesMaskedTerminalIDFromUnknownCardMerchant() {
        let suggestion = MerchantCategorizer.suggestion(
            for: "Some Company**0000* /WARSZAWA",
            operationDescription: "ZAKUP PRZY UŻYCIU KARTY",
            kind: .expense
        )

        XCTAssertEqual(suggestion?.merchantName, "Some Company")
        XCTAssertEqual(suggestion?.parentName, "Uncategorized")
    }

    func testDoesNotCreateMerchantFromUnknownTransferTitle() {
        XCTAssertNil(MerchantCategorizer.suggestion(
            for: "PRZELEW UNKNOWN RECIPIENT",
            operationDescription: "PRZELEW ZEWNĘTRZNY WYCHODZĄCY",
            kind: .expense
        ))
    }

    func testCommentPreserved() throws {
        let result = try plan("2026-07-15,expense,30.00,PLN,Primary Account,Glovo,Food Delivery,,fixture-user,,,2026-07-15 12:01")
        XCTAssertEqual(result.rows[0].comment, "Food Delivery")
    }

    func testTransferUsesDestinationWallet() throws {
        let result = try plan("2026-07-01,transfer,100,PLN,Primary Account,,,,fixture-user,Cash,100,2026-07-01 10:00")
        XCTAssertEqual(result.rows[0].destinationWalletName, "Cash")
        guard case .transfer = result.rows[0].kind else {
            return XCTFail("expected a transfer")
        }
    }

    func testCollectsUniqueWalletsAndCategories() throws {
        let result = try plan(
            "2026-06-18,expense,10,PLN,Primary Account,Zabka,,,fixture-user,,,2026-06-28 16:40",
            "2026-06-19,expense,20,PLN,Primary Account,Zabka,,,fixture-user,,,2026-06-28 16:41",
            "2026-07-15,income,9400,PLN,Zloty cash,Salary,,,fixture-user,,,2026-07-15 13:23"
        )
        XCTAssertEqual(result.newWallets, ["Primary Account", "Zloty cash"])
        XCTAssertEqual(result.newCategories, ["Zabka", "Salary"])
        XCTAssertEqual(result.currencies, ["PLN"])
    }

    func testImportKeyStableAndUnique() throws {
        let line = "2026-06-18,expense,18.50,PLN,Primary Account,Zabka,,,fixture-user,,,2026-06-28 16:40"
        let first = try plan(line).rows[0].importKey
        let second = try plan(line).rows[0].importKey
        XCTAssertEqual(first, second, "the same file — the same key")

        let other = try plan("2026-06-18,expense,18.60,PLN,Primary Account,Zabka,,,fixture-user,,,2026-06-28 16:40")
        XCTAssertNotEqual(first, other.rows[0].importKey)
    }

    func testImportKeyDoesNotChangeWithSelectedFallbackAccount() throws {
        let csv = "Date;Amount;Description\n2026-06-18;-18,50;Shop"
        let primary = try TransactionImporter.parse(
            csv: csv,
            defaults: ImportDefaults(walletName: "Primary Account", currency: .pln)
        ).rows[0]
        let cash = try TransactionImporter.parse(
            csv: csv,
            defaults: ImportDefaults(walletName: "Cash", currency: .pln)
        ).rows[0]

        XCTAssertTrue(primary.deduplicationIgnoresWallet)
        XCTAssertEqual(primary.importKey, cash.importKey)

        let legacyKey = "2026-06-18||-18,50|Primary Account||Shop|"
        XCTAssertEqual(
            TransactionImporter.normalizedImportKey(legacyKey, ignoringWallet: true),
            primary.importKey
        )
    }

    func testBadRowsGoToProblemsWithoutBreakingImport() throws {
        let result = try plan(
            "2026-06-18,expense,18.50,PLN,Primary Account,Zabka,,,fixture-user,,,2026-06-28 16:40",
            "not-a-date,expense,10,PLN,Primary Account,,,,fixture-user,,,",
            "2026-06-20,expense,abc,PLN,Primary Account,,,,fixture-user,,,",
            "2026-06-21,teleport,10,PLN,Primary Account,,,,fixture-user,,,",
            "2026-06-22,expense,10,PLN,,,,,fixture-user,,,"
        )
        XCTAssertEqual(result.rows.count, 1, "a valid row is imported")
        XCTAssertEqual(result.problems.count, 4)
        XCTAssertEqual(result.problems[0].line, 3, "numbering accounts for the header row")
    }

    func testEmptyFileThrows() {
        XCTAssertThrowsError(try TransactionImporter.parse(csv: ""))
    }

    func testMissingColumnsThrows() {
        XCTAssertThrowsError(try TransactionImporter.parse(csv: "Wallet,Category\nPrimary Account,Food")) { error in
            guard case TransactionImporter.ImportError.missingColumns(let columns) = error else {
                return XCTFail("expected missingColumns, got \(error)")
            }
            XCTAssertEqual(columns, ["Date", "Amount"])
        }
    }

    private let defaults = ImportDefaults(walletName: "Cash", currency: .pln)

    func testDateAndAmountAreEnough() throws {
        let result = try TransactionImporter.parse(
            csv: "Date,Amount\n2026-01-05,-42.50",
            defaults: defaults
        )
        XCTAssertEqual(result.rows.count, 1)
        XCTAssertEqual(result.rows[0].kind, .expense, "type is not given — the amount's sign decides")
        XCTAssertEqual(result.rows[0].money.amountMinor, 4_250)
        XCTAssertEqual(result.rows[0].walletName, "Cash", "the default account")
        XCTAssertEqual(result.rows[0].money.currency.code, "PLN")
    }

    func testPositiveAmountWithoutTypeIsIncome() throws {
        let result = try TransactionImporter.parse(
            csv: "Date,Amount\n2026-01-05,900",
            defaults: defaults
        )
        XCTAssertEqual(result.rows[0].kind, .income)
    }

    func testSemicolonSeparatedStatementExport() throws {
        let csv = """
        Operation date;Amount;Currency;Description;Account
        05.01.2026;-42,50;PLN;Corner Shop;Primary Account
        """
        let result = try TransactionImporter.parse(csv: csv, defaults: defaults)
        XCTAssertEqual(result.rows.count, 1)
        let row = result.rows[0]
        XCTAssertEqual(row.money.amountMinor, 4_250)
        XCTAssertEqual(row.kind, .expense)
        XCTAssertEqual(row.comment, "Corner Shop")
        XCTAssertEqual(row.walletName, "Primary Account")
    }

    func testTabSeparatedWithDebitCreditColumns() throws {
        let csv = "Date\tDescription\tWithdrawal\tDeposit\n2026-02-03\tSalary\t\t9400.00"
        let result = try TransactionImporter.parse(csv: csv, defaults: defaults)
        XCTAssertEqual(result.rows[0].kind, .income)
        XCTAssertEqual(result.rows[0].money.amountMinor, 940_000)
        XCTAssertEqual(result.rows[0].comment, "Salary")
    }

    func testDebitColumnBecomesExpense() throws {
        let csv = "Date;Debit;Credit\n2026-02-04;120,00;"
        let result = try TransactionImporter.parse(csv: csv, defaults: defaults)
        XCTAssertEqual(result.rows[0].kind, .expense)
        XCTAssertEqual(result.rows[0].money.amountMinor, 12_000)
    }

    func testHeaderAliasesIgnoreCaseAndPunctuation() throws {
        let csv = "Transaction Date,Payee,AMOUNT,Ccy,Account Name\n2026-03-01,Lidl,-19.99,EUR,Bank"
        let result = try TransactionImporter.parse(csv: csv, defaults: defaults)
        let row = result.rows[0]
        XCTAssertEqual(row.comment, "Lidl")
        XCTAssertEqual(row.money.currency.code, "EUR")
        XCTAssertEqual(row.walletName, "Bank")
    }

    func testRussianAndPolishBankHeaders() throws {
        for csv in [
            "Дата операции;Сумма;Валюта;Счёт;Комментарий\n18.06.2026;-12,34;PLN;Банк;Кофе\n",
            "Data operacji;Kwota;Waluta;Konto;Opis\n18.06.2026;-12,34;PLN;Банк;Кофе\n",
        ] {
            let plan = try TransactionImporter.parse(csv: csv)
            XCTAssertTrue(plan.problems.isEmpty, "\(plan.problems)")
            XCTAssertEqual(plan.rows.first?.money.amountMinor, 1234)
            XCTAssertEqual(plan.rows.first?.walletName, "Банк")
            XCTAssertEqual(plan.rows.first?.comment, "Кофе")
        }
    }

    func testTrailingTransactionWithBadDateIsReported() throws {
        let plan = try TransactionImporter.parse(csv: "Date,Amount\n2026-06-18,-12.34\ninvalid,-56.78\n")
        XCTAssertEqual(plan.rows.count, 1)
        XCTAssertEqual(plan.problems.count, 1)
        XCTAssertEqual(plan.problems.first?.line, 3)
    }

    func testStatementWithPreambleAndFooter() throws {
        let csv = """
        Provider statement;

        #Currency;
        PLN;

        #Opening balance;1 010,00 PLN;

        #Posting date;#Operation date;#Operation description;#Title;#Amount;#Balance after operation;
        2026-04-01;2026-03-31;CARD PAYMENT;\"Supermarket \"Name/City\";-10,00;1 000,00;
        2026-04-02;2026-04-02;CARD REFUND;Refund;50,00;1 050,00;

        ;;;;;#Closing balance;1 050,00 PLN;
        Legal footer
        """

        let result = try TransactionImporter.parse(
            csv: csv,
            defaults: ImportDefaults(
                walletName: "Primary Account",
                currency: Currency(code: "EUR", minorUnitExponent: 2)
            )
        )

        XCTAssertEqual(result.rows.count, 2)
        XCTAssertTrue(result.problems.isEmpty)
        XCTAssertEqual(result.rows[0].kind, .expense)
        XCTAssertEqual(result.rows[0].money.amountMinor, 1_000)
        XCTAssertEqual(result.rows[0].money.currency.code, "PLN")
        XCTAssertEqual(result.rows[0].comment, "Supermarket \"Name/City")
        XCTAssertEqual(result.rows[0].categoryName, "Supermarket Name")
        XCTAssertEqual(result.rows[0].suggestedCategoryParentName, "Uncategorized")
        XCTAssertEqual(result.rows[1].kind, .income)
        XCTAssertEqual(result.rows[1].money.amountMinor, 5_000)
        XCTAssertEqual(result.statementBalances?.opening.amountMinor, 101_000)
        XCTAssertEqual(result.statementBalances?.closing.amountMinor, 105_000)
        XCTAssertTrue(result.statementBalances?.matches(rows: result.rows) == true)
    }

    func testIgnoresStatementBalancesWhenTheyDoNotMatchOperations() throws {
        let csv = """
        #Currency;
        PLN;
        #Opening balance;1 000,00 PLN;
        #Posting date;#Amount;
        2026-04-01;-100,00;
        ;;#Closing balance;999,00 PLN;
        """

        let result = try TransactionImporter.parse(csv: csv, defaults: defaults)
        XCTAssertNil(result.statementBalances)
    }

    func testDecodesNonUTF8CSV() throws {
        let source = """
        #Currency;
        EUR;
        #Opening balance;100,00 EUR;
        Operation date;Amount;Description
        01.04.2026;-12,50;Café René
        ;;#Closing balance;87,50 EUR;
        """
        let data = try XCTUnwrap(source.data(using: .windowsCP1252))
        let decoded = try CSVTextDecoder.decode(data)
        XCTAssertEqual(decoded, source)

        let result = try TransactionImporter.parse(csv: decoded, defaults: defaults)
        XCTAssertEqual(result.rows.first?.comment, "Café René")
        XCTAssertEqual(result.statementBalances?.opening.amountMinor, 10_000)
        XCTAssertEqual(result.statementBalances?.closing.amountMinor, 8_750)
    }

    func testDecimalFormats() {
        XCTAssertEqual(TransactionImporter.parseDecimal("1234.56"), Decimal(string: "1234.56"))
        XCTAssertEqual(TransactionImporter.parseDecimal("1234,56"), Decimal(string: "1234.56"))
        XCTAssertEqual(TransactionImporter.parseDecimal("1 234,56"), Decimal(string: "1234.56"))
        XCTAssertEqual(TransactionImporter.parseDecimal("1.234,56"), Decimal(string: "1234.56"))
        XCTAssertEqual(TransactionImporter.parseDecimal("1,234.56"), Decimal(string: "1234.56"))
        XCTAssertEqual(TransactionImporter.parseDecimal("-800"), Decimal(-800))
        XCTAssertEqual(TransactionImporter.parseDecimal("70"), Decimal(70))
        XCTAssertNil(TransactionImporter.parseDecimal(""))
        XCTAssertNil(TransactionImporter.parseDecimal("abc"))
    }

    func testDateFormats() {
        XCTAssertNotNil(TransactionImporter.parseDate("2026-06-18"))
        XCTAssertNotNil(TransactionImporter.parseDate("2026-06-18 16:40"))
        XCTAssertNotNil(TransactionImporter.parseDate("18.06.2026"))
        XCTAssertNotNil(TransactionImporter.parseDate("06/18/2026"))
        XCTAssertNotNil(TransactionImporter.parseDate("18/06/2026"))
        XCTAssertNil(TransactionImporter.parseDate("05/06/2026"), "ambiguous slash date must require review")
        XCTAssertNil(TransactionImporter.parseDate("nonsense"))
        XCTAssertNil(TransactionImporter.parseDate(""))
        XCTAssertNotNil(TransactionImporter.parseDate("2026-06-18T16:40:00"))
        XCTAssertNotNil(TransactionImporter.parseDate("18.06.2026 16:40:05"))
        XCTAssertNotNil(TransactionImporter.parseDate("2026/06/18"))
        XCTAssertNotNil(TransactionImporter.parseDate("18 Jun 2026"))
        XCTAssertNotNil(TransactionImporter.parseDate("Jun 18, 2026"))
    }

    func testAmbiguousDatesFollowTheFilesOwnOrder() throws {
        let csv = "Date,Amount\n25/03/2026,-10\n05/03/2026,-20\n"
        let result = try TransactionImporter.parse(
            csv: csv, defaults: ImportDefaults(dayFirstWhenAmbiguous: false)
        )
        XCTAssertTrue(result.problems.isEmpty)
        let calendar = Calendar.current
        XCTAssertEqual(result.rows.map { calendar.component(.month, from: $0.date) }, [3, 3],
                       "25/03 shows the file is day-first, so 05/03 is 5 March, not 3 May")

        let monthFirst = try TransactionImporter.parse(
            csv: "Date,Amount\n03/25/2026,-10\n05/03/2026,-20\n",
            defaults: ImportDefaults(dayFirstWhenAmbiguous: true)
        )
        XCTAssertEqual(monthFirst.rows.map { calendar.component(.month, from: $0.date) }, [3, 5])

        let deviceOrder = try TransactionImporter.parse(
            csv: "Date,Amount\n05/03/2026,-20\n",
            defaults: ImportDefaults(dayFirstWhenAmbiguous: true)
        )
        XCTAssertEqual(deviceOrder.rows.map { calendar.component(.month, from: $0.date) }, [3],
                       "with nothing in the file to go on, the device's order decides")
    }

    func testIdenticalRowsInOneFileStayTwoOperations() throws {
        let result = try TransactionImporter.parse(
            csv: "Date,Amount,Comment\n2026-06-18,-4.50,Coffee\n2026-06-18,-4.50,Coffee\n"
        )
        XCTAssertEqual(result.rows.count, 2)
        XCTAssertNotEqual(result.rows[0].importKey, result.rows[1].importKey)
    }

    func testBankTypeColumnLetsTheSignDecide() throws {
        let result = try TransactionImporter.parse(csv: """
        Type,Started Date,Description,Amount,Currency
        CARD_PAYMENT,2026-06-18 10:00:00,Lidl,-12.40,EUR
        TOPUP,2026-06-19 09:00:00,Top up,100.00,EUR
        CARD_PAYMENT,2026-06-20 12:30:00,Uber,-8.10,EUR
        """)
        XCTAssertTrue(result.problems.isEmpty, "\(result.problems)")
        XCTAssertEqual(result.rows.map(\.kind), [.expense, .income, .expense])
        XCTAssertEqual(result.rows.first?.money.currency.code, "EUR")
    }

    func testCurrencySymbolsAndAccountingNegatives() throws {
        let result = try TransactionImporter.parse(csv: """
        Date,Amount,Currency,Comment
        2026-06-18,(12.50),€,Parentheses
        2026-06-19,−3.00,zł,Unicode minus
        2026-06-20,7.25-,$,Trailing minus
        2026-06-21,-1.00,dollars,Unknown
        """)
        XCTAssertEqual(result.rows.map(\.kind), [.expense, .expense, .expense])
        XCTAssertEqual(result.rows.map(\.money.currency.code), ["EUR", "PLN", "USD"])
        XCTAssertEqual(result.rows.map(\.money.amountMinor), [1_250, 300, 725])
        XCTAssertEqual(result.problems.map(\.reason), ["Unrecognized currency “dollars”"])
    }

    func testTransferWithoutDestinationIsReported() throws {
        let result = try plan("2026-07-01,transfer,100,PLN,Primary Account,,,,fixture-user,,,2026-07-01 10:00")
        XCTAssertTrue(result.rows.isEmpty)
        XCTAssertEqual(result.problems.map(\.reason), ["Transfer without a destination account"])
    }
}

final class TransactionExporterTests: XCTestCase {

    func testUserControlledTextIsNeutralizedAgainstSpreadsheetFormulas() {
        let accountId = UUID()
        let categoryId = UUID()
        let transaction = Transaction(
            id: UUID(),
            money: Money(amountMinor: 100, currency: .usd),
            kind: .expense,
            date: Date(timeIntervalSince1970: 1_700_000_000),
            accountId: accountId,
            categoryId: categoryId,
            comment: " =HYPERLINK(\"https://example.invalid\")",
            needsReview: false,
            recurringRuleId: nil
        )
        let export = TransactionExporter.makeCSV(
            transactions: [transaction],
            accounts: [Account(
                id: accountId, name: "+cmd", iconAsset: "creditcard.fill",
                currency: .usd, initialBalance: .zero(.usd), sortOrder: 0
            )],
            categories: [Category(
                id: categoryId, name: "@SUM(A1)", icon: "tag.fill", colorHex: 0
            )]
        )

        XCTAssertTrue(export.csv.contains("'+cmd"))
        XCTAssertTrue(export.csv.contains("'@SUM(A1)"))
        XCTAssertTrue(export.csv.contains("' =HYPERLINK"))
    }

    func testExportRoundTripsIDsTransfersReviewStateAndCSVCharacters() throws {
        let cashId = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        let bankId = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
        let categoryId = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!
        let expenseId = UUID(uuidString: "44444444-4444-4444-4444-444444444444")!
        let transferId = UUID(uuidString: "55555555-5555-5555-5555-555555555555")!
        let accounts = [
            Account(
                id: cashId, name: "Cash", iconAsset: "banknote.fill",
                currency: .pln, initialBalance: .zero(.pln), sortOrder: 0
            ),
            Account(
                id: bankId, name: "Bank, main", iconAsset: "creditcard.fill",
                currency: .pln, initialBalance: .zero(.pln), sortOrder: 1
            ),
        ]
        let categories = [
            Category(
                id: categoryId, name: "Coffee", icon: "cup.and.saucer.fill",
                colorHex: 0x123456
            )
        ]
        let transactions = [
            Transaction(
                id: expenseId,
                money: Money(amountMinor: 1_299, currency: .pln),
                kind: .expense,
                date: Date(timeIntervalSince1970: 1_700_000_000),
                accountId: bankId,
                categoryId: categoryId,
                comment: "Large, \"oat\"\ncoffee",
                needsReview: true,
                recurringRuleId: nil
            ),
            Transaction(
                id: transferId,
                money: Money(amountMinor: 2_500, currency: .pln),
                kind: .transfer(toAccountId: cashId),
                date: Date(timeIntervalSince1970: 1_700_000_100),
                accountId: bankId,
                categoryId: nil,
                comment: "ATM",
                needsReview: false,
                recurringRuleId: nil
            ),
        ]

        let export = TransactionExporter.makeCSV(
            transactions: transactions,
            accounts: accounts,
            categories: categories
        )
        XCTAssertEqual(export.operationCount, 2)
        XCTAssertTrue(export.csv.hasPrefix("\u{FEFF}Rolyn ID"))

        let plan = try TransactionImporter.parse(csv: export.csv)
        XCTAssertEqual(plan.rows.count, 2)

        let expense = try XCTUnwrap(plan.rows.first { $0.sourceId == expenseId })
        XCTAssertEqual(expense.money.amountMinor, 1_299)
        XCTAssertEqual(expense.walletName, "Bank, main")
        XCTAssertEqual(expense.categoryName, "Coffee")
        XCTAssertEqual(expense.comment, "Large, \"oat\"\ncoffee")
        XCTAssertTrue(expense.needsReview)

        let transfer = try XCTUnwrap(plan.rows.first { $0.sourceId == transferId })
        XCTAssertEqual(transfer.destinationWalletName, "Cash")
        guard case .transfer = transfer.kind else { return XCTFail("Expected transfer") }
    }
}

final class XLSXTransactionImporterTests: XCTestCase {
    private let numericDate1900Base64 = "UEsDBBQAAAAIABmGFV287IFEfQAAAJcAAAAPAAAAeGwvd29ya2Jvb2sueG1sRYxBDsIgEAC/QvZulzbGqAF68+xBH4BlLU0LS4Coz5eL8TiZyajxEzbxolwWjhr6ToKgOLFb4qzhfrvsjjAa9ea8PphX0epYNPha0xmxTJ6CLR0nis08OQdbG+YZS8pkXfFENWw4SHnAYJcI/9c1C2cr9Se51yABjcKfMl9QSwMEFAAAAAgAGYYVXdiPGcSkAAAA2QAAAA0AAAB4bC9zdHlsZXMueG1sXY5LC8IwEIT/Sti7TVpERJr2VvDiRQWvsd0+IC+yqbT/3lQEwdvsN7O7U9aL0eyFgSZnJeSZAIa2dd1kBwn3W7M7Ql2VFFeN1xExspS3JGGM0Z84p3ZEoyhzHm1yeheMimkMAycfUHW0LRnNCyEO3KjJQlW2qPWjJ9a62UYJRUJLz+xsGhPPnQQB/I/ke2DKe71eZvPE0HzeJLwF+fdcUr+a1RtQSwMEFAAAAAgAGYYVXWg7zUMhAQAARAMAABgAAAB4bC93b3Jrc2hlZXRzL3NoZWV0MS54bWx1k1FvgyAUhf+K4X1eZU2zLEjT6dzL3tpmz0SZkgkYQNv++1G3mG6BN7icc0/uB5DdRQ7JzI0VWhUoTzOUcNXoVqiuQKdj/fCEdpSctfmyPecu8XJlC9Q7Nz4D2KbnktlUj1z5k09tJHN+azqwo+GsXUxyAJxlW5BMKETJUquYY5QYfU6Mj/XV5rbY5yhxBRJqEIofnPF1YSlx1Ms5AUcJ3PbQ/OpfYvrjdQzpy5h+L/WkXMBRxRzlZIwndQ14XmOeDzYMPJRSR1P83J02oZS3qEdLyf8PAx71yhuvvDFK7A//mW62eZYRmO/54kgGv/gbt0HEeGmW4/Rx87dZFWt2OlQhijF5yWwfYhjT11q3IX4x/fukmj5ED+5eLqxfgn4DUEsBAhQDFAAAAAgAGYYVXbzsgUR9AAAAlwAAAA8AAAAAAAAAAAAAAIABAAAAAHhsL3dvcmtib29rLnhtbFBLAQIUAxQAAAAIABmGFV3YjxnEpAAAANkAAAANAAAAAAAAAAAAAACAAaoAAAB4bC9zdHlsZXMueG1sUEsBAhQDFAAAAAgAGYYVXWg7zUMhAQAARAMAABgAAAAAAAAAAAAAAIABeQEAAHhsL3dvcmtzaGVldHMvc2hlZXQxLnhtbFBLBQYAAAAAAwADAL4AAADQAgAAAAA="
    private let numericDate1904Base64 = "UEsDBBQAAAAIABmGFV1UN3r9fgAAAJcAAAAPAAAAeGwvd29ya2Jvb2sueG1sRY1BDsIgEEWvQmZvhzbGqKF059qFHgDLWEgLQ4Cox5eNcfnyXv5X0yds4kW5eI4j9J0EQXFm6+Mywv122R1h0urNeX0wr6LVsYzgak1nxDI7CqZ0nCg28+QcTG2YFywpk7HFEdWw4SDlAYPxEf5b1yysqdSf5L4dA2qFP6W/UEsDBBQAAAAIABmGFV3YjxnEpAAAANkAAAANAAAAeGwvc3R5bGVzLnhtbF2OSwvCMBCE/0rYu01aRESa9lbw4kUFr7HdPiAvsqm0/95UBMHb7Dezu1PWi9HshYEmZyXkmQCGtnXdZAcJ91uzO0JdlRRXjdcRMbKUtyRhjNGfOKd2RKMocx5tcnoXjIppDAMnH1B1tC0ZzQshDtyoyUJVtqj1oyfWutlGCUVCS8/sbBoTz50EAfyP5Htgynu9XmbzxNB83iS8Bfn3XFK/mtUbUEsDBBQAAAAIABmGFV3+tUOLIQEAAEQDAAAYAAAAeGwvd29ya3NoZWV0cy9zaGVldDEueG1sdZNRb4MgFIX/CuF9otQ0zYI0nc697K1t9kyUKZmAAbTtvx91i+kWeIPLOffkfgDZX+UAZm6s0KqAWZJCwFWjW6G6Ap5P9dMO7im5aPNle84d8HJlC9g7Nz4jZJueS2YTPXLlTz61kcz5remQHQ1n7WKSA8JpukWSCQUpWWoVc4wSoy/A+Fhfbe6LQwaBK6BQg1D86IyvC0uJo17OCXKUoPseNb/6l5j+dBtD+jKmP0g9KRdwVDFHORnjSd0CnteY54MNAw+l1NEUP3enTSjlLerRUvL/wyCPeuWNV94YAvvDf6Z5vt3sCJof+eJIBr/6G7dBxHhpluFkk/9tVsWanY9ViGJMXjLbhxjG9LXWbYhfTP8+qaYP0UMPLxetX4J+A1BLAQIUAxQAAAAIABmGFV1UN3r9fgAAAJcAAAAPAAAAAAAAAAAAAACAAQAAAAB4bC93b3JrYm9vay54bWxQSwECFAMUAAAACAAZhhVd2I8ZxKQAAADZAAAADQAAAAAAAAAAAAAAgAGrAAAAeGwvc3R5bGVzLnhtbFBLAQIUAxQAAAAIABmGFV3+tUOLIQEAAEQDAAAYAAAAAAAAAAAAAACAAXoBAAB4bC93b3Jrc2hlZXRzL3NoZWV0MS54bWxQSwUGAAAAAAMAAwC+AAAA0QIAAAAA"

    private func fixtureURL(base64: String) throws -> URL {
        let data = try XCTUnwrap(Data(base64Encoded: base64))
        return try fixtureURL(data: data)
    }

    private func fixtureURL(data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Rolyn-xlsx-\(UUID().uuidString).xlsx")
        try data.write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func replacingUInt32(
        in source: Data, signature: [UInt8], fieldOffset: Int, with value: UInt32
    ) throws -> Data {
        var data = source
        let range = try XCTUnwrap(data.range(of: Data(signature)))
        let offset = range.lowerBound + fieldOffset
        let bytes: [UInt8] = [
            UInt8(truncatingIfNeeded: value),
            UInt8(truncatingIfNeeded: value >> 8),
            UInt8(truncatingIfNeeded: value >> 16),
            UInt8(truncatingIfNeeded: value >> 24),
        ]
        data.replaceSubrange(offset..<(offset + 4), with: bytes)
        return data
    }

    private func replacingUInt16(
        in source: Data, signature: [UInt8], fieldOffset: Int, with value: UInt16
    ) throws -> Data {
        var data = source
        let range = try XCTUnwrap(data.range(of: Data(signature)))
        let offset = range.lowerBound + fieldOffset
        data.replaceSubrange(offset..<(offset + 2), with: [
            UInt8(truncatingIfNeeded: value),
            UInt8(truncatingIfNeeded: value >> 8),
        ])
        return data
    }

    func testInvalidXLSXReturnsReadableError() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("invalid-\(UUID().uuidString).xlsx")
        try Data("not a workbook".utf8).write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }

        XCTAssertThrowsError(try XLSXTransactionImporter.parse(at: url))
    }

    func testNumericDateCellUsesStyleAnd1900DateSystem() throws {
        let plan = try XLSXTransactionImporter.parse(at: fixtureURL(base64: numericDate1900Base64))
        let components = Calendar(identifier: .gregorian).dateComponents(
            [.year, .month, .day], from: try XCTUnwrap(plan.rows.first?.date)
        )
        XCTAssertEqual(components.year, 2026)
        XCTAssertEqual(components.month, 3)
        XCTAssertEqual(components.day, 19)
    }

    func testNumericDateCellUsesWorkbook1904DateSystem() throws {
        let plan = try XLSXTransactionImporter.parse(at: fixtureURL(base64: numericDate1904Base64))
        let components = Calendar(identifier: .gregorian).dateComponents(
            [.year, .month, .day], from: try XCTUnwrap(plan.rows.first?.date)
        )
        XCTAssertEqual(components.year, 2026)
        XCTAssertEqual(components.month, 3)
        XCTAssertEqual(components.day, 19)
    }

    func testRejectsHugeDeclaredZIPEntryBeforeAllocation() throws {
        let original = try XCTUnwrap(Data(base64Encoded: numericDate1900Base64))
        let hostile = try replacingUInt32(
            in: original,
            signature: [0x50, 0x4B, 0x01, 0x02],
            fieldOffset: 24,
            with: UInt32.max
        )

        XCTAssertThrowsError(try XLSXTransactionImporter.parse(at: fixtureURL(data: hostile))) {
            error in
            XCTAssertEqual(
                error as? ImportResourceError,
                .limitExceeded("An XLSX entry exceeds the uncompressed-size limit.")
            )
        }
    }

    func testRejectsExcessiveDeclaredZIPEntryCount() throws {
        let original = try XCTUnwrap(Data(base64Encoded: numericDate1900Base64))
        let hostile = try replacingUInt16(
            in: original,
            signature: [0x50, 0x4B, 0x05, 0x06],
            fieldOffset: 10,
            with: 513
        )

        XCTAssertThrowsError(try XLSXTransactionImporter.parse(at: fixtureURL(data: hostile))) {
            error in
            XCTAssertEqual(
                error as? ImportResourceError,
                .limitExceeded("The XLSX archive has too many entries.")
            )
        }
    }

    func testRejectsUnsafeZIPCompressionRatioBeforeDecompression() throws {
        let original = try XCTUnwrap(Data(base64Encoded: numericDate1900Base64))
        let hostile = try replacingUInt32(
            in: original,
            signature: [0x50, 0x4B, 0x01, 0x02],
            fieldOffset: 24,
            with: 1_000_000
        )

        XCTAssertThrowsError(try XLSXTransactionImporter.parse(at: fixtureURL(data: hostile))) {
            error in
            XCTAssertEqual(
                error as? ImportResourceError,
                .limitExceeded("The XLSX compression ratio is unsafe.")
            )
        }
    }

    func testWorksheetStructuralLimitsStopXMLParsing() throws {
        let url = try fixtureURL(base64: numericDate1900Base64)
        XCTAssertThrowsError(try XLSXTransactionImporter.parse(
            at: url,
            limits: .init(maxFileBytes: 1)
        )) { error in
            XCTAssertEqual(
                error as? ImportResourceError,
                .fileTooLarge(kind: "XLSX", maximumBytes: 1)
            )
        }

        XCTAssertThrowsError(try XLSXTransactionImporter.parse(
            at: url,
            limits: .init(maxWorksheetRows: 1)
        )) { error in
            XCTAssertEqual(
                error as? ImportResourceError,
                .limitExceeded("The XLSX worksheet has too many rows.")
            )
        }

        XCTAssertThrowsError(try XLSXTransactionImporter.parse(
            at: url,
            limits: .init(maxWorksheetCells: 1)
        )) { error in
            XCTAssertEqual(
                error as? ImportResourceError,
                .limitExceeded("The XLSX worksheet has too many cells.")
            )
        }

        XCTAssertThrowsError(try XLSXTransactionImporter.parse(
            at: url,
            limits: .init(maxStringCharacters: 3)
        )) { error in
            XCTAssertEqual(
                error as? ImportResourceError,
                .limitExceeded("The XLSX worksheet contains too much text.")
            )
        }
    }
}

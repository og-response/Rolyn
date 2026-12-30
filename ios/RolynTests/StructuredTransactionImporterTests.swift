import XCTest
@testable import Rolyn

final class StructuredTransactionImporterTests: XCTestCase {
    private let defaults = ImportDefaults(walletName: "Main", currency: .pln, dayFirstWhenAmbiguous: true)

    private func parse(
        _ text: String, _ format: StructuredTransactionImporter.Format,
        defaults: ImportDefaults? = nil,
        limits: TransactionImporter.Limits = .default
    ) throws -> ImportPlan {
        try StructuredTransactionImporter.parse(
            data: Data(text.utf8), format: format,
            defaults: defaults ?? self.defaults, limits: limits
        )
    }

    private func assertInvalid(
        _ text: String, _ format: StructuredTransactionImporter.Format,
        contains expected: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertThrowsError(try parse(text, format), file: file, line: line) { error in
            XCTAssertTrue(error.localizedDescription.contains(expected), error.localizedDescription, file: file, line: line)
        }
    }

    func testJSONArrayPreservesSignsCurrenciesAndDescriptions() throws {
        let plan = try parse("""
        [
          {"date":"2026-03-25","amount":-12.34,"currency":"EUR","account":"Travel","payee":"Café"},
          {"date":"2026-03-26","amount":2500,"currency":"JPY","account":"Yen","memo":"Salary"}
        ]
        """, .json)
        XCTAssertEqual(plan.rows.map(\.kind), [.expense, .income])
        XCTAssertEqual(plan.rows.map(\.money.amountMinor), [1234, 2500])
        XCTAssertEqual(plan.rows.map(\.money.currency.code), ["EUR", "JPY"])
        XCTAssertEqual(plan.rows.map(\.walletName), ["Travel", "Yen"])
        XCTAssertEqual(plan.rows.map(\.comment), ["Café", "Salary"])
    }

    func testJSONAcceptsEachNamedContainerAndUUID() throws {
        let id = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        for key in ["transactions", "operations", "rows"] {
            let plan = try parse("""
            {"\(key)":[{"id":"\(id)","Date":"2026-03-25","Amount":"-1.20"}]}
            """, .json)
            XCTAssertEqual(plan.rows.first?.sourceId, id)
            XCTAssertEqual(plan.rows.first?.money.amountMinor, 120)
        }
    }

    func testJSONExternalIDsSurviveChangedMemoAndReimport() throws {
        let first = try parse("""
        [{"id":"bank-001","date":"2026-03-25","amount":-10,"memo":"Pending"}]
        """, .json)
        let second = try parse("""
        [{"id":"bank-001","date":"2026-03-25","amount":-10,"memo":"Final"}]
        """, .json)
        XCTAssertEqual(first.rows.first?.importKey, second.rows.first?.importKey)
        let otherDefault = try parse("""
        [{"id":"bank-001","date":"2026-03-25","amount":-10,"memo":"Final"}]
        """, .json, defaults: ImportDefaults(walletName: "Other"))
        XCTAssertEqual(first.rows.first?.importKey, otherDefault.rows.first?.importKey)
    }

    func testJSONResolvesEachRecordsAliasesAndValidatesDebitCreditPrecision() throws {
        let plan = try parse("""
        [{"date":"2026-03-25","debit":12.34,"payee":"Shop","account":"Card"},
         {"postingDate":"2026-03-26","credit":100,"memo":"Salary"}]
        """, .json)
        XCTAssertEqual(plan.rows.map(\.kind), [.expense, .income])
        XCTAssertEqual(plan.rows.map(\.money.amountMinor), [1234, 10000])
        XCTAssertEqual(plan.rows.map(\.walletName), ["Card", "Main"])
        XCTAssertEqual(plan.rows.map(\.comment), ["Shop", "Salary"])
        assertInvalid("""
        [{"date":"2026-03-25","debit":1.234}]
        """, .json, contains: "more fractional digits")
        assertInvalid("""
        [{"date":"2026-03-25","debit":1,"credit":2}]
        """, .json, contains: "exactly one nonzero")
    }

    func testJSONReadsMinorUnitsExactlyAboveDoubleIntegerPrecision() throws {
        let plan = try parse("""
        [{"date":"2026-03-25","amountMinor":-9007199254740993,"currency":"PLN"}]
        """, .json)
        XCTAssertEqual(plan.rows.first?.money.amountMinor, 9_007_199_254_740_993)
        XCTAssertEqual(plan.rows.first?.kind, .expense)
    }

    func testJSONNestedMoneyUsesItsCurrencyExponent() throws {
        let plan = try parse("""
        [{"date":"2026-03-25","money":{"amountMinor":-1234,"currency":{"code":"JPY","minorUnitExponent":0}}}]
        """, .json)
        XCTAssertEqual(plan.rows.first?.money.amountMinor, 1234)
        XCTAssertEqual(plan.rows.first?.money.currency.minorUnitExponent, 0)
        XCTAssertEqual(plan.rows.first?.money.decimalValue, Decimal(1234))

        let dinars = try parse("""
        [{"date":"2026-03-25","money":{"amountMinor":1234,"currency":{"code":"KWD","minorUnitExponent":3}}}]
        """, .json)
        XCTAssertEqual(dinars.rows.first?.money.amountMinor, 1234)
        XCTAssertEqual(dinars.rows.first?.money.decimalValue, Decimal(string: "1.234"))
    }

    func testJSONRejectsAmbiguousScaleAndFractionalMinorUnits() {
        assertInvalid("""
        [{"date":"2026-03-25","amount":12,"amountMinor":1200}]
        """, .json, contains: "both amount and amountMinor")
        assertInvalid("""
        [{"date":"2026-03-25","amountMinor":12.5}]
        """, .json, contains: "amountMinor must be an integer")
        assertInvalid("""
        [{"date":"2026-03-25","amountMinor":12,"currency":"JPY","minorUnitExponent":2}]
        """, .json, contains: "invalid minor-unit exponent")
        assertInvalid("""
        [{"date":"2026-03-25","amountMinor":12,"currency":"KWD"}]
        """, .json, contains: "needs minorUnitExponent")
        assertInvalid("""
        [{"date":"2026-03-25","amount":0.001,"currency":"PLN"}]
        """, .json, contains: "more fractional digits")
    }

    func testJSONDoesNotDiscardBrokenTrailingRecord() {
        assertInvalid("""
        [{"date":"2026-03-25","amount":12},{"date":"broken","amount":10}]
        """, .json, contains: "Record 2")
        assertInvalid("""
        {"rows":[{"date":"2026-03-25","amount":{"value":12}}]}
        """, .json, contains: "column “amount”")
        assertInvalid("{\"rows\":[", .json, contains: "JSON")
    }

    private func ofx(_ transactions: String, currency: String = "USD", account: String = "12345", bank: String = "111", xml: Bool = false) -> String {
        let prefix = xml ? "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n" : "OFXHEADER:100\nDATA:OFXSGML\nVERSION:102\n\n"
        let metadata = xml
            ? "<CURDEF>\(currency)</CURDEF><BANKACCTFROM><BANKID>\(bank)</BANKID><ACCTID>\(account)</ACCTID></BANKACCTFROM>"
            : "<CURDEF>\(currency)<BANKACCTFROM><BANKID>\(bank)<ACCTID>\(account)</BANKACCTFROM>"
        return prefix + "<OFX><BANKMSGSRSV1><STMTTRNRS><STMTRS>" + metadata + "<BANKTRANLIST>" + transactions + "</BANKTRANLIST></STMTRS></STMTTRNRS></BANKMSGSRSV1></OFX>"
    }

    func testOFXSGMLUsesAmountSignAndPreservesFITID() throws {
        let transactions = """
        <STMTTRN><TRNTYPE>CREDIT<DTPOSTED>20260325132200.124[-5:EST]<TRNAMT>-12.34<FITID>001<NAME>Café &amp; Shop<MEMO>Card payment</STMTTRN>
        <STMTTRN><TRNTYPE>DEBIT<DTPOSTED>20260326<TRNAMT>100.00<FITID>002<NAME>Salary</STMTTRN>
        """
        let plan = try parse(ofx(transactions), .ofx)
        XCTAssertEqual(plan.rows.map(\.kind), [.expense, .income], "TRNTYPE must not invert TRNAMT")
        XCTAssertEqual(plan.rows.map(\.money.amountMinor), [1234, 10000])
        XCTAssertEqual(plan.rows.first?.money.currency.code, "USD")
        XCTAssertEqual(plan.rows.first?.comment, "Café & Shop\nCard payment")
        XCTAssertEqual(plan.rows.first?.merchantName, "Café & Shop")
        XCTAssertEqual(try XCTUnwrap(plan.rows.first?.date.timeIntervalSince1970), ISO8601DateFormatter().date(from: "2026-03-25T18:22:00Z")!.timeIntervalSince1970 + 0.124, accuracy: 0.0001)
        let changed = transactions.replacingOccurrences(of: "Card payment", with: "Changed memo")
        let importedAgain = try parse(ofx(changed), .ofx)
        XCTAssertEqual(plan.rows.map(\.importKey), importedAgain.rows.map(\.importKey))
        let otherAccount = try parse(ofx(transactions, account: "67890"), .ofx)
        let otherBank = try parse(ofx(transactions, bank: "222"), .ofx)
        XCTAssertNotEqual(plan.rows.first?.importKey, otherAccount.rows.first?.importKey)
        XCTAssertNotEqual(plan.rows.first?.importKey, otherBank.rows.first?.importKey)
    }

    func testOFXXMLCurrencyOverrideDiffersFromOriginalCurrency() throws {
        let transactions = """
        <STMTTRN><TRNTYPE>DEBIT</TRNTYPE><DTPOSTED>20260325</DTPOSTED><TRNAMT>-1200</TRNAMT><FITID>yen</FITID><CURRENCY><CURRATE>0.006</CURRATE><CURSYM>JPY</CURSYM></CURRENCY></STMTTRN>
        <STMTTRN><TRNTYPE>DEBIT</TRNTYPE><DTPOSTED>20260326</DTPOSTED><TRNAMT>-12.34</TRNAMT><FITID>original-yen</FITID><ORIGCURRENCY><CURRATE>0.006</CURRATE><CURSYM>JPY</CURSYM></ORIGCURRENCY></STMTTRN>
        """
        let plan = try parse(ofx(transactions, xml: true), .ofx)
        XCTAssertEqual(plan.rows.map(\.money.currency.code), ["JPY", "USD"])
        XCTAssertEqual(plan.rows.map(\.money.amountMinor), [1200, 1234])
    }

    func testOFXCreditCardStatementAndFractionalTimeZone() throws {
        let plan = try parse("""
        <?xml version="1.0"?>
        <OFX><CREDITCARDMSGSRSV1><CCSTMTTRNRS><CCSTMTRS><CURDEF>EUR</CURDEF><CCACCTFROM><ACCTID>Visa</ACCTID></CCACCTFROM><BANKTRANLIST><STMTTRN><DTPOSTED>20260325063000[5.5:IST]</DTPOSTED><TRNAMT>-2.50</TRNAMT><FITID>visa-1</FITID><PAYEE><NAME>Shop</NAME></PAYEE><MEMO><![CDATA[Receipt <123>]]></MEMO></STMTTRN></BANKTRANLIST></CCSTMTRS></CCSTMTTRNRS></CREDITCARDMSGSRSV1></OFX>
        """, .ofx)
        XCTAssertEqual(plan.rows.first?.walletName, "Visa")
        XCTAssertEqual(plan.rows.first?.comment, "Shop\nReceipt <123>")
        XCTAssertEqual(plan.rows.first?.date, ISO8601DateFormatter().date(from: "2026-03-25T01:00:00Z"))
    }

    func testOFXReadsDeclaredLegacyEncodingAndLeapSecond() throws {
        let source = ofx("<STMTTRN><DTPOSTED>20161231235960<TRNAMT>-1<FITID>id<NAME>Œuvre</STMTTRN>")
            .replacingOccurrences(of: "VERSION:102", with: "VERSION:102\nENCODING:USASCII\nCHARSET:1252")
        let plan = try StructuredTransactionImporter.parse(
            data: XCTUnwrap(source.data(using: .windowsCP1252)), format: .ofx
        )
        XCTAssertEqual(plan.rows.first?.comment, "Œuvre")
        XCTAssertEqual(plan.rows.first?.date, ISO8601DateFormatter().date(from: "2017-01-01T00:00:00Z"))
    }

    func testOFXRejectsMissingIDsBrokenDatesAndTruncation() {
        assertInvalid(ofx("<STMTTRN><DTPOSTED>20260325<TRNAMT>-12.34</STMTTRN>"), .ofx, contains: "missing FITID")
        assertInvalid(ofx("<STMTTRN><DTPOSTED>20260231<TRNAMT>-12.34<FITID>id</STMTTRN>"), .ofx, contains: "invalid DTPOSTED")
        assertInvalid(ofx("<STMTTRN><DTPOSTED>20260325<TRNAMT>bad<FITID>id</STMTTRN>"), .ofx, contains: "invalid TRNAMT")
        assertInvalid(ofx("<STMTTRN><DTPOSTED>20260325<TRNAMT>-12.34<FITID>id"), .ofx, contains: "closing element")
        assertInvalid(ofx("<STMTTRN><DTPOSTED>20260325<TRNAMT>-12.34<FITID>id</STMTTRN>").replacingOccurrences(of: "</OFX>", with: ""), .ofx, contains: "before all statement elements")
        assertInvalid(ofx("<STMTTRN><DTPOSTED>20260325<TRNAMT>-1.234<FITID>id</STMTTRN>"), .ofx, contains: "more fractional digits")
    }

    func testOFXRejectsCorrectionsAndMalformedXMLInsteadOfMisreadingThem() {
        assertInvalid(ofx("<STMTTRN><DTPOSTED>20260325<TRNAMT>-12.34<FITID>id<CORRECTFITID>old<CORRECTACTION>DELETE</STMTTRN>"), .ofx, contains: "corrects an earlier")
        assertInvalid(ofx("<STMTTRN><DTPOSTED>20260325<TRNAMT>-12.34</TRNAMT><FITID>id</FITID></STMTTRN>", xml: true), .ofx, contains: "DTPOSTED")
        assertInvalid(ofx("<STMTTRN><DTPOSTED>20260325<TRNAMT>-12.34<FITID>id<NAME>Shop &unknown;</STMTTRN>"), .ofx, contains: "Unrecognized entity")
        assertInvalid(ofx("<STMTTRN>garbage<DTPOSTED>20260325<TRNAMT>-12.34<FITID>id</STMTTRN>"), .ofx, contains: "mixes text")
    }

    func testQIFBankCashAndCreditCardUseSelectedCurrency() throws {
        for type in ["Bank", "Cash", "CCard"] {
            let plan = try parse("""
            !Type:\(type)
            D25/03/2026
            T-1,234.50
            PShop
            MReceipt
            LFood:Groceries
            ^
            D26/03/2026
            T2000
            PSalary
            ^
            """, .qif, defaults: ImportDefaults(walletName: "Euro", currency: .eur))
            XCTAssertEqual(plan.rows.map(\.kind), [.expense, .income])
            XCTAssertEqual(plan.rows.map(\.money.amountMinor), [123450, 200000])
            XCTAssertEqual(plan.rows.map(\.money.currency.code), ["EUR", "EUR"])
            XCTAssertEqual(plan.rows.first?.comment, "Shop\nReceipt")
            XCTAssertEqual(plan.rows.first?.categoryName, "Groceries")
            XCTAssertEqual(plan.rows.first?.categoryParentName, "Food")
        }
    }

    func testQIFAccountHeadersTransfersAndYearVariants() throws {
        let plan = try parse("""
        !Account
        NChecking
        TBank
        ^
        !Type:Bank
        D3/25'26
        T-100
        L[Savings]
        ^
        D3/26/26
        T50
        L[Savings]
        ^
        """, .qif)
        XCTAssertEqual(plan.rows.map(\.walletName), ["Checking", "Savings"])
        XCTAssertEqual(plan.rows.map(\.destinationWalletName), ["Savings", "Checking"])
        for row in plan.rows {
            guard case .transfer = row.kind else { return XCTFail("Expected transfer") }
            XCTAssertEqual(Calendar.current.component(.year, from: row.date), 2026)
        }
    }

    func testQIFSplitsPreserveAmountsAndDistinctRepeatedTransactions() throws {
        let source = """
        !Type:Cash
        D25/03/2026
        T-10
        PShop
        SFood
        EGroceries
        $-6
        SHome
        $-4
        ^
        D25/03/2026
        T-2
        PCoffee
        ^
        D25/03/2026
        T-2
        PCoffee
        ^
        """
        let plan = try parse(source, .qif)
        XCTAssertEqual(plan.rows.map(\.money.amountMinor), [600, 400, 200, 200])
        XCTAssertEqual(plan.rows.prefix(2).map(\.categoryName), ["Food", "Home"])
        XCTAssertNotEqual(plan.rows[2].importKey, plan.rows[3].importKey)
        XCTAssertEqual(plan.rows.map(\.importKey), try parse(source, .qif).rows.map(\.importKey))
    }

    func testQIFRejectsTruncationMissingFieldsWrongTotalsAndUnsupportedTypes() {
        assertInvalid("!Type:Bank\nD25/03/2026\nT-10", .qif, contains: "missing its ^ terminator")
        assertInvalid("!Type:Bank\nD25/03/2026\nTbad\n^", .qif, contains: "invalid amount")
        assertInvalid("!Type:Bank\nT10\n^", .qif, contains: "unrecognized date")
        assertInvalid("!Type:Bank\nD25/03/2026\nT-10\nSFood\n$-9\n^", .qif, contains: "do not add up")
        assertInvalid("!Type:Bank\nD25/03/2026\nT10\nU11\n^", .qif, contains: "conflicting T and U")
        assertInvalid("!Type:Invst\n", .qif, contains: "not supported")
        assertInvalid("!Type:Bank\nD25/03/2026\nT10\nT11\n^", .qif, contains: "repeats")
        assertInvalid("!Type:Bank\nD25/03/2026\nT10\nL[]\n^", .qif, contains: "invalid transfer account")
    }

    func testStructuredFormatsEnforceResourceLimits() {
        for (source, format) in [
            ("[{\"date\":\"2026-03-25\",\"amount\":1}]", StructuredTransactionImporter.Format.json),
            (ofx("<STMTTRN><DTPOSTED>20260325<TRNAMT>1<FITID>id</STMTTRN>"), .ofx),
            ("!Type:Bank\nD25/03/2026\nT1\n^", .qif),
        ] {
            XCTAssertThrowsError(try parse(source, format, limits: .init(maxFileBytes: 1))) { error in
                guard case ImportResourceError.fileTooLarge = error else { return XCTFail("Unexpected \(error)") }
            }
            XCTAssertThrowsError(try parse(source, format, limits: .init(maxRows: 1))) { error in
                guard case ImportResourceError.limitExceeded = error else { return XCTFail("Unexpected \(error)") }
            }
        }
        let nested = String(repeating: "[", count: 66) + "1" + String(repeating: "]", count: 66)
        XCTAssertThrowsError(try parse(nested, .json)) { error in
            XCTAssertEqual(error as? ImportResourceError, .limitExceeded("The JSON nesting is too deep."))
        }
    }
}

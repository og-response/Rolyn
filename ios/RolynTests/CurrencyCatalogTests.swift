import XCTest
@testable import Rolyn

/// The catalogue is a hand-written table, and its `minorUnitExponent` column is
/// the one place in the app where a typo silently changes what money is worth:
/// `Money` scales by it, so a yen row written as 2 stores every ¥1 000 as ¥10.
/// These tests exist to make that class of mistake loud.
@MainActor
final class CurrencyCatalogTests: XCTestCase {

    private func codes(matching query: String) -> [String] {
        CurrencyCatalog.groups(matching: query).flatMap { $0.entries.map(\.code) }
    }

    // MARK: - Exponents

    /// The two exponents everybody gets wrong. JPY holds no minor unit at all,
    /// and the three-decimal dinars are the other end of the range — the app
    /// does not ship one, so it is built by hand here to keep `Money` and
    /// `Formatters` honest about exponents they will meet in an import.
    func testTrickyExponentsAreRight() {
        XCTAssertEqual(CurrencyCatalog.entry(for: "JPY")?.minorUnitExponent, 0, "the yen has no fraction")
        XCTAssertEqual(
            Set(CurrencyCatalog.all.filter { $0.minorUnitExponent == 0 }.map(\.code)),
            ["JPY", "HUF", "ISK", "RSD", "ALL"],
            "the list of no-fraction currencies changed"
        )
        XCTAssertEqual(
            Money(decimal: Decimal(string: "1.234")!, currency: Currency(code: "KWD", minorUnitExponent: 3)).amountMinor,
            1234,
            "a three-digit exponent is computed wrong"
        )
    }

    /// Everything that is not on the short list above is ordinary two-decimal
    /// money — a stray 0 or 3 in the table would misprice a whole currency.
    func testEverydayCurrenciesHaveTwoDecimals() {
        for code in ["PLN", "EUR", "USD", "GBP", "CHF", "UAH", "CZK", "SEK", "NOK", "DKK",
                     "RON", "BGN", "MDL", "BAM", "MKD", "CAD", "TRY", "AZN", "GEL", "AMD",
                     "KZT", "UZS", "TJS", "KGS", "TMT"] {
            XCTAssertEqual(
                CurrencyCatalog.entry(for: code)?.minorUnitExponent, 2,
                "\"\(code)\" is not a two-decimal currency in the table"
            )
        }
    }

    /// The table was transcribed from Foundation; this is the check that it was
    /// transcribed correctly, and it re-runs on every OS the app ships against.
    ///
    /// Foundation's minor-unit data is not stable between OS releases: `HUF`
    /// flipped from 0 to 2 (the fillér has been demonetised for decades, so the
    /// app keeps it at 0 on purpose — that choice is pinned by
    /// `testTrickyExponentsAreRight`). Its exponent is checked there; here it is
    /// exempt so an Apple data change can't turn a deliberate decision into a
    /// red build. Everything else must still match Foundation exactly.
    func testEveryExponentAgreesWithFoundation() {
        let deliberateDepartures: Set<String> = ["HUF"]
        for entry in CurrencyCatalog.all where !deliberateDepartures.contains(entry.code) {
            let formatter = NumberFormatter()
            formatter.numberStyle = .currency
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.currencyCode = entry.code
            XCTAssertEqual(
                formatter.maximumFractionDigits, entry.minorUnitExponent,
                "\"\(entry.code)\": table has \(entry.minorUnitExponent), Foundation has \(formatter.maximumFractionDigits)"
            )
        }
    }

    // MARK: - The rouble

    /// The Russian rouble is left out on purpose. This is an explicit test so
    /// that a future "let's just generate the table from `Locale`" cannot put
    /// it back quietly — it has to fail here first.
    func testRoubleIsAbsentAndUnreachable() {
        XCTAssertNil(CurrencyCatalog.entry(for: "RUB"), "RUB is back in the catalog")
        XCTAssertFalse(CurrencyCatalog.all.contains { $0.code == "RUB" }, "RUB is back in the catalog")
        for query in ["RUB", "rub", "rouble", "ruble", "Russian"] {
            XCTAssertTrue(
                codes(matching: query).isEmpty,
                "RUB is reachable via the search \"\(query)\""
            )
        }
    }

    // MARK: - Shape

    /// The eight the app shipped with stay pinned at the top: a user in Poland
    /// must not have to search for PLN.
    func testTheOriginalEightAreStillTheQuickPicks() {
        let expected = ["PLN", "EUR", "USD", "GBP", "CHF", "UAH", "CZK", "JPY"]
        XCTAssertEqual(CurrencyCatalog.quickPicks.entries.map(\.code), expected)
        XCTAssertEqual(
            CurrencyCatalog.groups.first?.id, CurrencyCatalog.quickPicks.id,
            "quick picks are no longer the first group"
        )
    }

    /// `Currency.pln/.eur/.usd` are referenced all over the codebase; the
    /// catalogue rows for them have to be the very same values, exponent
    /// included, or two definitions of one currency start drifting.
    func testStaticCurrenciesResolveThroughTheCatalogue() {
        XCTAssertEqual(CurrencyCatalog.entry(for: "PLN")?.currency, .pln)
        XCTAssertEqual(CurrencyCatalog.entry(for: "EUR")?.currency, .eur)
        XCTAssertEqual(CurrencyCatalog.entry(for: "USD")?.currency, .usd)
        XCTAssertEqual(CurrencyCatalog.currency(code: "pln"), .pln, "the code lookup must be case-insensitive")
    }

    /// A duplicated row would hide one of the two behind the other in every
    /// lookup, and a blank name would render an unidentifiable row.
    func testRowsAreWellFormedAndUnique() {
        let all = CurrencyCatalog.all
        XCTAssertEqual(all.count, 30, "the catalog size changed — is that a deliberate decision?")
        XCTAssertEqual(Set(all.map(\.code)).count, all.count, "a currency is duplicated in the catalog")
        for entry in all {
            XCTAssertEqual(entry.code.count, 3, "\"\(entry.code)\" does not look like an ISO 4217 code")
            XCTAssertEqual(entry.code, entry.code.uppercased(), "\"\(entry.code)\" is not uppercase")
            XCTAssertFalse(entry.name.isEmpty, "\"\(entry.code)\" has no name")
        }
        let titles = CurrencyCatalog.groups.map(\.title)
        XCTAssertEqual(Set(titles).count, titles.count)
        for group in CurrencyCatalog.groups {
            XCTAssertFalse(group.entries.isEmpty, "empty group \"\(group.title)\"")
        }
    }

    /// A currency with no symbol of its own must show its code rather than an
    /// empty slot next to the amount.
    func testSymbolFallsBackToTheCode() {
        XCTAssertEqual(CurrencyCatalog.symbol(for: .pln), "zł")
        XCTAssertEqual(CurrencyCatalog.symbol(for: Currency(code: "JPY", minorUnitExponent: 0)), "¥")
        XCTAssertEqual(CurrencyCatalog.symbol(for: Currency(code: "CHF", minorUnitExponent: 2)), "CHF")
    }

    /// Codes off the table still have to produce usable money — an import must
    /// not fail because it met a currency nobody listed.
    func testUnknownCodeKeepsTwoDecimals() {
        XCTAssertEqual(
            CurrencyCatalog.currency(code: "xyz"),
            Currency(code: "XYZ", minorUnitExponent: 2),
            "an unknown code should normalize and get two decimals"
        )
    }

    // MARK: - Search

    /// A user who does not know the ISO code has to be able to type the name,
    /// and a user who does must not be made to type the name.
    func testSearchMatchesCodeAndName() {
        XCTAssertEqual(codes(matching: "PLN"), ["PLN"])
        XCTAssertEqual(codes(matching: "polish"), ["PLN"])
        XCTAssertEqual(codes(matching: "forint"), ["HUF"])
        XCTAssertEqual(codes(matching: "canadian"), ["CAD"])
    }

    /// "zlot", "PLN" and "złoty" are the same intent typed three ways. The
    /// stroke in "ł" is a letter rather than a diacritic, so plain diacritic
    /// folding is not enough and this is the case that proves it.
    func testSearchIgnoresCaseAndDiacritics() {
        for query in ["zlot", "ZLOT", "złoty", "ZŁOTY", "Złot"] {
            XCTAssertEqual(codes(matching: query), ["PLN"], "\"\(query)\" did not find the zloty")
        }
        XCTAssertEqual(codes(matching: "krona"), ["ISK", "SEK"], "\"krona\" did not find Króna")
    }

    /// Naming a region keeps that whole region on screen — the same rule
    /// `BrandCatalog` and `IconCatalog` use for a title hit.
    func testGroupTitleMatchKeepsTheWholeGroup() {
        let found = CurrencyCatalog.groups(matching: "europe")
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.entries.count, 12)
    }

    func testEmptyQueryReturnsEverything() {
        XCTAssertEqual(CurrencyCatalog.groups(matching: "").count, CurrencyCatalog.groups.count)
        XCTAssertEqual(CurrencyCatalog.groups(matching: "   ").count, CurrencyCatalog.groups.count)
    }

    func testUnknownQueryFindsNothing() {
        XCTAssertTrue(CurrencyCatalog.groups(matching: "zzzz").isEmpty)
    }

    // MARK: - Money and Formatters at exponents other than two

    /// ¥1 234 is 1 234 minor units, not 123 400. This is the round trip that
    /// catches an exponent table error before a user's ledger does.
    func testZeroExponentMoneyRoundTrips() throws {
        let jpy = try XCTUnwrap(CurrencyCatalog.entry(for: "JPY")).currency
        let money = Money(decimal: Decimal(1234), currency: jpy)
        XCTAssertEqual(money.amountMinor, 1234, "the yen must be stored in whole units")
        XCTAssertEqual(money.decimalValue, Decimal(1234))
        XCTAssertEqual(
            Formatters.money(minor: 1234, currency: jpy).filter(\.isNumber), "1234",
            "the yen grew a fractional part"
        )
    }

    /// The three-decimal end of the range. Not in the picker, but an import can
    /// hand it over, and `Formatters` must not round it to two.
    func testThreeExponentMoneyRoundTrips() {
        let kwd = Currency(code: "KWD", minorUnitExponent: 3)
        let money = Money(decimal: Decimal(string: "1234.567")!, currency: kwd)
        XCTAssertEqual(money.amountMinor, 1_234_567)
        XCTAssertEqual(money.decimalValue, Decimal(string: "1234.567")!)
        XCTAssertEqual(
            Formatters.money(minor: 1_234_567, currency: kwd).filter(\.isNumber), "1234567",
            "the third decimal was lost"
        )
    }

    /// The formatter cache is keyed on the whole currency, not on its code. A
    /// file can hand the app "JPY" with two decimals; if that formatter were
    /// cached under the code, every later yen amount would inherit it.
    func testFormatterCacheSeparatesTwoExponentsOfOneCode() {
        let zero = Currency(code: "JPY", minorUnitExponent: 0)
        let two = Currency(code: "JPY", minorUnitExponent: 2)
        XCTAssertNotEqual(
            Formatters.money(minor: 1234, currency: zero),
            Formatters.money(minor: 1234, currency: two),
            "the formatter cache merged two currencies with one code"
        )
    }

    /// Formatting the everyday currency must not change while all this moves —
    /// the Polish branch of `Formatters` is the one with hand-written rules.
    func testPolishFormattingIsUnchanged() {
        XCTAssertEqual(Formatters.money(minor: 823_456, currency: .pln), "8\u{00A0}234,56 zł")
    }

    /// Home draws the balance as a big whole part and a small fraction. The
    /// split has to find the decimal point, not the last grouping separator:
    /// "1,234" in a zero-decimal currency is one thousand two hundred and
    /// thirty-four, and rendering it as "1" with a tiny ",234" is wrong twice
    /// over. The cached snapshot cannot say which currency it holds, so the
    /// rule has to survive being handed the wrong exponent.
    func testBalanceSplitOnlyTakesARealFraction() {
        XCTAssertEqual(HomeBalanceModel.split("620,00 zł", exponent: 2).0, "620")
        XCTAssertEqual(HomeBalanceModel.split("620,00 zł", exponent: 2).1, ",00 zł")
        XCTAssertEqual(
            HomeBalanceModel.split("¥1,234", exponent: 2).0, "¥1,234",
            "grouping digits were taken for the fraction"
        )
        XCTAssertEqual(HomeBalanceModel.split("¥1,234", exponent: 2).1, "")
        XCTAssertEqual(HomeBalanceModel.split("¥1,234", exponent: 0).0, "¥1,234")
    }
}

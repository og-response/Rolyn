import Foundation

/// Every currency Rolyn can hold money in.
///
/// Written out by hand rather than generated from `Locale.Currency.isoCurrencies`.
/// That list is 308 rows, and most of it — units of account, precious metals,
/// currencies of places nobody here banks in — is noise in a picker. This table
/// is curated to the regions the app's users actually live and earn in: Europe,
/// the US/UK/Canada, and the Caucasus and Central Asia.
///
/// **The Russian rouble is deliberately absent.** RUB is not filtered out of a
/// longer list — it was never added, and it must stay that way. Do not
/// "complete" this table by regenerating it from `Locale`: that pulls RUB back
/// in along with three hundred rows nobody asked for.
///
/// Every `minorUnitExponent` below was cross-checked against Foundation
/// (`NumberFormatter.maximumFractionDigits` with `currencyCode` set). It is the
/// load-bearing column: `Money` scales by it, so one wrong row misprices every
/// amount in that currency by a factor of ten. Five of the thirty are
/// zero-exponent — JPY, HUF, ISK, RSD, ALL — which is what keeps the non-two
/// path exercised in production. None is three-exponent, but `Money` and
/// `Formatters` handle three and are tested for it.
enum CurrencyCatalog {

    struct Entry: Identifiable, Hashable, Sendable {
        let currency: Currency
        /// English display name — "Polish Złoty".
        let name: String
        /// Empty when the currency has no symbol of its own: CHF and TMT are
        /// written as their code everywhere, so a "symbol" column for them
        /// would just print the code twice.
        let symbol: String
        /// Name, code and symbol folded to searchable ASCII, built once with
        /// the table. `applyingTransform` is ICU work; doing it here rather
        /// than per row per keystroke keeps the typing path to one transform.
        fileprivate let searchKey: String

        var id: String { currency.code }
        var code: String { currency.code }
        var minorUnitExponent: Int { currency.minorUnitExponent }
    }

    struct Group: Identifiable, Hashable, Sendable {
        var id: String { title }
        let title: String
        let entries: [Entry]
    }

    private static func entry(
        _ code: String,
        _ exponent: Int,
        _ name: String,
        _ symbol: String = ""
    ) -> Entry {
        Entry(
            currency: Currency(code: code, minorUnitExponent: exponent),
            name: name,
            symbol: symbol,
            searchKey: normalized("\(code) \(name) \(symbol)")
        )
    }

    /// The eight the app shipped with. They stay pinned above the rest so a
    /// user in Poland never has to search for PLN.
    static let quickPicks = Group(title: "Frequently used", entries: [
        entry("PLN", 2, "Polish Złoty", "zł"),
        entry("EUR", 2, "Euro", "€"),
        entry("USD", 2, "US Dollar", "$"),
        entry("GBP", 2, "British Pound", "£"),
        entry("CHF", 2, "Swiss Franc"),
        entry("UAH", 2, "Ukrainian Hryvnia", "₴"),
        entry("CZK", 2, "Czech Koruna", "Kč"),
        entry("JPY", 0, "Japanese Yen", "¥"),
    ])

    static let groups: [Group] = [
        quickPicks,
        Group(title: "Europe", entries: [
            entry("ALL", 0, "Albanian Lek", "L"),
            entry("BAM", 2, "Bosnian Convertible Mark", "KM"),
            entry("BGN", 2, "Bulgarian Lev"),
            entry("DKK", 2, "Danish Krone", "kr."),
            entry("HUF", 0, "Hungarian Forint", "Ft"),
            entry("ISK", 0, "Icelandic Króna", "kr."),
            entry("MDL", 2, "Moldovan Leu", "L"),
            entry("MKD", 2, "Macedonian Denar"),
            entry("NOK", 2, "Norwegian Krone", "kr"),
            entry("RON", 2, "Romanian Leu", "lei"),
            entry("RSD", 0, "Serbian Dinar"),
            entry("SEK", 2, "Swedish Krona", "kr"),
        ]),
        Group(title: "Americas", entries: [
            entry("CAD", 2, "Canadian Dollar", "CA$"),
        ]),
        Group(title: "Caucasus & Central Asia", entries: [
            entry("AMD", 2, "Armenian Dram", "֏"),
            entry("AZN", 2, "Azerbaijani Manat", "₼"),
            entry("GEL", 2, "Georgian Lari", "₾"),
            entry("KGS", 2, "Kyrgyzstani Som"),
            entry("KZT", 2, "Kazakhstani Tenge", "₸"),
            entry("TJS", 2, "Tajikistani Somoni"),
            entry("TMT", 2, "Turkmenistani Manat"),
            entry("TRY", 2, "Turkish Lira", "₺"),
            entry("UZS", 2, "Uzbekistani Sum", "soʻm"),
        ]),
    ]

    static let all: [Entry] = groups.flatMap(\.entries)

    /// Built on the first lookup, never at launch: `static let` is lazy, and
    /// nothing on the launch path resolves a currency by code.
    private static let byCode: [String: Entry] = Dictionary(
        all.map { ($0.code, $0) },
        uniquingKeysWith: { first, _ in first }
    )

    static func entry(for code: String) -> Entry? { byCode[code.uppercased()] }

    /// Resolves a code that arrived from outside the app — a CSV column, a
    /// backup file, a `DailySummary` row — to a currency with the right
    /// exponent. Anything off the table keeps two decimals, which is what the
    /// world mostly uses and what every one of these call sites hardcoded
    /// before this table existed.
    static func currency(code: String) -> Currency {
        entry(for: code)?.currency ?? Currency(code: code.uppercased(), minorUnitExponent: 2)
    }

    /// "zł", "¥", "$" — the code itself when the currency has no symbol.
    static func symbol(for currency: Currency) -> String {
        let symbol = byCode[currency.code]?.symbol ?? ""
        return symbol.isEmpty ? currency.code : symbol
    }

    /// Search follows `BrandCatalog`: a hit on the group title keeps the group
    /// whole, otherwise the group shrinks to its matching rows.
    static func groups(matching query: String) -> [Group] {
        let needle = normalized(query)
        guard !needle.isEmpty else { return groups }
        return groups.compactMap { group in
            if normalized(group.title).contains(needle) { return group }
            let hits = group.entries.filter { $0.searchKey.contains(needle) }
            return hits.isEmpty ? nil : Group(title: group.title, entries: hits)
        }
    }

    /// Transliterates before folding, because the stroke in "zloty" is a
    /// distinct letter rather than a diacritic — plain `diacriticInsensitive`
    /// leaves it standing, and "zlot" would then miss PLN. The transform also
    /// romanises other scripts, so a name typed in Latin still matches.
    private static func normalized(_ value: String) -> String {
        let latinised = StringTransform("Any-Latin; Latin-ASCII")
        return (value.applyingTransform(latinised, reverse: false) ?? value)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .lowercased()
            .filter { $0.isLetter || $0.isNumber }
    }
}

import Foundation

/// The one home for turning a messy human/computer-written money string into a
/// `Decimal` magnitude. Pure Domain code — no SwiftUI/SwiftData.
///
/// The `.`-vs-`,` disambiguation (which separator is the decimal point and which
/// is grouping) used to be copy-pasted into three call sites — the receipt OCR
/// parser, the CSV/XLSX importer, and the voice parser. Three copies of a fragile
/// heuristic is three chances to drift apart on the next edit; this type is that
/// heuristic's single owner.
///
/// Two rules live here because the call sites genuinely need two, and they are
/// **not** interchangeable — see each function's note. They are kept side by side
/// (rather than scattered) precisely so a maintainer sees both before touching
/// either.
enum MoneyStringParser {

    /// Decimal magnitude for a free-text amount token — used by the receipt OCR
    /// parser and the voice parser.
    ///
    /// Rule: the last `.` or `,` that has **1 or 2** digits after it is the
    /// decimal point; every other `.`/`,`/space is a grouping separator and is
    /// dropped. A separator with 0 or 3+ trailing digits is treated as grouping,
    /// so `"1.234"` reads as `1234`, not `1.234`. Any non-`[0-9.,]` character
    /// (including a leading sign) is ignored — the magnitude is unsigned. Returns
    /// `nil` when the token holds no digit.
    ///
    ///     "1 234,56" -> 1234.56   "1,234.56" -> 1234.56   "12,34" -> 12.34
    ///     "1.234"    -> 1234       "1.23"     -> 1.23       "1234"  -> 1234
    ///
    /// - Important: This is *not* the same rule as ``signedDecimal(from:)``. The
    ///   trailing-digit gate here means `"1.234"` -> `1234`, whereas the importer
    ///   treats a lone separator as decimal (`"1.234"` -> `1.234`). Do not merge
    ///   the two without accepting a behavior change at both call sites.
    static func decimalMagnitude(from token: String) -> Decimal? {
        decimalMagnitude(from: token, minorUnitExponent: 2)
    }

    /// Currency-aware free-text amount parsing. For zero-decimal currencies a
    /// separator followed by three digits is grouping (`"¥1,234"` → `1234`),
    /// never a fractional component. Other currencies accept exactly their
    /// configured number of fractional digits while preserving the historic
    /// one-digit shorthand for two-decimal currencies.
    static func decimalMagnitude(
        from token: String, minorUnitExponent exponent: Int
    ) -> Decimal? {
        let cleaned = token.filter { $0.isNumber || $0 == "." || $0 == "," }
        guard cleaned.contains(where: \.isNumber) else { return nil }

        let lastDot = cleaned.lastIndex(of: ".")
        let lastComma = cleaned.lastIndex(of: ",")
        let decimalIndex: String.Index?
        switch (lastDot, lastComma) {
        case let (d?, c?): decimalIndex = d > c ? d : c
        default: decimalIndex = lastDot ?? lastComma
        }

        var intText = cleaned
        var fracText = ""
        if let di = decimalIndex {
            let after = cleaned.distance(from: cleaned.index(after: di), to: cleaned.endIndex)
            let decimalDigitsAreValid = exponent > 0
                && (after == exponent || (exponent == 2 && after == 1))
            if decimalDigitsAreValid {
                intText = String(cleaned[cleaned.startIndex..<di])
                fracText = String(cleaned[cleaned.index(after: di)...])
            }
        }
        let intDigits = intText.filter(\.isNumber)
        let fracDigits = fracText.filter(\.isNumber)
        let normalized = intDigits.isEmpty ? "0" : intDigits
        let decimalString = fracDigits.isEmpty ? normalized : "\(normalized).\(fracDigits)"
        return Decimal(string: decimalString)
    }

    /// Signed decimal for a spreadsheet/CSV cell — used by the transaction
    /// importer, where a leading `-`/`+` carries meaning (debit vs credit) and a
    /// column always holds one clean number.
    ///
    /// Rule: strip spaces / no-break spaces / apostrophes; when both `.` and `,`
    /// appear, the one that occurs **last** is the decimal point and the other is
    /// grouping; a lone separator is the decimal point regardless of how many
    /// digits follow it. The sign is preserved.
    ///
    ///     "1.234,56" -> 1234.56   "1,234.56" -> 1234.56   "-800" -> -800
    ///
    /// - Important: This is *not* the same rule as ``decimalMagnitude(from:)``.
    ///   It has no trailing-digit gate (`"1.234"` -> `1.234`) and keeps the sign.
    static func signedDecimal(from token: String) -> Decimal? {
        signedDecimal(from: token, minorUnitExponent: nil)
    }

    /// Currency-aware spreadsheet parser. A lone separator followed by three
    /// digits is overwhelmingly a thousands separator for 0/2-decimal money,
    /// while for a 3-decimal currency it is the decimal point. This prevents a
    /// common `1,234 USD` cell from silently importing as USD 1.23.
    static func signedDecimal(
        from token: String, minorUnitExponent exponent: Int?
    ) -> Decimal? {
        var cleaned = token.trimmingCharacters(in: .whitespaces)
        guard !cleaned.isEmpty else { return nil }
        cleaned = cleaned.replacingOccurrences(of: "\u{00A0}", with: "")
        cleaned = cleaned.replacingOccurrences(of: " ", with: "")
        cleaned = cleaned.replacingOccurrences(of: "'", with: "")
        cleaned = cleaned.replacingOccurrences(of: "\u{2212}", with: "-")
        // Accounting notation: (12.50) and 12.50- are both negative.
        var negated = false
        if cleaned.hasPrefix("("), cleaned.hasSuffix(")") {
            negated = true
            cleaned = String(cleaned.dropFirst().dropLast())
        } else if cleaned.count > 1, cleaned.hasSuffix("-"), !cleaned.hasPrefix("-") {
            negated = true
            cleaned = String(cleaned.dropLast())
        }

        let hasComma = cleaned.contains(",")
        let hasDot = cleaned.contains(".")
        if hasComma && hasDot {
            if cleaned.lastIndex(of: ",")! > cleaned.lastIndex(of: ".")! {
                cleaned = cleaned.replacingOccurrences(of: ".", with: "")
                cleaned = cleaned.replacingOccurrences(of: ",", with: ".")
            } else {
                cleaned = cleaned.replacingOccurrences(of: ",", with: "")
            }
        } else if hasComma || hasDot {
            let separator: Character = hasComma ? "," : "."
            let occurrences = cleaned.filter { $0 == separator }.count
            let trailingDigits = cleaned.lastIndex(of: separator).map {
                cleaned.distance(from: cleaned.index(after: $0), to: cleaned.endIndex)
            } ?? 0
            let isGrouping: Bool
            if occurrences > 1 {
                isGrouping = true
            } else if let exponent {
                isGrouping = exponent == 0 || (trailingDigits == 3 && exponent != 3)
            } else {
                isGrouping = false
            }
            if isGrouping {
                let unsigned = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "+-"))
                let groups = unsigned.split(separator: separator, omittingEmptySubsequences: false)
                guard let first = groups.first,
                      (1...3).contains(first.count), first != "0",
                      groups.dropFirst().allSatisfy({ $0.count == 3 && $0.allSatisfy(\.isNumber) })
                else { return nil }
                cleaned.removeAll(where: { $0 == separator })
            } else if separator == "," {
                cleaned = cleaned.replacingOccurrences(of: ",", with: ".")
            }
        }

        cleaned = cleaned.filter { $0.isNumber || $0 == "." || $0 == "-" || $0 == "+" }
        guard !cleaned.isEmpty, cleaned != "-", cleaned != "+",
              let value = Decimal(string: cleaned) else { return nil }
        return negated ? -value : value
    }
}

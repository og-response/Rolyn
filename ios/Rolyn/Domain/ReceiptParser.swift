import Foundation
import CoreGraphics

/// Turns recognised receipt lines into a structured `ScannedReceipt` with plain
/// heuristics — no ML, no network. This is the universal fallback (every iOS,
/// every device); the FoundationModels path replaces it where available. Pure
/// and unit-tested; the OCR/LLM layers live in `Data`.
enum ReceiptParser {

    static func parse(
        lines: [OCRLine],
        defaultCurrency: Currency,
        now: Date,
        calendar: Calendar = .current
    ) -> ScannedReceipt {
        let texts = reconstructRows(from: lines)
        let rawText = texts.joined(separator: "\n")
        let currency = detectCurrency(in: rawText, default: defaultCurrency)

        var subtotal: Money?
        var tax: Money?
        var total: Money?
        for line in texts {
            switch classify(line) {
            case .subtotal: subtotal = subtotal ?? lastAmount(in: line, currency: currency)
            case .tax:      tax = tax ?? lastAmount(in: line, currency: currency)
            case .total:    total = lastAmount(in: line, currency: currency) ?? total
            case .other:    break
            }
        }
        // No labelled total — fall back to the largest amount, but never one on
        // a payment line (cash tendered, change, card balance…).
        if total == nil {
            total = texts
                .filter { !isPaymentNoise($0) }
                .flatMap { allAmounts(in: $0, currency: currency) }
                .max(by: { $0.amountMinor < $1.amountMinor })
        }

        let merchant = resolveMerchantName(detectMerchant(texts), headerLines: texts)
        let purchasedAt = detectDate(in: rawText, now: now, calendar: calendar)
        let items = lineItems(texts, currency: currency, merchant: merchant, total: total)

        return ScannedReceipt(
            merchant: merchant,
            purchasedAt: purchasedAt,
            currency: currency,
            subtotal: subtotal,
            tax: tax,
            total: total,
            lineItems: items,
            rawText: rawText
        )
    }

    // MARK: - Layout

    /// Rebuilds visual rows from Vision boxes: fragments on one line (a name in
    /// the left column, its price in the right) merge left→right, and rows order
    /// top→bottom. Falls back to input order when no boxes are attached
    /// (text-only callers and tests).
    static func reconstructRows(from lines: [OCRLine]) -> [String] {
        let cleaned = lines.compactMap { line -> OCRLine? in
            let text = line.text.trimmingCharacters(in: .whitespaces)
            return text.isEmpty ? nil : OCRLine(text, confidence: line.confidence, boundingBox: line.boundingBox)
        }
        let boxed = cleaned.filter { $0.boundingBox != nil }
        guard !boxed.isEmpty else { return cleaned.map(\.text) }

        let sorted = boxed.sorted { $0.boundingBox!.midY > $1.boundingBox!.midY } // top first
        var rows: [[OCRLine]] = []
        for line in sorted {
            let box = line.boundingBox!
            if let reference = rows.last?.first?.boundingBox,
               abs(reference.midY - box.midY) < max(reference.height, box.height) * 0.6 {
                rows[rows.count - 1].append(line)
            } else {
                rows.append([line])
            }
        }
        return rows.map { row in
            row.sorted { $0.boundingBox!.minX < $1.boundingBox!.minX }
                .map(\.text)
                .joined(separator: " ")
        }
    }

    private static let paymentNoiseWords = [
        "change", "cash", "tender", "card", "visa", "mastercard", "balance",
        "cash back", "cashback", "gift card", "auth", "approval",
    ]

    static func isPaymentNoise(_ line: String) -> Bool {
        let lower = line.lowercased()
        return paymentNoiseWords.contains(where: lower.contains)
    }

    // MARK: - Currency

    static func detectCurrency(in text: String, default fallback: Currency) -> Currency {
        var byCurrency: [String: Currency] = [:]
        // A symbol only counts next to a number — otherwise the letter symbols
        // (lek/leu "L", krona "kr", "Kč") fire on ordinary words like "TOTAL".
        for entry in CurrencyCatalog.all where !entry.symbol.isEmpty {
            if symbolSitsWithAmount(entry.symbol, in: text) {
                byCurrency[entry.code] = entry.currency
            }
        }
        // An explicit ISO code is a stronger signal, but only as a whole word —
        // "ALL" must not fire on "SMALL".
        let tokens = Set(text.uppercased().split { !$0.isLetter }.map(String.init))
        for entry in CurrencyCatalog.all where tokens.contains(entry.code) {
            byCurrency[entry.code] = entry.currency
        }
        if byCurrency[fallback.code] != nil { return fallback }
        if byCurrency.count == 1, let only = byCurrency.values.first { return only }
        return fallback
    }

    /// True when `symbol` appears as a standalone token (not letters inside a
    /// word — so lek/leu "L" can't ride inside "TOTAL") next to a number.
    private static func symbolSitsWithAmount(_ symbol: String, in text: String) -> Bool {
        var searchStart = text.startIndex
        while let range = text.range(of: symbol, options: .caseInsensitive, range: searchStart..<text.endIndex) {
            searchStart = range.upperBound
            let beforeIsLetter = range.lowerBound > text.startIndex
                && text[text.index(before: range.lowerBound)].isLetter
            let afterIsLetter = range.upperBound < text.endIndex
                && text[range.upperBound].isLetter
            if !beforeIsLetter, !afterIsLetter, digitTouches(text, range) {
                return true
            }
        }
        return false
    }

    private static func digitTouches(_ text: String, _ range: Range<String.Index>) -> Bool {
        var after = range.upperBound
        if after < text.endIndex, text[after] == " " { after = text.index(after: after) }
        if after < text.endIndex, text[after].isNumber { return true }

        if range.lowerBound > text.startIndex {
            var before = text.index(before: range.lowerBound)
            if text[before] == " ", before > text.startIndex { before = text.index(before: before) }
            if text[before].isNumber { return true }
        }
        return false
    }

    // MARK: - Amounts

    static func allAmounts(in text: String, currency: Currency) -> [Money] {
        amountRanges(in: text, currency: currency).compactMap { range in
            parseAmount(String(text[range]), currency: currency)
        }
    }

    private static func amountRanges(in text: String, currency: Currency) -> [Range<String.Index>] {
        let exponent = max(0, currency.minorUnitExponent)
        let groupedOrInteger = #"(?:\d{1,3}(?:[\s.,]\d{3})+|\d+)"#
        let fraction = exponent > 0 ? #"(?:[.,]\d{"# + String(exponent) + #"})"# : ""
        let pattern = #"(?<![\d.,])"# + groupedOrInteger + fraction + #"(?![\d.,])"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let searchRange = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, range: searchRange).compactMap { match in
            Range(match.range, in: text)
        }
    }

    static func lastAmount(in line: String, currency: Currency) -> Money? {
        allAmounts(in: line, currency: currency).last
    }

    /// "1 234,56", "1,234.56", "12.34" → minor units. The last '.' or ',' with
    /// one or two digits after it is the decimal point; everything else is a
    /// grouping separator. See `MoneyStringParser.decimalMagnitude(from:)`, the
    /// shared owner of that heuristic.
    static func parseAmount(_ token: String, currency: Currency) -> Money? {
        guard let decimal = MoneyStringParser.decimalMagnitude(
            from: token,
            minorUnitExponent: currency.minorUnitExponent
        ) else { return nil }
        return Money(validating: decimal, currency: currency)
    }

    // MARK: - Line classification

    private enum LineRole { case subtotal, tax, total, other }

    private static let subtotalWords = ["subtotal", "sub total"]
    private static let taxWords = ["vat", "tax"]
    private static let totalWords = ["total", "amount due", "balance due"]

    private static func classify(_ line: String) -> LineRole {
        let lower = line.lowercased()
        if subtotalWords.contains(where: lower.contains) { return .subtotal }
        if taxWords.contains(where: lower.contains) { return .tax }
        if totalWords.contains(where: lower.contains) { return .total }
        return .other
    }

    // MARK: - Date

    static func detectDate(in text: String, now: Date, calendar: Calendar) -> Date? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else {
            return nil
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        let earliest = calendar.date(byAdding: .year, value: -3, to: now) ?? .distantPast
        var best: Date?
        detector.enumerateMatches(in: text, range: range) { match, _, _ in
            guard let date = match?.date, date <= now, date >= earliest else { return }
            if best == nil || date > best! { best = date }
        }
        return best
    }

    // MARK: - Merchant

    /// Words that sit in a receipt header but are not a shop: the document
    /// title, a greeting, a date line. Matching is on the first word so
    /// "Date: 01-01-2018" drops and "Walmart" does not.
    private static let boilerplateWords: Set<String> = [
        "receipt", "invoice",
        "copy", "duplicate",
        "welcome",
        "fiscal",
        "date", "time",
        "document",
        "cashier", "register",
    ]

    static func isBoilerplate(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        if trimmed.allSatisfy({ $0.isPunctuation || $0.isWhitespace }) { return true }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("thank you") { return true }
        let firstWord = lower.split { !$0.isLetter }.first.map(String.init) ?? ""
        return boilerplateWords.contains(firstWord)
    }

    static func detectMerchant(_ lines: [String]) -> String? {
        for line in lines.prefix(8) {
            if looksLikeMerchant(line) { return line.trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        return nil
    }

    /// A catalog hit (Walmart, Target) replaces OCR casing and legal-entity
    /// suffixes. Unknown shops keep the extracted line. Boilerplate ("Receipt")
    /// is dropped rather than stored as the merchant.
    static func resolveMerchantName(_ extracted: String?, headerLines: [String]) -> String? {
        var candidates: [String] = []
        if let extracted { candidates.append(extracted) }
        candidates.append(contentsOf: headerLines.prefix(8))

        for text in candidates {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !isBoilerplate(trimmed) else { continue }
            guard !isPaymentNoise(trimmed) else { continue }
            guard lastAmount(in: trimmed, currency: .usd) == nil else { continue }
            if classify(trimmed) != .other { continue }
            if let canonical = BrandCatalog.canonicalReceiptName(in: trimmed) {
                return canonical
            }
        }

        if let extracted {
            let trimmed = extracted.trimmingCharacters(in: .whitespacesAndNewlines)
            if looksLikeMerchant(trimmed) { return trimmed }
        }
        return detectMerchant(headerLines)
    }

    private static func looksLikeMerchant(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        guard (2...40).contains(trimmed.count) else { return false }
        if isBoilerplate(trimmed) { return false }
        if classify(trimmed) != .other { return false }
        if isPaymentNoise(trimmed) { return false }
        if lastAmount(in: trimmed, currency: .usd) != nil { return false }
        let addressHints = [
            "tel", "str.", "ave", "http", "www", "address", "adress",
        ]
        if addressHints.contains(where: lower.contains) { return false }
        // "st." as a street suffix, but not the letters inside "store" / "starbucks".
        if lower.contains(" st.") || lower.hasSuffix(" st") { return false }
        let letters = trimmed.filter(\.isLetter).count
        return letters * 2 >= trimmed.count
    }

    // MARK: - Line items

    static func lineItems(
        _ lines: [String],
        currency: Currency,
        merchant: String?,
        total: Money?
    ) -> [ScannedLineItem] {
        // `Regex<AnyRegexOutput>` is immutable but not Sendable in Swift 6.
        // Build it once per receipt instead of keeping non-Sendable global
        // state; OCR parsing is far less frequent than line iteration.
        let quantityRegex = try! Regex(#"^\s*(\d+(?:[.,]\d+)?)\s*[xX×]\s*"#)
        var items: [ScannedLineItem] = []
        for line in lines {
            guard classify(line) == .other, !isPaymentNoise(line), line != merchant else { continue }
            guard let amountRange = amountRanges(in: line, currency: currency).last,
                  let amount = parseAmount(String(line[amountRange]), currency: currency) else { continue }

            var name = String(line[line.startIndex..<amountRange.lowerBound])
            var quantity: Double?
            if let qMatch = name.matches(of: quantityRegex).first,
               let capture = qMatch.output[1].range {
                let raw = String(name[capture]).replacingOccurrences(of: ",", with: ".")
                quantity = Double(raw)
                name.removeSubrange(qMatch.range)
            }
            name = name.trimmingCharacters(in: CharacterSet(charactersIn: " .,·-–—\t"))

            guard name.count >= 2, name.contains(where: \.isLetter) else { continue }
            // Skip the line that merely restates the total.
            if let total, amount == total, name.lowercased().contains("total") { continue }
            items.append(ScannedLineItem(name: name, quantity: quantity, amount: amount))
        }
        return items
    }
}

import Foundation

#if canImport(FoundationModels)
import FoundationModels
#endif

/// Optional accuracy boost on top of Vision OCR. Where Apple Intelligence is
/// present (iPhone 15 Pro+ on iOS 26), the on-device language model re-reads the
/// raw OCR text and pulls out the merchant and line items far more reliably than
/// layout heuristics can — still fully on-device, still free, no download.
///
/// It only ever *refines*: the deterministic parser result comes in as the
/// fallback, and anything the model is not confident about (or the whole thing,
/// on devices without the model) is left exactly as the parser produced it. The
/// precise numeric total from the regex is trusted over the model's number.
enum AppleIntelligenceReceiptRefiner {

    /// Available and answered → merged receipt. Unavailable, or any failure →
    /// `nil`, and the caller keeps the parser result.
    @available(iOS 26, *)
    static func refine(rawText: String, fallback: ScannedReceipt) async -> ScannedReceipt? {
        #if canImport(FoundationModels)
        guard !rawText.isEmpty else { return nil }
        guard case .available = SystemLanguageModel.default.availability else { return nil }
        do {
            let session = LanguageModelSession(instructions: Self.instructions)
            let extraction = try await session.respond(
                to: "Receipt text:\n\(rawText)",
                generating: ReceiptExtraction.self
            ).content
            return merge(extraction, into: fallback)
        } catch {
            return nil
        }
        #else
        return nil
        #endif
    }

    #if canImport(FoundationModels)

    private static let instructions = """
    You extract structured data from a shop receipt's raw OCR text. Return the \
    merchant/store name, the purchase date, the grand total, and the purchased \
    line items with their prices. Ignore payment lines (cash, change, card), \
    loyalty points, taxes and subtotals in the item list. Prices are numbers \
    only, no currency symbol. \
    The merchant is the shop or company brand, usually at the top of the receipt. \
    Use the common brand spelling people would search for (Walmart, Target, \
    Starbucks, McDonald's), not the legal entity (LLC, Inc., S.A.) and \
    not a store number. Never return generic document words: Receipt, Invoice, \
    Thank you, Welcome. If there is no company name, \
    leave merchant empty.
    """

    /// Not `private`: the `@Generable` macro synthesizes conformance in a
    /// separate compiler-generated file that must be able to see the type.
    @available(iOS 26, *)
    @Generable
    struct ReceiptExtraction {
        @Guide(description: "Brand or shop name as commonly written, empty if the receipt has no company name")
        var merchant: String
        @Guide(description: "Purchase date as yyyy-MM-dd, empty if not printed")
        var date: String
        @Guide(description: "Grand total as a decimal number")
        var total: Double
        @Guide(description: "Purchased items, excluding totals and payment lines")
        var items: [ReceiptItemExtraction]
    }

    @available(iOS 26, *)
    @Generable
    struct ReceiptItemExtraction {
        @Guide(description: "Item name")
        var name: String
        @Guide(description: "Item price as a decimal number")
        var price: Double
    }

    @available(iOS 26, *)
    private static func merge(_ extraction: ReceiptExtraction, into fallback: ScannedReceipt) -> ScannedReceipt {
        var result = fallback
        let currency = fallback.currency

        let merchant = extraction.merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        if !merchant.isEmpty, !ReceiptParser.isBoilerplate(merchant) {
            result.merchant = merchant
        }

        if let date = parseDate(extraction.date) { result.purchasedAt = date }

        // Trust the regex total; only fill from the model when the parser found none.
        if result.total == nil, extraction.total.isFinite, extraction.total > 0,
           let total = Money(validating: Decimal(extraction.total), currency: currency) {
            result.total = total
        }

        let items = extraction.items.compactMap { item -> ScannedLineItem? in
            let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard name.count >= 2, item.price.isFinite, item.price > 0,
                  let amount = Money(validating: Decimal(item.price), currency: currency)
            else { return nil }
            return ScannedLineItem(name: name, amount: amount)
        }
        if !items.isEmpty { result.lineItems = items }

        return result
    }

    private static let dateParser: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static func parseDate(_ text: String) -> Date? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return dateParser.date(from: trimmed)
    }

    #endif
}

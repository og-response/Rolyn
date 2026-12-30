import Foundation
import CoreGraphics

/// One recognised text fragment handed to the parser. Kept free of Vision types
/// so `ReceiptParser` stays pure and testable — the OCR layer maps its own
/// observations into these at the boundary.
///
/// `boundingBox` is in Vision's normalised space (origin bottom-left, y up,
/// both axes 0…1). Optional: text-only callers and tests can omit it, and the
/// parser falls back to line order when it is absent.
struct OCRLine: Equatable, Sendable {
    var text: String
    var confidence: Float
    var boundingBox: CGRect?

    init(_ text: String, confidence: Float = 1, boundingBox: CGRect? = nil) {
        self.text = text
        self.confidence = confidence
        self.boundingBox = boundingBox
    }
}

/// Everything the scanner pulls off a receipt, before the user confirms it.
/// Currency is always resolved (detected symbol, or the caller's default), so
/// every `Money` here shares it.
struct ScannedReceipt: Equatable, Sendable {
    var merchant: String?
    var purchasedAt: Date?
    var currency: Currency
    var subtotal: Money?
    var tax: Money?
    var total: Money?
    var lineItems: [ScannedLineItem]
    var rawText: String

    static func empty(currency: Currency) -> ScannedReceipt {
        ScannedReceipt(
            merchant: nil, purchasedAt: nil, currency: currency,
            subtotal: nil, tax: nil, total: nil, lineItems: [], rawText: ""
        )
    }
}

struct ScannedLineItem: Equatable, Sendable, Identifiable {
    let id: UUID
    var name: String
    var quantity: Double?
    var amount: Money

    init(id: UUID = UUID(), name: String, quantity: Double? = nil, amount: Money) {
        self.id = id
        self.name = name
        self.quantity = quantity
        self.amount = amount
    }
}

import CoreGraphics
import Foundation
import Observation

/// Drives the scan flow: capture → recognise → review. Holds the recognised
/// `ScannedReceipt` plus the three fields a user is most likely to correct
/// (merchant, total, date) as editable state, and folds edits back into the
/// receipt it hands on to Add Transaction.
/// What the review screen hands back: either one expense to pre-fill on the Add
/// screen, or — when the user splits — the line items to log as separate expenses.
enum ReceiptScanResult {
    case single(ScannedReceipt)
    case split(items: [ScannedLineItem], currency: Currency, merchant: String?, date: Date)
}

@MainActor
@Observable
final class ReceiptScanViewModel {

    enum Stage: Equatable { case capturing, recognizing, review, failed }

    private(set) var stage: Stage = .capturing
    private(set) var receipt: ScannedReceipt
    private(set) var errorMessage: String?

    // Editable review fields.
    var merchant: String = ""
    var amountText: String = ""
    var date: Date
    /// When on (and there are items), each line item is logged as its own expense.
    var splitItems = false

    let defaultCurrency: Currency
    private let now: Date
    private let recognizer: any ReceiptRecognizing

    init(
        defaultCurrency: Currency,
        now: Date,
        recognizer: any ReceiptRecognizing = ReceiptRecognizer()
    ) {
        self.defaultCurrency = defaultCurrency
        self.now = now
        self.date = now
        self.receipt = .empty(currency: defaultCurrency)
        self.recognizer = recognizer
    }

    var currency: Currency { receipt.currency }
    var lineItems: [ScannedLineItem] { receipt.lineItems }
    var subtotal: Money? { receipt.subtotal }
    var tax: Money? { receipt.tax }
    var canSplit: Bool { receipt.lineItems.count >= 2 }

    func recognize(_ images: [CGImage]) async {
        guard !images.isEmpty else { fail(nil); return }
        stage = .recognizing
        do {
            let result = try await recognizer.recognize(images: images, defaultCurrency: defaultCurrency, now: now)
            ingest(result)
            stage = .review
        } catch {
            fail(error)
        }
    }

    func fail(_ error: Error?) {
        errorMessage = error?.localizedDescription ?? "Couldn't read the receipt"
        stage = .failed
    }

    func retry() {
        errorMessage = nil
        stage = .capturing
    }

    /// Loads a recognised receipt into the editable review state. Split out from
    /// the Vision call so the review logic is exercisable without a camera.
    func ingest(_ result: ScannedReceipt) {
        receipt = result
        merchant = result.merchant ?? ""
        date = result.purchasedAt ?? now
        amountText = result.total.map { Self.editableAmount($0) } ?? ""
    }

    /// The receipt as the user confirmed it — edited fields folded back in.
    func confirmedReceipt() -> ScannedReceipt {
        var result = receipt
        let trimmedMerchant = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        result.merchant = trimmedMerchant.isEmpty ? nil : trimmedMerchant
        result.purchasedAt = date
        result.total = ReceiptParser.parseAmount(amountText, currency: result.currency) ?? result.total
        return result
    }

    var total: Money? {
        ReceiptParser.parseAmount(amountText, currency: currency).flatMap { $0.amountMinor > 0 ? $0 : nil }
    }

    /// One expense, or a split into per-item expenses, per the toggle.
    func result() -> ReceiptScanResult {
        let confirmed = confirmedReceipt()
        if splitItems, canSplit {
            return .split(
                items: confirmed.lineItems,
                currency: confirmed.currency,
                merchant: confirmed.merchant,
                date: date
            )
        }
        return .single(confirmed)
    }

    private static func editableAmount(_ money: Money) -> String {
        let exponent = money.currency.minorUnitExponent
        let digits = String(money.magnitudeMinor)
        guard exponent > 0 else { return digits }
        let padded = String(repeating: "0", count: max(0, exponent + 1 - digits.count)) + digits
        return "\(padded.dropLast(exponent))"
            + CalculatorEngine.decimalSeparator(for: money.currency)
            + "\(padded.suffix(exponent))"
    }
}

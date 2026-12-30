import Foundation
import CoreGraphics

/// The seam the review flow depends on: captured pages → structured
/// `ScannedReceipt`. Injected as a protocol so `ReceiptScanViewModel.recognize`
/// is exercisable without a camera (a stub stands in for Vision in tests).
protocol ReceiptRecognizing: Sendable {
    func recognize(images: [CGImage], defaultCurrency: Currency, now: Date) async throws -> ScannedReceipt
}

/// Composes the OCR I/O (`VisionReceiptScanner`) with the pure structuring in
/// `ReceiptParser` and the optional Apple Intelligence refinement. This is the
/// orchestration that used to sit inside the scanner; the scanner now stops at
/// raw lines, leaving this the one place that knows the parse → refine → catalog
/// ordering.
struct ReceiptRecognizer: ReceiptRecognizing {
    private let scanner = VisionReceiptScanner()

    func recognize(
        images: [CGImage],
        defaultCurrency: Currency,
        now: Date
    ) async throws -> ScannedReceipt {
        let lines = try await scanner.recognizeLines(images: images)
        let parsed = ReceiptParser.parse(lines: lines, defaultCurrency: defaultCurrency, now: now)

        // Apple Intelligence, where present, re-reads the raw text and returns a
        // sharper merchant + item list. Absent or unsure, `parsed` stands.
        var result = parsed
        if #available(iOS 26, *) {
            if let refined = await AppleIntelligenceReceiptRefiner.refine(rawText: parsed.rawText, fallback: parsed) {
                result = refined
            }
        }
        // Catalog pass last: the model (and OCR) still invent "Receipt" or
        // "ZABKA SP Z O O"; known shops become the canonical brand spelling.
        let header = result.rawText.split(separator: "\n").prefix(8).map(String.init)
        result.merchant = ReceiptParser.resolveMerchantName(result.merchant, headerLines: header)
        return result
    }
}

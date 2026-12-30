import Foundation
import Vision
import CoreGraphics

/// Runs Apple's on-device text recogniser over the captured receipt pages and
/// returns the recognised fragments — text, confidence, and layout box. No
/// network, no model download: `VNRecognizeTextRequest` ships in the OS and runs
/// on every supported iPhone.
///
/// I/O only, and nothing else: the recognition runs off the main actor and stops
/// at raw `OCRLine`s. Structuring (parse → refine → catalog) is orchestrated by
/// `ReceiptRecognizer`; the heuristics live in the pure `Domain/ReceiptParser`,
/// where they are unit-tested without a camera.
struct VisionReceiptScanner {

    enum Failure: LocalizedError {
        case noText
        var errorDescription: String? {
            switch self {
            case .noText: "Couldn't read any text on the receipt"
            }
        }
    }

    /// The detached Vision pass over every captured page. Throws `Failure.noText`
    /// when the recogniser finds nothing to structure.
    func recognizeLines(images: [CGImage]) async throws -> [OCRLine] {
        let lines = try await Task.detached(priority: .userInitiated) {
            try images.flatMap { try Self.recognise($0) }
        }.value
        guard !lines.isEmpty else { throw Failure.noText }
        return lines
    }

    /// One synchronous Vision pass over a single page. `.accurate` with language
    /// auto-detection is what lets the same call read English, Polish, Ukrainian
    /// and Russian receipts without us pinning a language the device may not
    /// support. Known shop names are passed as `customWords` so the recogniser
    /// prefers "Żabka" over a close misspelling.
    private static func recognise(_ image: CGImage) throws -> [OCRLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        request.customWords = BrandCatalog.receiptCustomWords

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try handler.perform([request])

        return (request.results ?? []).compactMap { observation in
            let candidates = observation.topCandidates(3)
            guard let best = pickCandidate(candidates) else { return nil }
            return OCRLine(
                best.string,
                confidence: best.confidence,
                boundingBox: observation.boundingBox
            )
        }
    }

    /// Prefer a Vision alternative that is a known shop over the raw top hit —
    /// logos in script fonts often put the brand in candidate #2 or #3.
    private static func pickCandidate(
        _ candidates: [VNRecognizedText]
    ) -> VNRecognizedText? {
        if let branded = candidates.first(where: {
            BrandCatalog.canonicalReceiptName(in: $0.string) != nil
        }) {
            return branded
        }
        return candidates.first
    }
}

import UIKit

enum OlynScreenshot {
    static let prefix = "Screenshot:"

    static func message(from lines: [String], limit: Int = OlynChatModel.inputLimit) -> String {
        var text = prefix
        for line in lines.map({ $0.trimmingCharacters(in: .whitespaces) }) where !line.isEmpty {
            guard text.count + line.count + 1 <= limit else { break }
            text += "\n" + line
        }
        return text
    }

    static func read(_ data: Data) async throws -> String {
        guard let image = UIImage(data: data)?.cgImage else { throw VisionReceiptScanner.Failure.noText }
        let lines = try await VisionReceiptScanner().recognizeLines(images: [image])
        return message(from: lines.map(\.text))
    }
}

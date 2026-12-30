import XCTest
@testable import Rolyn

@MainActor
final class OlynScreenshotTests: XCTestCase {
    private var sample: String {
        ProcessInfo.processInfo.environment["OLYN_SCREENSHOT_SAMPLE"] ?? "/private/tmp/claude-501/shot/notification.png"
    }

    func testMessageKeepsLinesWithinTheInputLimit() {
        let message = OlynScreenshot.message(from: ["Płatność BLIK", " 1 099,00 PLN ", "", String(repeating: "x", count: 600)])
        XCTAssertEqual(message, "Screenshot:\nPłatność BLIK\n1 099,00 PLN")
        XCTAssertLessThanOrEqual(OlynScreenshot.message(from: Array(repeating: "line of text", count: 100)).count, OlynChatModel.inputLimit)
    }

    func testBankNotificationScreenshotIsRead() async throws {
        guard let data = FileManager.default.contents(atPath: sample) else { throw XCTSkip("Set OLYN_SCREENSHOT_SAMPLE to a bank notification screenshot") }
        let text = try await OlynScreenshot.read(data)
        print("OLYN_SCREENSHOT_TEXT|\(text.replacingOccurrences(of: "\n", with: " ⏎ "))")
        XCTAssertTrue(text.contains("BLIK"), text)
        XCTAssertTrue(text.contains("1 099,00 PLN") || text.contains("1099,00 PLN"), text)
    }

    func testClaudeRecordsTheBlikPaymentFromTheScreenshot() async throws {
        #if !targetEnvironment(macCatalyst)
        throw XCTSkip("Claude uses App Attest, which runs on a Mac or a device")
        #else
        guard #available(iOS 27.0, *) else { throw XCTSkip("Claude needs iOS 27") }
        try await recordsBlik(with: .claude)
        #endif
    }

    func testAppleModelRecordsTheBlikPaymentFromTheScreenshot() async throws {
        try LiveAppleModel.require()
        guard #available(iOS 27.0, *) else { return }
        try await recordsBlik(with: .onDevice)
    }

    @available(iOS 27.0, *)
    private func recordsBlik(with engine: ClaudeAssistant.Engine) async throws {
        do {
        guard let data = FileManager.default.contents(atPath: sample) else { throw XCTSkip("Set OLYN_SCREENSHOT_SAMPLE to a bank notification screenshot") }
        let text = try await OlynScreenshot.read(data)
        var saved: [OlynRequest.Expense] = []
        let assistant = ClaudeAssistant(engine: engine, save: { operation in
            saved.append(operation)
            return OlynExpenseReceipt(id: UUID(), title: operation.title, money: operation.money, accountName: "Test",
                                      categoryName: nil, categoryIcon: "receipt", categoryColor: 0, isIncome: operation.isIncome)
        }, loadContext: { _ in throw CancellationError() })
        let reply = try await assistant.answer(text)
        print("OLYN_SCREENSHOT_REPLY|\(reply.text)")
        XCTAssertEqual(saved.count, 1, "\(saved)")
        XCTAssertEqual(saved.first?.money.decimalValue, 1099)
        XCTAssertEqual(saved.first?.isIncome, false)
        XCTAssertEqual(reply.receipts.count, 1)
        }
    }
}

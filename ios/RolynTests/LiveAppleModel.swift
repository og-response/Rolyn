import XCTest
@testable import Rolyn

@MainActor
enum LiveAppleModel {
    static func require() throws {
        let optedIn = ProcessInfo.processInfo.environment["ROLYN_LIVE_MODEL_TESTS"] == "1"
        try XCTSkipUnless(optedIn, "Live Apple model tests run only with TEST_RUNNER_ROLYN_LIVE_MODEL_TESTS=1")
        guard #available(iOS 27.0, *) else { throw XCTSkip("Apple model tests need iOS 27") }
        let available = ClaudeAssistant.onDeviceAvailable
        try XCTSkipUnless(available, "Apple Intelligence is off")
    }
}

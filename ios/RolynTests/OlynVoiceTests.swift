import XCTest
@testable import Rolyn

@MainActor
final class OlynVoiceTests: XCTestCase {
    func testPolishSpeechBecomesTextOnDevice() async throws {
        let path = ProcessInfo.processInfo.environment["OLYN_VOICE_SAMPLE"] ?? "/private/tmp/claude-501/voicetest/phrase.aiff"
        try XCTSkipUnless(FileManager.default.fileExists(atPath: path), "No voice sample")
        #if targetEnvironment(simulator)
        throw XCTSkip("The Simulator has no offline speech models")
        #endif
        let polish = try XCTUnwrap(VoiceLanguage(rawValue: "pl-PL"))
        let result = try await AppleVoiceTranscriber()
            .transcribe(audioURL: URL(fileURLWithPath: path), language: polish, contextualStrings: ["zł"])
        print("OLYN_VOICE_TRANSCRIPT|\(result.text)")
        XCTAssertTrue(result.text.lowercased().contains("wypłat"), result.text)
    }

    func testRussianIsNeverOffered() async {
        XCTAssertNil(VoiceLanguage(rawValue: "ru-RU"))
        XCTAssertNil(VoiceLanguage(rawValue: "ru"))
        XCTAssertNotNil(VoiceLanguage(rawValue: "uk-UA"))
        let available = await VoiceLanguageModels.available()
        XCTAssertFalse(available.contains { $0.rawValue.hasPrefix("ru") })
        if #available(iOS 27.0, *) { XCTAssertFalse(ClaudeAssistant.onDeviceLanguageRule.contains("Russian")) }
    }
}

import XCTest
@testable import Rolyn

final class TinyVoiceTests: XCTestCase {
    private let archive = Data(base64Encoded: "H4sICAAAAAAC/3ZvaWNlLnR6ZgALys+pzFMoy89MTlXIzU9JzVEIGhUZFRmyIgAfryVl0AIAAA==")!

    private func temporaryFolder() -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "TinyVoiceTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    func testOnlyMeasuredLanguagesAreOffered() {
        XCTAssertEqual(TinyVoiceModel.languages.map(\.rawValue), ["pl-PL", "uk-UA", "en-US"])
        XCTAssertEqual(VoiceLanguageModels.resolved("pl-PL", usesTinyASR: true).rawValue, "pl-PL")
        XCTAssertEqual(VoiceLanguageModels.resolved("en-PL", usesTinyASR: true).rawValue, "en-US")
        XCTAssertEqual(VoiceLanguageModels.resolved("de-DE", usesTinyASR: true).rawValue, "en-US")
        XCTAssertEqual(VoiceLanguageModels.resolved("de-DE", usesTinyASR: false).rawValue, "de-DE")
    }

    func testArchiveIsUnpacked() throws {
        XCTAssertEqual(try TinyVoiceModel.gunzip(archive), Data(String(repeating: "Rolyn voice model ", count: 40).utf8))
        XCTAssertThrowsError(try TinyVoiceModel.gunzip(archive.dropLast(20)))
        XCTAssertThrowsError(try TinyVoiceModel.gunzip(Data("not an archive, only text".utf8)))
    }

    func testUnknownArchiveIsNotInstalled() throws {
        let folder = temporaryFolder()
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try archive.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertThrowsError(try TinyVoiceModel.polish.unpack(file, into: folder)) {
            XCTAssertEqual($0 as? TinyVoiceModel.Failure, .badArchive)
        }
        XCTAssertFalse(TinyVoiceModel.polish.isInstalled(in: folder))
    }

    func testSpeechWithoutAModelAsksToDownloadIt() async throws {
        let polish = try XCTUnwrap(VoiceLanguage(rawValue: "pl-PL"))
        do {
            _ = try await TinyVoiceTranscriber(folder: temporaryFolder())
                .transcribe(audioURL: URL(filePath: "/dev/null"), language: polish)
            XCTFail("expected modelNotDownloaded")
        } catch VoiceTranscriptionError.modelNotDownloaded(let language) {
            XCTAssertEqual(language, polish)
        }
    }

    func testRecordingBecomesAnExpense() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let archives = environment["TINY_VOICE_ARCHIVES"], let recordings = environment["TINY_VOICE_RECORDINGS"] else {
            throw XCTSkip("Set TINY_VOICE_ARCHIVES and TINY_VOICE_RECORDINGS")
        }
        let folder = temporaryFolder()
        for (code, recording, minor) in [("pl-PL", "pl-03-160.wav", 3_500), ("uk-UA", "uk-03-160.wav", 3_500)] {
            let language = try XCTUnwrap(VoiceLanguage(rawValue: code))
            let model = try XCTUnwrap(TinyVoiceModel(language))
            try model.unpack(URL(filePath: archives).appending(path: "\(model.rawValue).tzf.gz"), into: folder)
            let transcript = try await TinyVoiceTranscriber(folder: folder)
                .transcribe(audioURL: URL(filePath: recordings).appending(path: recording), language: language)
            XCTAssertEqual(transcript.engine, .tinyASR)
            guard case let .expense(expense) = OlynRequest.parse(SpokenAmount.normalized(transcript.text)) else {
                XCTFail(transcript.text)
                continue
            }
            XCTAssertEqual(expense.money, Money(amountMinor: minor, currency: .pln), transcript.text)
        }
    }
}

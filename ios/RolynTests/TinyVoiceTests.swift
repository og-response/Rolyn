import XCTest
@testable import Rolyn

final class TinyVoiceTests: XCTestCase {
    private let archive = Data(base64Encoded: "H4sICAAAAAAC/3ZvaWNlLnR6ZgALys+pzFMoy89MTlXIzU9JzVEIGhUZFRmyIgAfryVl0AIAAA==")!

    private func temporaryFolder() -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "TinyVoiceTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    func testMisheardAmountsAreRepaired() {
        for (heard, minor) in [
            ("Biedronka 87:30.", 8_730), ("Rzepka piętnaście dwadzieścia.", 1_520), ("Rzepka 15, 20.", 1_520),
            ("Sto złotych paliwo.", 10_000), ("Wczoraj obiad sześćdziesiąt złotych.", 6_000),
            ("Samochód 20 tysięcy złotych.", 2_000_000), ("Rower tysiąc czterysta złotych", 140_000),
            ("Wypłata pięć tysięcy dwieście złotych", 520_000), ("Kurtka sto czterdzieści pięć złotych", 14_500),
            ("Скава 12:50.", 1_250), ("Кава 12 золотих 50 грошів.", 1_250), ("Кава 12 злотих, 50 грошів.", 1_250),
            ("Квартира 300 тисяч влотих.", 30_000_000), ("Обід тридцять п'ять злотих.", 3_500),
            ("Сто злотих пальне.", 10_000), ("Тридцять золотих кава.", 3_000), ("Сир 41, злотий.", 4_100),
            ("Launch 35's lotty.", 3_500), ("Fuel 120 slotty.", 12_000),
        ] {
            let text = SpokenAmount.normalized(SpokenAmount.corrected(heard))
            guard case let .expense(expense) = OlynRequest.parse(text) else {
                XCTFail("\(heard) → \(text)")
                continue
            }
            XCTAssertEqual(expense.money, Money(amountMinor: minor, currency: .pln), heard)
        }
    }

    func testOtherPhrasesStayAsHeard() {
        for text in [
            "Kawa razy dwa 40 zł", "Kawa 12 zł, obiad 35 zł", "Rachunek na 4 792 zł", "Кава 1250", "Lidl 2680.",
            "Ile wydałem w tym miesiącu?", "Скільки я витратив за 3 місяці?", "Coffee, $12.50.", "О 12:50 кава 30 злотих",
        ] {
            XCTAssertEqual(SpokenAmount.corrected(text), text)
        }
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

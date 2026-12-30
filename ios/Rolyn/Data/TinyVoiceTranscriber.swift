import AVFAudio
import Foundation
import TinyASR

struct TinyVoiceTranscriber: Sendable {
    var folder = TinyVoiceModel.folder

    private static let sampleRate = 16_000.0
    private static let silence = [Float](repeating: 0, count: 16_000)

    func transcribe(audioURL: URL, language: VoiceLanguage) async throws -> VoiceTranscript {
        guard let model = TinyVoiceModel(language) else {
            throw VoiceTranscriptionError.onDeviceLanguageUnavailable(language)
        }
        guard model.isInstalled(in: folder) else { throw VoiceTranscriptionError.modelNotDownloaded(language) }
        let file = model.file(in: folder)
        let code = language.locale.language.languageCode?.identifier ?? "en"
        let heard = try await Task.detached(priority: .userInitiated) {
            try Self.recognize(Self.samples(audioURL), modelPath: file.path, code: code)
        }.value
        guard !heard.isEmpty else { throw VoiceTranscriptionError.emptyTranscript }
        return VoiceTranscript(text: SpokenAmount.corrected(heard), engine: .tinyASR, language: language)
    }

    private static func samples(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard file.processingFormat.sampleRate == sampleRate, file.processingFormat.channelCount == 1,
              file.length > 0, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else {
            throw VoiceTranscriptionError.recognitionUnavailable
        }
        try file.read(into: buffer)
        guard let channel = buffer.floatChannelData?[0] else { throw VoiceTranscriptionError.recognitionUnavailable }
        return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
    }

    private static func recognize(_ samples: [Float], modelPath: String, code: String) throws -> String {
        var message = [CChar](repeating: 0, count: 256)
        guard let models = tinyasr_load_file(modelPath, &message, message.count) else { throw failure(message) }
        defer { tinyasr_free(models) }
        guard let recording = tinyasr_file_new(models, code, 0, &message, message.count) else { throw failure(message) }
        defer { tinyasr_file_free(recording) }
        if code == "uk" { tinyasr_file_set_context(recording, "злотих злоті злотий грошів", nil, nil, 0) }
        let padded = silence + samples + silence
        tinyasr_file_push(recording, padded, padded.count)
        tinyasr_file_finish(recording)
        var words: [String] = []
        while let json = tinyasr_file_next(recording) {
            words += try JSONDecoder().decode([Piece].self, from: Data(String(cString: json).utf8)).map(\.text)
        }
        return words.joined(separator: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func failure(_ message: [CChar]) -> VoiceTranscriptionError {
        .engineUnavailable("tinyASR: " + String(cString: message))
    }

    private struct Piece: Decodable { let text: String }
}

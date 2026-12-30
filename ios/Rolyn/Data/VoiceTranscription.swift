import Foundation

enum VoiceTranscriptionEngine: String, Sendable {
    case appleSpeechAnalyzer
    case whisper
}

struct VoiceLanguage: Hashable, Identifiable, Sendable {
    let rawValue: String

    init?(rawValue: String) {
        guard !rawValue.isEmpty, !Self.isExcluded(rawValue) else { return nil }
        self.rawValue = rawValue
    }

    private init(trusted rawValue: String) { self.rawValue = rawValue }

    static let english = VoiceLanguage(trusted: "en-US")

    var id: String { rawValue }
    var locale: Locale { Locale(identifier: rawValue) }
    var title: String { Locale.current.localizedString(forIdentifier: rawValue) ?? rawValue }
    var whisperCode: String { locale.language.languageCode?.identifier ?? "en" }

    static var preferred: VoiceLanguage {
        Locale.preferredLanguages.lazy.compactMap(VoiceLanguage.init(rawValue:)).first ?? .english
    }

    static func isExcluded(_ identifier: String) -> Bool {
        Locale(identifier: identifier).language.languageCode?.identifier == "ru"
    }
}

struct VoiceTranscript: Sendable {
    let text: String
    let engine: VoiceTranscriptionEngine
    let language: VoiceLanguage
}

struct VoiceCaptureResult: Sendable {
    let transcript: String
    let language: VoiceLanguage
    let amount: Decimal?
    let merchant: String?
}

enum VoiceTranscriptionError: LocalizedError {
    case microphoneDenied
    case speechDenied
    case recorderUnavailable
    case emptyTranscript
    case recognitionUnavailable
    case engineUnavailable(String)
    case onDeviceLanguageUnavailable(VoiceLanguage)

    var errorDescription: String? {
        switch self {
        case .microphoneDenied:
            return "No microphone access. Enable it in Settings → Rolyn → Microphone."
        case .speechDenied:
            return "No speech recognition access. Enable it in Settings → Rolyn → Speech Recognition."
        case .recorderUnavailable:
            return "Couldn't start recording. Check the microphone and try again."
        case .emptyTranscript:
            return "Nothing was recognized. Say the phrase again, a little closer to the microphone."
        case .recognitionUnavailable:
            return "Couldn't process the recording. On first run, connect to the internet so on-device recognition can be prepared."
        case .engineUnavailable(let message):
            return message
        case .onDeviceLanguageUnavailable(let language):
            return "Apple Speech has no on-device model for "
                + language.title
                + "."
        }
    }
}

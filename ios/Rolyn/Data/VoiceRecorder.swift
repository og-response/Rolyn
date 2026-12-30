import AVFAudio
import Observation

@MainActor
@Observable
final class VoiceRecorder {
    private(set) var isRecording = false

    private var recorder: AVAudioRecorder?
    private var recordingURL: URL?

    func start() async throws {
        guard !isRecording else { return }
        guard await requestMicrophonePermission() else {
            throw VoiceTranscriptionError.microphoneDenied
        }

        // Activating the session blocks; off the main thread it does not stall the UI.
        try await Self.activateRecordingSession()

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Rolyn-voice-\(UUID().uuidString)")
            .appendingPathExtension("wav")
        let settings: [String: Any] = [
            // Lossless mono PCM avoids AAC encoder delay and compression on the
            // very short phrases used for expense entry.
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]

        do {
            let newRecorder = try AVAudioRecorder(url: url, settings: settings)
            newRecorder.prepareToRecord()
            guard newRecorder.record() else {
                throw VoiceTranscriptionError.recorderUnavailable
            }
            recorder = newRecorder
            recordingURL = url
            isRecording = true
        } catch {
            deactivateAudioSession()
            throw error
        }
    }

    func stop() throws -> URL {
        guard let recorder, let recordingURL else {
            throw VoiceTranscriptionError.recorderUnavailable
        }
        recorder.stop()
        self.recorder = nil
        self.recordingURL = nil
        isRecording = false
        deactivateAudioSession()

        guard FileManager.default.fileExists(atPath: recordingURL.path) else {
            throw VoiceTranscriptionError.recorderUnavailable
        }
        return recordingURL
    }

    func cancel() {
        recorder?.stop()
        recorder = nil
        isRecording = false
        deactivateAudioSession()
        if let recordingURL {
            try? FileManager.default.removeItem(at: recordingURL)
        }
        recordingURL = nil
    }

    private func requestMicrophonePermission() async -> Bool {
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            return true
        case .denied:
            return false
        case .undetermined:
            return await withCheckedContinuation { continuation in
                AVAudioApplication.requestRecordPermission { granted in
                    continuation.resume(returning: granted)
                }
            }
        @unknown default:
            return false
        }
    }

    private static func activateRecordingSession() async throws {
        try await Task.detached(priority: .userInitiated) {
            let session = AVAudioSession.sharedInstance()
            // The default recording mode keeps the mic processing intended for
            // voice (measurement mode disables it, hurting quiet speech).
            try session.setCategory(.record, mode: .default, options: [.duckOthers])
            try session.setActive(true, options: [])
        }.value
    }

    private func deactivateAudioSession() {
        Task.detached(priority: .utility) {
            try? AVAudioSession.sharedInstance().setActive(
                false,
                options: .notifyOthersOnDeactivation
            )
        }
    }
}

import AVFoundation
import Speech

struct AppleVoiceTranscriber {
    func transcribe(
        audioURL: URL,
        language: VoiceLanguage,
        contextualStrings: [String]
    ) async throws -> VoiceTranscript {
        if VoiceLanguageModels.usesTinyASR {
            return try await TinyVoiceTranscriber().transcribe(audioURL: audioURL, language: language)
        }
        try await requestSpeechAuthorization()

        if #available(iOS 26.0, *) {
            var analyzerError: Error?

            if let locale = await SpeechTranscriber.supportedLocale(
                equivalentTo: language.locale
            ) {
                do {
                    return try await transcribeWithSpeechAnalyzer(
                        audioURL: audioURL,
                        language: language,
                        locale: locale,
                        contextualStrings: contextualStrings
                    )
                } catch {
                    analyzerError = error
                }
            }

            if let locale = await DictationTranscriber.supportedLocale(
                equivalentTo: language.locale
            ) {
                do {
                    return try await transcribeWithDictationAnalyzer(
                        audioURL: audioURL,
                        language: language,
                        locale: locale,
                        contextualStrings: contextualStrings
                    )
                } catch {
                    analyzerError = error
                }
            }

            do {
                return try await transcribeWithLegacySpeech(
                    audioURL: audioURL,
                    language: language,
                    contextualStrings: contextualStrings
                )
            } catch {
                throw analyzerError ?? error
            }
        }
        return try await transcribeWithLegacySpeech(
            audioURL: audioURL,
            language: language,
            contextualStrings: contextualStrings
        )
    }

    private func requestSpeechAuthorization() async throws {
        let status = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
        guard status == .authorized else {
            throw VoiceTranscriptionError.speechDenied
        }
    }

    @available(iOS 26.0, *)
    private func transcribeWithSpeechAnalyzer(
        audioURL: URL,
        language: VoiceLanguage,
        locale: Locale,
        contextualStrings: [String]
    ) async throws -> VoiceTranscript {
        guard SpeechTranscriber.isAvailable else {
            throw VoiceTranscriptionError.engineUnavailable(
                "Apple SpeechAnalyzer is currently unavailable on this device."
            )
        }

        let transcriber = SpeechTranscriber(
            locale: locale,
            preset: .transcriptionWithAlternatives
        )
        return try await transcribe(
            using: transcriber,
            audioURL: audioURL,
            language: language,
            contextualStrings: contextualStrings,
            choices: { result in
                [String(result.text.characters)]
                    + result.alternatives.map { String($0.characters) }
            }
        )
    }

    @available(iOS 26.0, *)
    private func transcribeWithDictationAnalyzer(
        audioURL: URL,
        language: VoiceLanguage,
        locale: Locale,
        contextualStrings: [String]
    ) async throws -> VoiceTranscript {
        let transcriber = DictationTranscriber(locale: locale, preset: .phrase)
        return try await transcribe(
            using: transcriber,
            audioURL: audioURL,
            language: language,
            contextualStrings: contextualStrings,
            choices: { result in
                [String(result.text.characters)]
                    + result.alternatives.map { String($0.characters) }
            }
        )
    }

    @available(iOS 26.0, *)
    private func transcribe<Module: SpeechModule>(
        using transcriber: Module,
        audioURL: URL,
        language: VoiceLanguage,
        contextualStrings: [String],
        choices: @escaping @Sendable (Module.Result) -> [String]
    ) async throws -> VoiceTranscript {
        let modules: [any SpeechModule] = [transcriber]
        let status = await AssetInventory.status(forModules: modules)
        guard status != .unsupported else {
            throw VoiceTranscriptionError.onDeviceLanguageUnavailable(language)
        }
        if status != .installed,
           let request = try await AssetInventory.assetInstallationRequest(supporting: modules) {
            try await request.downloadAndInstall()
        }

        let context = AnalysisContext()
        context.contextualStrings[.general] = Array(contextualStrings.prefix(100))
        let choicesTask = Task { () throws -> [[String]] in
            var segments = SpeechSegments()
            for try await result in transcriber.results {
                segments.add(choices(result), range: result.range, isFinal: result.isFinal)
            }
            return segments.choices
        }

        do {
            let audioFile = try AVAudioFile(forReading: audioURL)
            let analyzer = try await SpeechAnalyzer(
                inputAudioFile: audioFile,
                modules: modules,
                analysisContext: context,
                finishAfterFile: true
            )
            _ = analyzer
        } catch {
            choicesTask.cancel()
            throw error
        }

        let text = try bestTranscript(
            from: try await choicesTask.value,
            language: language
        )
        return VoiceTranscript(
            text: text,
            engine: .appleSpeechAnalyzer,
            language: language
        )
    }

    private func transcribeWithLegacySpeech(
        audioURL: URL,
        language: VoiceLanguage,
        contextualStrings: [String]
    ) async throws -> VoiceTranscript {
        guard let recognizer = SFSpeechRecognizer(locale: language.locale),
              recognizer.isAvailable else {
            throw VoiceTranscriptionError.engineUnavailable(
                "Apple Speech is unavailable for "
                    + language.title
                    + " on this device."
            )
        }
        guard recognizer.supportsOnDeviceRecognition else {
            throw VoiceTranscriptionError.onDeviceLanguageUnavailable(language)
        }

        let request = SFSpeechURLRecognitionRequest(url: audioURL)
        request.shouldReportPartialResults = false
        request.requiresOnDeviceRecognition = true
        request.taskHint = .dictation
        request.contextualStrings = Array(contextualStrings.prefix(100))

        let text: String = try await withCheckedThrowingContinuation {
            (continuation: CheckedContinuation<String, Error>) in
            var task: SFSpeechRecognitionTask?
            task = recognizer.recognitionTask(with: request) { result, error in
                if let error {
                    task?.cancel()
                    continuation.resume(throwing: error)
                } else if let result, result.isFinal {
                    continuation.resume(returning: result.bestTranscription.formattedString)
                }
            }
        }
        return VoiceTranscript(
            text: try nonEmpty(text),
            engine: .appleSpeechAnalyzer,
            language: language
        )
    }

    private func nonEmpty(_ text: String) throws -> String {
        let normalized = text
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        guard !normalized.isEmpty else { throw VoiceTranscriptionError.emptyTranscript }
        return normalized
    }

    private func bestTranscript(
        from segmentChoices: [[String]],
        language: VoiceLanguage
    ) throws -> String {
        guard !segmentChoices.isEmpty else {
            throw VoiceTranscriptionError.emptyTranscript
        }

        var candidates = [join(segmentChoices.map { $0.first ?? "" })]
        let alternativeCount = min(
            3,
            segmentChoices.map { max(0, $0.count - 1) }.max() ?? 0
        )
        for index in 0..<alternativeCount {
            candidates.append(join(segmentChoices.map { choices in
                let alternativeIndex = index + 1
                return choices.indices.contains(alternativeIndex)
                    ? choices[alternativeIndex]
                    : (choices.first ?? "")
            }))
        }

        let usable = candidates.filter { !$0.isEmpty }
        guard var best = usable.first else {
            throw VoiceTranscriptionError.emptyTranscript
        }
        var bestScore = expenseScore(best, language: language)
        for candidate in usable.dropFirst() {
            let score = expenseScore(candidate, language: language)
            if score > bestScore {
                best = candidate
                bestScore = score
            }
        }
        return try nonEmpty(best)
    }

    private func join(_ segments: [String]) -> String {
        segments
            .joined(separator: " ")
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    private func expenseScore(_ text: String, language: VoiceLanguage) -> Int {
        (text.contains(where: \.isNumber) ? 100 : 0) + min(text.count, 30)
    }
}

struct SpeechSegments {
    private var segments: [(choices: [String], range: CMTimeRange, isFinal: Bool)] = []

    var choices: [[String]] { segments.map(\.choices) }

    mutating func add(_ choices: [String], range: CMTimeRange, isFinal: Bool) {
        segments.removeAll { !$0.isFinal && !$0.range.intersection(range).isEmpty }
        segments.append((choices, range, isFinal))
    }
}

enum VoiceLanguageModels {
    static var usesTinyASR: Bool {
        guard #available(iOS 26.0, macCatalyst 26.0, *) else { return true }
        return ProcessInfo.processInfo.arguments.contains("--ui-testing")
            && UserDefaults.standard.bool(forKey: "olynTinyVoiceInTests")
    }

    static var selected: VoiceLanguage {
        resolved(UserDefaults.standard.string(forKey: "olynVoiceLanguage"))
    }

    static func resolved(_ code: String?, usesTinyASR: Bool = Self.usesTinyASR) -> VoiceLanguage {
        let wanted = code.flatMap(VoiceLanguage.init(rawValue:)) ?? .preferred
        guard usesTinyASR else { return wanted }
        let languageCode = wanted.locale.language.languageCode
        return TinyVoiceModel.languages.first { $0.locale.language.languageCode == languageCode } ?? .english
    }

    static var modelToDownload: TinyVoiceModel? {
        guard usesTinyASR, let model = TinyVoiceModel(selected), !model.isInstalled() else { return nil }
        return model
    }

    static func available() async -> [VoiceLanguage] {
        guard !usesTinyASR, #available(iOS 26.0, macCatalyst 26.0, *) else { return TinyVoiceModel.languages }
        let identifiers = await DictationTranscriber.supportedLocales.map { $0.identifier(.bcp47) }
        let languages = Set(identifiers.compactMap(VoiceLanguage.init(rawValue:)))
        return languages.sorted { $0.title.localizedCompare($1.title) == .orderedAscending }
    }

    @available(iOS 26.0, macCatalyst 26.0, *)
    private static func modules(_ language: VoiceLanguage) async -> [any SpeechModule] {
        var modules: [any SpeechModule] = []
        if let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language.locale) {
            modules.append(SpeechTranscriber(locale: locale, preset: .transcription))
        }
        if let locale = await DictationTranscriber.supportedLocale(equivalentTo: language.locale) {
            modules.append(DictationTranscriber(locale: locale, preset: .phrase))
        }
        return modules
    }

    static func isInstalled(_ language: VoiceLanguage) async -> Bool? {
        guard !usesTinyASR, #available(iOS 26.0, macCatalyst 26.0, *) else { return TinyVoiceModel(language)?.isInstalled() }
        let modules = await modules(language)
        guard !modules.isEmpty else { return nil }
        return await AssetInventory.status(forModules: modules) == .installed
    }

    static func install(_ language: VoiceLanguage) async throws {
        guard !usesTinyASR, #available(iOS 26.0, macCatalyst 26.0, *) else {
            try await TinyVoiceModel(language)?.install()
            return
        }
        let modules = await modules(language)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: modules) {
            try await request.downloadAndInstall()
        }
    }
}

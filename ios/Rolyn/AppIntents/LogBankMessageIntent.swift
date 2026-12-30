import AppIntents
import Foundation

struct LogBankMessageIntent: AppIntent {
    static var title: LocalizedStringResource = "Log Bank Message"
    static var description = IntentDescription(
        "Olyn reads a bank SMS or notification text and saves each payment, BLIK, transfer or salary in it. In a Message automation, set Text to Shortcut Input."
    )
    static var openAppWhenRun = false

    @Parameter(title: "Text", default: "") var text: String

    static var parameterSummary: some ParameterSummary {
        Summary("Log bank message \(\.$text)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard #available(iOS 27.0, *) else { throw BankMessageNeedsNewerSystem() }
        let deps = AppDependencies.shared
        let settings = AppSettings.shared
        let reply = try await BankMessageRecorder.live(deps: deps, settings: settings).record(text)
        return .result(dialog: IntentDialog(stringLiteral: reply))
    }
}

struct BankMessageNeedsNewerSystem: LocalizedError {
    var errorDescription: String? { "Reading bank messages needs iOS 27 or later." }
}

@available(iOS 27.0, *)
@MainActor
struct BankMessageRecorder {
    enum Failure: Error, LocalizedError {
        case empty, noModel, needsClaudeConsent

        var errorDescription: String? {
            switch self {
            case .empty: "Rolyn received no text. In the automation, set Text to Shortcut Input."
            case .noModel: "Apple Intelligence is off and today's Claude messages are used up."
            case .needsClaudeConsent: "Apple Intelligence is off. Open Olyn in Rolyn and allow Claude answers first."
            }
        }
    }

    var onDevice: ClaudeAssistant?
    var claude: ClaudeAssistant?
    var quota: ClaudeQuota?
    var claudeConsented = true

    func record(_ text: String) async throws -> String {
        guard text.components(separatedBy: .newlines).contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else {
            throw Failure.empty
        }
        let lines = BankBalance.removed(from: text).components(separatedBy: .newlines)
        let message = OlynScreenshot.message(from: lines)
        if let onDevice { return try await onDevice.answer(message).text }
        guard claudeConsented else { throw Failure.needsClaudeConsent }
        guard let claude, (quota?.remaining() ?? 1) > 0 else { throw Failure.noModel }
        let reply = try await claude.answer(message)
        quota?.consume()
        return reply.text
    }

    static func live(deps: AppDependencies, settings: AppSettings) -> Self {
        let save: AssistantTools.Saver = { operation in
            try await BankCapture.live(source: .bankMessage, settings: settings).save(operation) {
                try await deps.recordOlynExpense($0, id: UUID(), settings: settings, destination: WalletRoutingStore.load(),
                                                 categorizesMerchant: true, stillInScope: { true })
            }
        }
        let load: AssistantTools.Loader = { history in
            try await AssistantContext.load(deps: deps, settings: settings, history: history)
        }
        return Self(
            onDevice: ClaudeAssistant.onDeviceAvailable ? ClaudeAssistant(engine: .onDevice, save: save, loadContext: load) : nil,
            claude: ClaudeAssistant(engine: .claude, save: save, loadContext: load),
            quota: ClaudeQuota(),
            claudeConsented: OlynClaudeConsent.granted()
        )
    }
}

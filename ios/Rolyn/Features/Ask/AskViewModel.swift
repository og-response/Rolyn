import Foundation
import Observation

struct AssistantMessage: Identifiable, Sendable {
    enum Role: Sendable, Equatable { case user, assistant }
    let id = UUID()
    let role: Role
    let text: String
}

@MainActor
protocol AssistantResponding {
    func respond(to question: String, context: AssistantContext, history: [AssistantMessage]) async throws -> String
}

/// A conversation lives only while Ask is open. Every request reads a fresh,
/// immutable snapshot; a scope change invalidates in-flight work and consent.
@MainActor
@Observable
final class AskViewModel {
    static let questionLimit = 2_000
    private(set) var messages: [AssistantMessage] = []
    private(set) var isSending = false
    private(set) var errorText: String?
    private(set) var snapshotDate: Date?
    var draft = ""
    var sharingEnabled = false

    private let loadContext: () async throws -> AssistantContext
    private let scopeIdentity: () -> String
    private let responder: any AssistantResponding
    @ObservationIgnored private var generation: UInt64 = 0
    @ObservationIgnored private var request: Task<Void, Never>?

    init(loadContext: @escaping () async throws -> AssistantContext,
         scopeIdentity: @escaping () -> String, responder: any AssistantResponding) {
        self.loadContext = loadContext
        self.scopeIdentity = scopeIdentity
        self.responder = responder
    }

    var canSend: Bool {
        sharingEnabled && !isSending && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && draft.count <= Self.questionLimit
    }

    func send() {
        guard canSend else { return }
        let question = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let scope = scopeIdentity()
        generation &+= 1
        let token = generation
        let history = Array(messages.suffix(6))
        draft = ""
        errorText = nil
        isSending = true
        messages.append(AssistantMessage(role: .user, text: question))
        request = Task { [weak self] in
            guard let self else { return }
            do {
                let context = try await loadContext()
                try Task.checkCancellation()
                guard token == generation, scope == scopeIdentity(), sharingEnabled else {
                    if token == generation { reset(revokeConsent: true) }
                    return
                }
                let response = try await responder.respond(to: question, context: context, history: history)
                try Task.checkCancellation()
                guard token == generation, scope == scopeIdentity(), sharingEnabled else {
                    if token == generation { reset(revokeConsent: true) }
                    return
                }
                snapshotDate = context.snapshotDate
                messages.append(AssistantMessage(role: .assistant, text: response))
            } catch {
                guard token == generation else { return }
                if scope != scopeIdentity() { reset(revokeConsent: true); return }
                if !(error is CancellationError) {
                    errorText = (error as? AssistantFailure)?.errorDescription
                        ?? "Could not answer this question. Check your connection and try again."
                    if draft.isEmpty { draft = question }
                    if messages.last?.role == .user { messages.removeLast() }
                }
            }
            if token == generation { isSending = false; request = nil }
        }
    }

    func stop() {
        generation &+= 1
        request?.cancel()
        request = nil
        isSending = false
        if messages.last?.role == .user {
            let question = messages.removeLast().text
            if draft.isEmpty { draft = question }
        }
    }

    func reset(revokeConsent: Bool = false) {
        stop()
        messages = []
        draft = ""
        errorText = nil
        snapshotDate = nil
        if revokeConsent { sharingEnabled = false }
    }
}

enum AssistantFailure: LocalizedError {
    case unsupportedDevice, authentication, unavailable, emptyResponse

    var errorDescription: String? {
        switch self {
        case .unsupportedDevice:
            "Ask needs a supported physical device running iOS 27 or macOS 27. App Attest is unavailable in the Simulator."
        case .authentication:
            "Claude could not verify this app. Check your connection and try again. If it continues, the app integration needs attention."
        case .unavailable:
            "Claude could not complete the request. Try again later; the app integration may need available API credits."
        case .emptyResponse:
            "Claude returned no answer. Try asking a shorter question."
        }
    }
}

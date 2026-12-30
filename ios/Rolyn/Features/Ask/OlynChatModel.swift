import Foundation
import Observation

@MainActor
@Observable
final class OlynChatModel {
    struct Message: Identifiable, Equatable {
        enum Content: Equatable {
            case user(String)
            case reply(String)
            case analysis(OlynAnalysis)
            case claudeInsight(String)
            case deviceInsight(String)
            case chart(OlynChart)
            case saved(OlynExpenseReceipt)
        }

        let id = UUID()
        let content: Content
        var language: OlynLanguage = .english
    }

    enum AnswerRoute: Equatable {
        case idle, local, waiting, claude, onDevice, checked, unavailable
    }

    static let inputLimit = 500
    static let scopeReply = OlynLanguage.english.scopeReply

    var draft = ""
    private(set) var messages: [Message] = []
    private(set) var busy = false
    private(set) var errorText: String?
    private(set) var claudeEnabled: Bool
    private(set) var route: AnswerRoute = .idle
    private(set) var claudeFailure: String?
    private(set) var language = OlynLanguage.preferred
    private(set) var claudeRemaining: Int?

    private let scopeIdentity: () -> String
    private let loadContext: (OlynRequest.HistoryWindow?) async throws -> AssistantContext
    private let saveExpense: (OlynRequest.Expense, UUID, @MainActor () -> Bool) async throws -> OlynExpenseReceipt
    private let askClaude: ((String) async throws -> OlynClaudeReply)?
    private let resetClaude: () -> Void
    private let askOnDevice: ((String) async throws -> OlynClaudeReply)?
    private let resetOnDevice: () -> Void
    private let quota: ClaudeQuota?
    @ObservationIgnored private var currentTask: Task<Void, Never>?
    @ObservationIgnored private var generation: UInt64 = 0
    @ObservationIgnored private var lastMetric: OlynRequest.PeriodMetric?

    init(
        scopeIdentity: @escaping () -> String,
        loadContext: @escaping (OlynRequest.HistoryWindow?) async throws -> AssistantContext,
        saveExpense: @escaping (OlynRequest.Expense, UUID, @MainActor () -> Bool) async throws -> OlynExpenseReceipt,
        askClaude: ((String) async throws -> OlynClaudeReply)? = nil,
        resetClaude: @escaping () -> Void = {},
        claudeEnabled: Bool = true,
        askOnDevice: ((String) async throws -> OlynClaudeReply)? = nil,
        resetOnDevice: @escaping () -> Void = {},
        quota: ClaudeQuota? = nil
    ) {
        self.askOnDevice = askOnDevice
        self.resetOnDevice = resetOnDevice
        self.quota = quota
        self.claudeRemaining = quota?.remaining()
        self.scopeIdentity = scopeIdentity
        self.loadContext = loadContext
        self.saveExpense = saveExpense
        self.askClaude = askClaude
        self.resetClaude = resetClaude
        self.claudeEnabled = claudeEnabled && askClaude != nil
    }

    var hasClaude: Bool { askClaude != nil }

    var canSend: Bool {
        (!busy || route == .waiting) && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && draft.count <= Self.inputLimit
    }

    var pendingExpense: OlynRequest.Expense? { pendingExpenses.first }

    var pendingExpenses: [OlynRequest.Expense] {
        guard canSend else { return [] }
        return switch OlynRequest.interpret(draft, fallback: language).request {
        case let .expense(expense): [expense]
        case let .expenses(list): list
        default: []
        }
    }

    func send(claudeAllowed: Bool = true) {
        guard canSend else { return }
        if route == .waiting {
            generation &+= 1
            currentTask?.cancel()
            currentTask = nil
            busy = false
        }
        let input = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        draft = ""
        errorText = nil
        claudeFailure = nil
        route = .local
        let interpreted = OlynRequest.interpret(input, fallback: language)
        let language = interpreted.language
        self.language = language
        let userMessage = Message(content: .user(input), language: language)
        messages.append(userMessage)
        let request: OlynRequest = if let lastMetric, OlynRequest.isPreviousFollowUp(input) {
            .question(.previousMetric(lastMetric))
        } else {
            interpreted.request
        }
        if request.savesOperations {
            answerLocally(request, input: input, userMessage: userMessage, language: language)
        } else {
            answerWithModels(engines(claudeAllowed: claudeAllowed), request: request, input: input, userMessage: userMessage, language: language)
        }
    }

    private enum Engine { case claude, onDevice }

    private func engines(claudeAllowed: Bool) -> [Engine] {
        claudeRemaining = quota?.remaining()
        var engines: [Engine] = []
        if claudeAllowed, claudeEnabled, askClaude != nil, claudeRemaining != 0 { engines.append(.claude) }
        if askOnDevice != nil { engines.append(.onDevice) }
        return engines
    }

    var claudeLimitReached: Bool { claudeEnabled && claudeRemaining == 0 }

    var remainingSuffix: String {
        guard claudeEnabled, let claudeRemaining else { return "" }
        return " · \(claudeRemaining)/\(ClaudeQuota.dailyLimit)"
    }

    private func answerWithModels(
        _ engines: [Engine], request: OlynRequest, input: String, userMessage: Message, language: OlynLanguage
    ) {
        guard let engine = engines.first,
              let ask = engine == .claude ? askClaude : askOnDevice else {
            answerLocally(request, input: input, userMessage: userMessage, language: language)
            if claudeFailure != nil { route = .unavailable }
            return
        }
        let scope = scopeIdentity()
        generation &+= 1
        let token = generation
        busy = true
        route = .waiting
        currentTask = Task { [weak self] in
            guard let self else { return }
            do {
                let reply = try await ask(input)
                guard token == generation else { return }
                busy = false
                currentTask = nil
                guard scope == scopeIdentity(), !Task.isCancelled else { route = .idle; return }
                let text: Message.Content = engine == .claude ? .claudeInsight(reply.text) : .deviceInsight(reply.text)
                messages.append(.init(content: text, language: language))
                messages += reply.charts.map { .init(content: .chart($0), language: language) }
                messages += reply.receipts.map { .init(content: .saved($0), language: language) }
                if engine == .claude {
                    quota?.consume()
                    claudeRemaining = quota?.remaining()
                    claudeFailure = nil
                    route = .claude
                } else {
                    route = .onDevice
                }
            } catch {
                guard token == generation else { return }
                busy = false
                currentTask = nil
                guard scope == scopeIdentity(), !(error is CancellationError) else { route = .idle; return }
                if engine == .claude { claudeFailure = String(describing: error) }
                answerWithModels(Array(engines.dropFirst()), request: request, input: input,
                                 userMessage: userMessage, language: language)
            }
        }
    }

    private func answerLocally(_ request: OlynRequest, input: String, userMessage: Message, language: OlynLanguage) {
        switch request {
        case .unsupported:
            messages.append(.init(content: .reply(language.scopeReply)))
            return
        case .invalidExpense:
            messages.append(.init(content: .reply(language.expenseFormatReply)))
            return
        case .question(.help):
            messages.append(.init(content: .reply(language.scopeReply + " " + language.analysisExample + ".")))
            return
        case .question(.guide(let topic)):
            messages.append(.init(content: .reply(topic.reply(in: language))))
            return
        default:
            break
        }

        let scope = scopeIdentity()
        generation &+= 1
        let token = generation
        busy = true
        currentTask = Task { [weak self] in
            guard let self else { return }
            @MainActor func isCurrent() -> Bool { token == generation && scope == scopeIdentity() }
            defer {
                if token == generation {
                    busy = false
                    if route == .waiting { route = .local }
                    currentTask = nil
                }
            }
            do {
                try Task.checkCancellation()
                guard isCurrent() else { return }
                switch request {
                case let .expense(expense):
                    let receipt = try await saveExpense(expense, userMessage.id, isCurrent)
                    guard isCurrent(), !Task.isCancelled else { return }
                    messages.append(.init(content: .saved(receipt), language: language))
                case let .expenses(list):
                    for (index, expense) in list.enumerated() {
                        let receipt = try await saveExpense(expense, index == 0 ? userMessage.id : UUID(), isCurrent)
                        guard isCurrent(), !Task.isCancelled else { return }
                        messages.append(.init(content: .saved(receipt), language: language))
                    }
                case let .question(question):
                    let context = try await loadContext(question.historyWindow)
                    guard isCurrent(), !Task.isCancelled else { return }
                    let content: Message.Content
                    if case let .analysis(period, language) = question {
                        let result = try context.olynAnalysis(period: period, language: language)
                        content = result.reports.isEmpty ? .reply(result.empty) : .analysis(result)
                    } else {
                        content = .reply(try context.olynReply(to: question, language: language))
                    }
                    messages.append(.init(content: content))
                    lastMetric = switch question {
                    case .spending: .spending
                    case .topSpending: .topSpending
                    case .income: .income
                    case .previousMetric(let metric), .historicalMetric(let metric, _): metric
                    default: nil
                    }
                default:
                    return
                }
            } catch {
                guard isCurrent(), !(error is CancellationError) else { return }
                if messages.last?.id == userMessage.id {
                    messages.removeLast()
                    if draft.isEmpty { draft = input }
                }
                errorText = language.errorReply(for: error)
            }
        }
    }

    func setClaudeEnabled(_ enabled: Bool) {
        let enabled = enabled && askClaude != nil
        guard enabled != claudeEnabled else { return }
        claudeEnabled = enabled
        if !enabled, route == .waiting { currentTask?.cancel() }
        route = .idle
    }

    func reset() {
        generation &+= 1
        currentTask?.cancel()
        currentTask = nil
        busy = false
        route = .idle
        language = .preferred
        lastMetric = nil
        resetClaude()
        resetOnDevice()
        messages.removeAll()
        draft = ""
        errorText = nil
    }
}

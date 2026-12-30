import XCTest
@testable import Rolyn

@MainActor
final class AskViewModelTests: XCTestCase {
    private let snapshotDate = Date(timeIntervalSince1970: 1_795_000_000)

    func testOpeningAndEditingWithoutConsentDoesNotReadOrSendFinancialData() async {
        let responder = PendingResponder()
        var reads = 0
        let model = AskViewModel(loadContext: {
            reads += 1
            return self.context()
        }, scopeIdentity: { "personal/all" }, responder: responder)

        model.draft = "How is my budget?"
        model.send()
        await drainTasks()

        XCTAssertFalse(model.canSend)
        XCTAssertEqual(reads, 0)
        XCTAssertEqual(responder.questions, [])
        XCTAssertTrue(model.messages.isEmpty)

        model.sharingEnabled = true
        await drainTasks()
        XCTAssertTrue(model.canSend)
        XCTAssertEqual(reads, 0, "Enabling consent alone must not load a financial snapshot")
        XCTAssertEqual(responder.questions, [])
    }

    func testTwoImmediateSendsMakeOneRequestAndUseFreshSnapshot() async {
        let responder = PendingResponder()
        var reads = 0
        let model = AskViewModel(loadContext: {
            reads += 1
            return self.context()
        }, scopeIdentity: { "personal/all" }, responder: responder)
        model.sharingEnabled = true
        model.draft = "  What is my balance? \n"

        model.send()
        model.send()
        await waitUntil { responder.questions.count == 1 }

        XCTAssertTrue(model.isSending)
        XCTAssertFalse(model.canSend)
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(responder.questions, ["What is my balance?"])
        XCTAssertEqual(model.messages.map(\.text), ["What is my balance?"])

        responder.reply(at: 0, .success("No accounts are recorded."))
        await waitUntil { !model.isSending }
        XCTAssertEqual(model.messages.map(\.role), [.user, .assistant])
        XCTAssertEqual(model.messages.last?.text, "No accounts are recorded.")
        XCTAssertEqual(model.snapshotDate, snapshotDate)
    }

    func testCancelledLateReplyCannotOverwriteOrStopANewerQuestion() async {
        let responder = PendingResponder()
        let model = makeModel(responder: responder)
        model.draft = "First question"
        model.send()
        await waitUntil { responder.questions.count == 1 }

        model.stop()
        XCTAssertEqual(model.draft, "First question")
        XCTAssertTrue(model.messages.isEmpty)
        XCTAssertFalse(model.isSending)

        model.draft = "New question"
        model.send()
        await waitUntil { responder.questions.count == 2 }
        // The fake deliberately ignores cancellation, like a late transport reply.
        responder.reply(at: 0, .success("Stale first answer"))
        await drainTasks()
        XCTAssertTrue(model.isSending, "A cancelled request must not stop the newer request")
        XCTAssertEqual(model.messages.map(\.text), ["New question"])
        XCTAssertNil(model.snapshotDate)

        responder.reply(at: 1, .success("Current answer"))
        await waitUntil { !model.isSending }
        XCTAssertEqual(model.messages.map(\.text), ["New question", "Current answer"])
        XCTAssertNil(model.errorText)
    }

    func testScopeChangeWhileLoadingPreventsSendingPreviousScopeToResponder() async {
        let responder = PendingResponder()
        let loader = PendingContext()
        var scope = "personal/all"
        let model = AskViewModel(loadContext: { try await loader.load() },
                                 scopeIdentity: { scope }, responder: responder)
        model.sharingEnabled = true
        model.draft = "Summarize my spending"
        model.send()
        await waitUntil { loader.isWaiting }

        scope = "shared/account"
        loader.reply(context())
        await waitUntil { !model.isSending }

        XCTAssertEqual(responder.questions, [])
        XCTAssertFalse(model.sharingEnabled)
        XCTAssertTrue(model.messages.isEmpty)
        XCTAssertTrue(model.draft.isEmpty)
        XCTAssertNil(model.snapshotDate)
    }

    func testScopeChangeDuringResponseDiscardsAnswerAndRevokesConsent() async {
        let responder = PendingResponder()
        var scope = "personal/all"
        let model = AskViewModel(loadContext: { self.context() },
                                 scopeIdentity: { scope }, responder: responder)
        model.sharingEnabled = true
        model.draft = "Summarize my spending"
        model.send()
        await waitUntil { responder.questions.count == 1 }

        scope = "shared/account"
        responder.reply(at: 0, .success("Answer using the previous scope"))
        await waitUntil { !model.isSending }

        XCTAssertFalse(model.sharingEnabled)
        XCTAssertTrue(model.messages.isEmpty)
        XCTAssertNil(model.snapshotDate)
        XCTAssertNil(model.errorText)
    }

    func testTurningSharingOffClearsConversationAndRejectsLateReply() async {
        let responder = PendingResponder()
        let model = makeModel(responder: responder)
        model.draft = "Summarize my loan"
        model.send()
        await waitUntil { responder.questions.count == 1 }

        model.reset(revokeConsent: true)
        responder.reply(at: 0, .success("Late private answer"))
        await drainTasks()

        XCTAssertFalse(model.sharingEnabled)
        XCTAssertFalse(model.isSending)
        XCTAssertFalse(model.canSend)
        XCTAssertTrue(model.messages.isEmpty)
        XCTAssertTrue(model.draft.isEmpty)
        XCTAssertNil(model.snapshotDate)
        XCTAssertNil(model.errorText)
    }

    func testFailureRestoresDraftWithoutDuplicateQuestionAndAllowsRetry() async {
        let responder = PendingResponder()
        let model = makeModel(responder: responder)
        model.draft = "How are my budgets doing?"
        model.send()
        await waitUntil { responder.questions.count == 1 }
        responder.reply(at: 0, .failure(AssistantFailure.unavailable))
        await waitUntil { !model.isSending }

        XCTAssertEqual(model.draft, "How are my budgets doing?")
        XCTAssertEqual(model.errorText, AssistantFailure.unavailable.errorDescription)
        XCTAssertTrue(model.messages.isEmpty)
        XCTAssertTrue(model.canSend)

        model.send()
        await waitUntil { responder.questions.count == 2 }
        XCTAssertNil(model.errorText)
        XCTAssertTrue(responder.histories[1].isEmpty)
        responder.reply(at: 1, .success("There are no saved budgets."))
        await waitUntil { !model.isSending }

        XCTAssertEqual(model.messages.map(\.text), ["How are my budgets doing?", "There are no saved budgets."])
        XCTAssertTrue(model.draft.isEmpty)
    }

    func testFailedSnapshotDoesNotCallResponderAndRestoresQuestion() async {
        let responder = PendingResponder()
        let model = AskViewModel(loadContext: { throw SnapshotFailure() },
                                 scopeIdentity: { "personal/all" }, responder: responder)
        model.sharingEnabled = true
        model.draft = "What is my balance?"
        model.send()
        await waitUntil { !model.isSending }

        XCTAssertTrue(responder.questions.isEmpty)
        XCTAssertEqual(model.draft, "What is my balance?")
        XCTAssertNotNil(model.errorText)
        XCTAssertTrue(model.messages.isEmpty)
        XCTAssertNil(model.snapshotDate)
    }

    func testFailureAndCancellationPreserveTheNextUnsentDraft() async {
        let responder = PendingResponder()
        let model = makeModel(responder: responder)
        model.draft = "First question"
        model.send()
        await waitUntil { responder.questions.count == 1 }

        model.draft = "A new question typed while waiting"
        responder.reply(at: 0, .failure(AssistantFailure.unavailable))
        await waitUntil { !model.isSending }
        XCTAssertEqual(model.draft, "A new question typed while waiting")
        XCTAssertTrue(model.messages.isEmpty)
        XCTAssertTrue(model.canSend)

        model.send()
        await waitUntil { responder.questions.count == 2 }
        model.draft = "Another draft typed before stopping"
        model.stop()
        XCTAssertEqual(model.draft, "Another draft typed before stopping")
        XCTAssertTrue(model.messages.isEmpty)
        XCTAssertFalse(model.isSending)

        responder.reply(at: 1, .success("A late cancelled answer"))
        await drainTasks()
        XCTAssertEqual(model.draft, "Another draft typed before stopping")
        XCTAssertTrue(model.messages.isEmpty)
        XCTAssertNil(model.errorText)
    }

    func testEmptyAndOverlongQuestionsCannotStartARequest() async {
        let responder = PendingResponder()
        let model = makeModel(responder: responder)
        model.draft = " \n\t "
        XCTAssertFalse(model.canSend)
        model.send()
        model.draft = String(repeating: "x", count: AskViewModel.questionLimit + 1)
        XCTAssertFalse(model.canSend)
        model.send()
        await drainTasks()

        XCTAssertTrue(responder.questions.isEmpty)
        XCTAssertTrue(model.messages.isEmpty)
        model.draft = String(repeating: "x", count: AskViewModel.questionLimit)
        XCTAssertTrue(model.canSend)
    }

    private func makeModel(responder: PendingResponder) -> AskViewModel {
        let model = AskViewModel(loadContext: { self.context() },
                                 scopeIdentity: { "personal/all" }, responder: responder)
        model.sharingEnabled = true
        return model
    }

    private func context() -> AssistantContext {
        AssistantContext.build(.init(
            workspace: Workspace(id: Workspace.defaultId, name: "Test workspace"),
            selectedAccountID: nil, accounts: [], transactions: [], loan: nil,
            cycles: [snapshotDate.addingTimeInterval(-86_400)...snapshotDate],
            now: snapshotDate, calendar: Calendar(identifier: .gregorian)
        ))
    }

    private func waitUntil(_ predicate: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !predicate(), ContinuousClock.now < deadline { await Task.yield() }
        XCTAssertTrue(predicate(), "Expected asynchronous state was not reached", file: file, line: line)
    }

    private func drainTasks() async {
        for _ in 0..<20 { await Task.yield() }
    }

    private struct SnapshotFailure: Error {}

    private final class PendingContext {
        private var continuation: CheckedContinuation<AssistantContext, Error>?
        var isWaiting: Bool { continuation != nil }

        func load() async throws -> AssistantContext {
            try await withCheckedThrowingContinuation { continuation = $0 }
        }

        func reply(_ context: AssistantContext) {
            continuation?.resume(returning: context)
            continuation = nil
        }
    }

    private final class PendingResponder: AssistantResponding {
        private(set) var questions: [String] = []
        private(set) var histories: [[AssistantMessage]] = []
        private var continuations: [Int: CheckedContinuation<String, Error>] = [:]

        func respond(to question: String, context: AssistantContext, history: [AssistantMessage]) async throws -> String {
            let index = questions.count
            questions.append(question)
            histories.append(history)
            return try await withCheckedThrowingContinuation { continuations[index] = $0 }
        }

        func reply(at index: Int, _ result: Result<String, Error>) {
            continuations.removeValue(forKey: index)?.resume(with: result)
        }
    }
}

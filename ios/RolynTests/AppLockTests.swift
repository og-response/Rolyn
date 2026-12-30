import XCTest
@testable import Rolyn

@MainActor
final class AppLockTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_753_000_000)

    // The Face ID sheet is on screen until `reply` is called, like the real one.
    @MainActor
    private final class Prompt {
        private(set) var shown = 0
        private var pending: CheckedContinuation<Bool, Error>?

        func ask() async throws -> Bool {
            shown += 1
            return try await withCheckedThrowingContinuation { pending = $0 }
        }

        func waitUntilShown() async {
            while pending == nil { await Task.yield() }
        }

        func reply(_ result: Result<Bool, Error>) {
            pending?.resume(with: result)
            pending = nil
        }
    }

    private struct Rejected: Error {}

    private func makeLock(enabled: Bool = true) -> (AppLock, Prompt) {
        let prompt = Prompt()
        return (AppLock(isEnabled: { enabled }, authenticate: { try await prompt.ask() }), prompt)
    }

    private func unlockWithPrompt(_ lock: AppLock, _ prompt: Prompt, whileShown: () -> Void) async {
        let attempt = Task { await lock.unlock() }
        await prompt.waitUntilShown()
        whileShown()
        prompt.reply(.success(true))
        await attempt.value
    }

    func testOpensLockedWhenEnabled() {
        XCTAssertTrue(makeLock().0.isLocked)
        XCTAssertFalse(makeLock(enabled: false).0.isLocked)
    }

    func testTheReplyArrivingBeforeTheAppIsActiveDoesNotRelock() async {
        let (lock, prompt) = makeLock()
        await unlockWithPrompt(lock, prompt) { lock.didLeave(now: t0) }
        lock.didBecomeActive(now: t0.addingTimeInterval(0.4))

        XCTAssertFalse(lock.isLocked)
    }

    func testTheAppBecomingActiveBeforeTheReplyDoesNotRelock() async {
        let (lock, prompt) = makeLock()
        await unlockWithPrompt(lock, prompt) {
            lock.didLeave(now: t0)
            lock.didBecomeActive(now: t0.addingTimeInterval(0.4))
        }
        lock.didBecomeActive(now: t0.addingTimeInterval(0.5))

        XCTAssertFalse(lock.isLocked)
    }

    func testActivityAfterAnUnlockNeverLocksWithoutAnAbsence() async {
        let (lock, prompt) = makeLock()
        await unlockWithPrompt(lock, prompt) {}
        for step in 1...5 { lock.didBecomeActive(now: t0.addingTimeInterval(Double(step) * 300)) }

        XCTAssertFalse(lock.isLocked)
    }

    func testReturningAfterTheGracePeriodLocks() async {
        let (lock, prompt) = makeLock()
        await unlockWithPrompt(lock, prompt) {}

        lock.didLeave(now: t0)
        lock.didLeave(now: t0.addingTimeInterval(AppLockPolicy.graceSeconds + 5))
        lock.didBecomeActive(now: t0.addingTimeInterval(AppLockPolicy.graceSeconds + 5))

        XCTAssertTrue(lock.isLocked)
    }

    func testReturningWithinTheGracePeriodKeepsTheSessionOpen() async {
        let (lock, prompt) = makeLock()
        await unlockWithPrompt(lock, prompt) {}

        lock.didLeave(now: t0)
        lock.didLeave(now: t0.addingTimeInterval(5))
        lock.didBecomeActive(now: t0.addingTimeInterval(5))

        XCTAssertFalse(lock.isLocked)
    }

    func testEachAbsenceIsMeasuredFromItsOwnStart() async {
        let (lock, prompt) = makeLock()
        await unlockWithPrompt(lock, prompt) {}

        lock.didLeave(now: t0)
        lock.didBecomeActive(now: t0.addingTimeInterval(5))
        lock.didLeave(now: t0.addingTimeInterval(1_000))
        lock.didBecomeActive(now: t0.addingTimeInterval(1_005))

        XCTAssertFalse(lock.isLocked)
    }

    func testAskingTwiceWhileThePromptIsUpShowsOneSheet() async {
        let (lock, prompt) = makeLock()
        let first = Task { await lock.unlock() }
        await prompt.waitUntilShown()
        await lock.unlock()
        prompt.reply(.success(true))
        await first.value

        XCTAssertEqual(prompt.shown, 1)
        XCTAssertFalse(lock.isLocked)
    }

    func testAFailedAttemptStaysLockedAndAllowsAnotherTry() async {
        let (lock, prompt) = makeLock()
        let failed = Task { await lock.unlock() }
        await prompt.waitUntilShown()
        lock.didLeave(now: t0)
        prompt.reply(.failure(Rejected()))
        await failed.value
        lock.didBecomeActive(now: t0.addingTimeInterval(0.4))

        XCTAssertTrue(lock.isLocked)
        XCTAssertNotNil(lock.lastFailureMessage)

        await unlockWithPrompt(lock, prompt) {}
        XCTAssertFalse(lock.isLocked)
        XCTAssertNil(lock.lastFailureMessage)
        XCTAssertEqual(prompt.shown, 2)
    }

    func testADisabledLockNeverEngages() {
        let (lock, _) = makeLock(enabled: false)
        lock.didLeave(now: t0)
        lock.didBecomeActive(now: t0.addingTimeInterval(10_000))
        lock.lockNow()

        XCTAssertFalse(lock.isLocked)
    }
}

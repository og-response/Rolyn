import XCTest
@testable import Rolyn

/// The lock decides when money stops being readable, so both mistakes matter:
/// a lock that never engages, and one that engages while the user is still
/// clearly in the app.
final class AppLockPolicyTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_753_000_000)

    func testDisabledNeverLocks() {
        let policy = AppLockPolicy(isEnabled: false)

        XCTAssertFalse(policy.shouldLock(leftAt: nil, now: now))
        XCTAssertFalse(policy.shouldLock(leftAt: now.addingTimeInterval(-3_600), now: now))
    }

    /// No record of leaving means a cold start — the app opens locked.
    func testFirstLaunchLocks() {
        XCTAssertTrue(AppLockPolicy(isEnabled: true).shouldLock(leftAt: nil, now: now))
    }

    /// Glancing at a notification and coming straight back should not cost an
    /// unlock.
    func testShortAbsenceKeepsTheSessionOpen() {
        let policy = AppLockPolicy(isEnabled: true)
        let left = now.addingTimeInterval(-5)

        XCTAssertFalse(policy.shouldLock(leftAt: left, now: now))
    }

    func testAbsenceBeyondTheGracePeriodLocks() {
        let policy = AppLockPolicy(isEnabled: true)
        let left = now.addingTimeInterval(-AppLockPolicy.graceSeconds - 1)

        XCTAssertTrue(policy.shouldLock(leftAt: left, now: now))
    }

    /// Exactly at the boundary counts as away — the safer side of the line.
    func testTheBoundaryItselfLocks() {
        let policy = AppLockPolicy(isEnabled: true)
        let left = now.addingTimeInterval(-AppLockPolicy.graceSeconds)

        XCTAssertTrue(policy.shouldLock(leftAt: left, now: now))
    }
}

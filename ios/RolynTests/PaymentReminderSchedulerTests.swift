import XCTest
@testable import Rolyn

final class PaymentReminderSchedulerTests: XCTestCase {

    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        var comps = DateComponents()
        comps.year = y; comps.month = m; comps.day = d; comps.hour = h
        comps.timeZone = TimeZone(identifier: "Europe/Warsaw")
        return calendar.date(from: comps)!
    }

    @MainActor
    func testFiresAtNineOneLeadDayBeforeCharge() {
        let fire = PaymentReminderScheduler.fireDate(
            charge: date(2026, 10, 15),
            leadDays: 1,
            now: date(2026, 10, 1),
            calendar: calendar
        )
        XCTAssertEqual(fire, date(2026, 10, 14, 9))
    }

    @MainActor
    func testNilWhenReminderMomentAlreadyPassed() {
        let fire = PaymentReminderScheduler.fireDate(
            charge: date(2026, 10, 15),
            leadDays: 1,
            now: date(2026, 10, 20),
            calendar: calendar
        )
        XCTAssertNil(fire)
    }
}

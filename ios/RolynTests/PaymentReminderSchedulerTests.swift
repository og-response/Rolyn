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

    @MainActor
    func testReminderMovesToTheNextChargeWhenThisOneIsTooClose() {
        let cases: [(name: String, charge: Date, now: Date, expected: Date)] = [
            ("ahead", date(2026, 10, 20), date(2026, 10, 1), date(2026, 10, 20)),
            ("too close", date(2026, 10, 3), date(2026, 10, 1), date(2026, 11, 3)),
            ("reminder day, before nine", date(2026, 10, 6), date(2026, 10, 1, 8), date(2026, 10, 6)),
            ("reminder day, after nine", date(2026, 10, 6), date(2026, 10, 1, 10), date(2026, 11, 6)),
            ("first charge long ago", date(2026, 3, 20), date(2026, 10, 1), date(2026, 10, 20)),
        ]
        for item in cases {
            let reminder = PaymentReminderScheduler.nextReminder(
                for: ScheduledCharge(subscription(.monthly, on: item.charge), calendar: calendar),
                leadDays: 5, now: item.now, calendar: calendar
            )
            XCTAssertEqual(reminder?.charge, calendar.startOfDay(for: item.expected), item.name)
            XCTAssertEqual(
                reminder?.fire,
                PaymentReminderScheduler.fireDate(charge: item.expected, leadDays: 5, now: item.now, calendar: calendar),
                item.name
            )
        }
    }

    @MainActor
    func testYearlyReminderMovesToTheNextYear() {
        let reminder = PaymentReminderScheduler.nextReminder(
            for: ScheduledCharge(subscription(.yearly, on: date(2026, 10, 3)), calendar: calendar),
            leadDays: 5, now: date(2026, 10, 1), calendar: calendar
        )
        XCTAssertEqual(reminder?.charge, calendar.startOfDay(for: date(2027, 10, 3)))
    }

    private func subscription(_ cadence: Subscription.Cadence, on day: Date) -> Subscription {
        Subscription(
            name: "Sample", amount: Money(amountMinor: 1_000, currency: .usd), cadence: cadence,
            nextChargeDate: day, colorHex: 0x5A5AD6
        )
    }
}

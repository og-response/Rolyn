import XCTest
import SwiftData
@testable import Rolyn

final class RecurringIntegrationTests: XCTestCase {

    private func makeStore() throws -> RolynStore {
        let container = try DataStack.makeContainer(inMemory: true)
        return RolynStore(modelContainer: container)
    }

    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
        var comps = DateComponents()
        comps.year = y; comps.month = m; comps.day = d; comps.hour = 12
        comps.timeZone = TimeZone(identifier: "Europe/Warsaw")
        return calendar.date(from: comps)!
    }

    private func rule(day: Int, nextFire: Date, account: UUID) -> RecurringRule {
        RecurringRule(
            id: UUID(), name: "Rent",
            money: Money(amountMinor: 345_600, currency: .pln),
            kind: .expense, accountId: account, categoryId: nil, comment: "",
            schedule: .monthly(day: day), nextFireDate: nextFire
        )
    }

    func testRunRecurringCreatesTransactionsAndSummaries() async throws {
        let store = try makeStore()
        let account = UUID()
        try await store.save(rule(day: 10, nextFire: date(2025, 6, 10), account: account))

        let created = try await store.runRecurring(asOf: date(2025, 8, 15), calendar: calendar)
        XCTAssertEqual(created, 3, "June, July, August")

        let recent = try await store.recent(limit: 10)
        XCTAssertEqual(recent.count, 3)
        XCTAssertTrue(recent.allSatisfy { $0.recurringRuleId != nil })

        let summaries = try await store.summaries(in: date(2025, 5, 1)...date(2025, 9, 1))
        let totalExpense = summaries.reduce(0) { $0 + $1.expenseMinor }
        XCTAssertEqual(totalExpense, 345_600 * 3)
    }

    func testRunRecurringIsIdempotent() async throws {
        let store = try makeStore()
        let account = UUID()
        try await store.save(rule(day: 10, nextFire: date(2025, 6, 10), account: account))

        _ = try await store.runRecurring(asOf: date(2025, 7, 20), calendar: calendar)
        let secondRun = try await store.runRecurring(asOf: date(2025, 7, 20), calendar: calendar)
        XCTAssertEqual(secondRun, 0, "a repeat run at the same moment creates nothing")

        let recent = try await store.recent(limit: 10)
        XCTAssertEqual(recent.count, 2, "June + July, no duplicates")
    }

    func testRunRecurringNothingDueYet() async throws {
        let store = try makeStore()
        let account = UUID()
        try await store.save(rule(day: 10, nextFire: date(2025, 12, 10), account: account))

        let created = try await store.runRecurring(asOf: date(2025, 7, 20), calendar: calendar)
        XCTAssertEqual(created, 0)
    }
}

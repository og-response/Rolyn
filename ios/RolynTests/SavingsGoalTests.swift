import SwiftData
import UserNotifications
import XCTest
@testable import Rolyn

final class SavingsGoalTests: XCTestCase {
    private let workspace = Workspace.defaultId
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        return calendar
    }()

    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    private func goal(
        target: Int = 120_000, plan: SavingsGoal.Plan = .open, saved: [Int] = [], reminderDay: Int? = nil
    ) -> SavingsGoal {
        SavingsGoal(
            id: UUID(), workspaceId: workspace, name: "Japan", icon: "airplane", colorHex: 0x5B8DEF,
            target: Money(amountMinor: target, currency: .pln), plan: plan, reminderDay: reminderDay,
            createdAt: day(2026, 1, 1),
            entries: saved.map { SavingsGoal.Entry(id: UUID(), amountMinor: $0, date: day(2026, 1, 2)) }
        )
    }

    private func makeStore() async throws -> RolynStore {
        let store = RolynStore(modelContainer: try DataStack.makeContainer(inMemory: true))
        try await store.save(Workspace(id: workspace, name: "Personal"))
        try await store.save(Account(id: UUID(), name: "Cash", iconAsset: "banknote.fill", currency: .pln,
                                     initialBalance: Money(amountMinor: 0, currency: .pln), sortOrder: 0, isMain: true))
        return store
    }

    func testDeadlineSplitsTheRestOverTheMonthsLeft() {
        let end = day(2026, 12, 31)
        XCTAssertEqual(goal(plan: .deadline(end)).outlook(now: day(2026, 6, 30), calendar: calendar),
                       .perMonth(minor: 17_143, until: end))
        XCTAssertEqual(goal(plan: .deadline(end), saved: [60_000]).outlook(now: day(2026, 12, 20), calendar: calendar),
                       .perMonth(minor: 60_000, until: end))
        XCTAssertEqual(goal(plan: .deadline(end)).outlook(now: end, calendar: calendar), .perMonth(minor: 120_000, until: end))
        XCTAssertEqual(goal(plan: .deadline(end)).outlook(now: day(2027, 1, 1), calendar: calendar), .overdue(end))
    }

    func testMonthlyAmountGivesAFinishMonth() {
        let now = day(2026, 1, 15)
        XCTAssertEqual(goal(plan: .monthly(50_000)).outlook(now: now, calendar: calendar),
                       .ready(day(2026, 4, 15), monthlyMinor: 50_000))
        XCTAssertEqual(goal(plan: .monthly(50_000), saved: [100_000]).outlook(now: now, calendar: calendar),
                       .ready(day(2026, 2, 15), monthlyMinor: 50_000))
        XCTAssertEqual(goal(plan: .monthly(1)).monthlyMinor(now: now, calendar: calendar), 1)
    }

    func testProgressStaysInsideItsLimits() {
        XCTAssertEqual(goal(saved: [30_000, -10_000]).savedMinor, 20_000)
        XCTAssertEqual(goal(saved: [200_000]).ratio, 1)
        XCTAssertEqual(goal(saved: [200_000]).remainingMinor, 0)
        XCTAssertEqual(goal(plan: .monthly(5), saved: [120_000]).outlook(now: Date(), calendar: calendar), .reached)
        XCTAssertEqual(goal(saved: [Int.max, Int.max]).savedMinor, Int.max)
        XCTAssertEqual(goal(saved: [-5]).ratio, 0)
    }

    @MainActor
    func testReminderFiresMonthlyUntilTheGoalIsReached() throws {
        let now = day(2026, 1, 15)
        XCTAssertNil(GoalReminderScheduler.request(for: goal(), now: now, calendar: calendar))
        XCTAssertNil(GoalReminderScheduler.request(for: goal(saved: [120_000], reminderDay: 5), now: now, calendar: calendar))
        let request = try XCTUnwrap(
            GoalReminderScheduler.request(for: goal(plan: .monthly(50_000), reminderDay: 5), now: now, calendar: calendar)
        )
        let trigger = try XCTUnwrap(request.trigger as? UNCalendarNotificationTrigger)
        XCTAssertTrue(trigger.repeats)
        XCTAssertEqual(trigger.dateComponents.day, 5)
        XCTAssertEqual(trigger.dateComponents.hour, 9)
        XCTAssertEqual(request.content.title, "Japan")
        XCTAssertTrue(request.content.body.contains("500"))
    }

    func testMoneyGoesInAndOutAndDeletingTheGoalClearsIt() async throws {
        let store = try await makeStore()
        var trip = goal(plan: .deadline(day(2026, 12, 31)))
        try await store.saveGoal(trip)
        let first = SavingsGoal.Entry(id: UUID(), amountMinor: 50_000, date: day(2026, 2, 1))
        let second = SavingsGoal.Entry(id: UUID(), amountMinor: -20_000, date: day(2026, 3, 1))
        try await store.saveGoalEntry(first, goalId: trip.id)
        try await store.saveGoalEntry(second, goalId: trip.id)

        trip.name = "Japan and Korea"
        trip.plan = .monthly(10_000)
        try await store.saveGoal(trip)
        var stored = try await store.goals(workspaceId: workspace)
        XCTAssertEqual(stored.map(\.name), ["Japan and Korea"])
        XCTAssertEqual(stored.first?.plan, .monthly(10_000))
        XCTAssertEqual(stored.first?.entries, [second, first])
        XCTAssertEqual(stored.first?.savedMinor, 30_000)

        try await store.deleteGoalEntry(id: second.id, goalId: trip.id)
        stored = try await store.goals(workspaceId: nil)
        XCTAssertEqual(stored.first?.savedMinor, 50_000)
        try await store.deleteGoal(id: trip.id)
        try await store.saveGoal(trip)
        stored = try await store.goals(workspaceId: workspace)
        XCTAssertEqual(stored.first?.entries, [])
    }

    func testGoalsSurviveBackupAndSharing() async throws {
        let store = try await makeStore()
        let untouched = try await store.makeBackupArchive(createdAt: Date())
        XCTAssertEqual(untouched.version, 1)
        let trip = goal(plan: .deadline(day(2026, 12, 31)), reminderDay: 3)
        try await store.saveGoal(trip)
        let entry = SavingsGoal.Entry(id: UUID(), amountMinor: 50_000, date: day(2026, 2, 1))
        try await store.saveGoalEntry(entry, goalId: trip.id)

        let archive = try await store.makeBackupArchive(createdAt: Date())
        XCTAssertEqual(archive.version, 2)
        let restored = RolynStore(modelContainer: try DataStack.makeContainer(inMemory: true))
        try await restored.restore(from: try BackupArchive.decode(archive.encoded()))
        let copied = try await restored.goals(workspaceId: workspace)
        var expected = trip
        expected.entries = [entry]
        XCTAssertEqual(copied, [expected])

        let descriptor = SharedWorkspaceDescriptor(id: UUID(), zoneName: "z", ownerName: "o", isOwner: true,
                                                   timeZone: "Europe/Warsaw", accountName: "a", ready: true, sourceID: workspace)
        let shared = try WorkspaceSharingService.remap(
            try await store.sharingSnapshot(workspaceID: workspace), sourceID: workspace, descriptor: descriptor
        )
        try WorkspaceSharingService.validate(shared, workspaceID: descriptor.id)
        let sharedGoal = try XCTUnwrap(shared.first { $0.kind == "Goal" })
        let sharedEntry = try XCTUnwrap(shared.first { $0.kind == "GoalEntry" })
        let value = try JSONDecoder().decode(GoalEntryValue.self, from: sharedEntry.payload)
        XCTAssertEqual(value.goalId, sharedGoal.id)
        XCTAssertEqual(value.workspaceId, descriptor.id)
        let orphaned = try SharedRecordCodec.projection(shared.filter { $0.kind != "Goal" }, workspaceID: descriptor.id)
        XCTAssertFalse(orphaned.contains { $0.kind == "GoalEntry" })
        XCTAssertThrowsError(try WorkspaceSharingService.validate(shared.filter { $0.kind != "Goal" }, workspaceID: descriptor.id))
    }

    private func makeStoreWithOrphans() async throws -> RolynStore {
        let container = try DataStack.makeContainer(inMemory: true)
        let context = ModelContext(container)
        context.insert(GoalEntryRecord(id: UUID(), goalId: UUID(), workspaceId: workspace, amountMinor: 500, date: day(2026, 2, 1)))
        context.insert(QuickTemplateRecord(id: UUID(), workspaceId: workspace, createdAt: day(2026, 2, 1)))
        try context.save()
        let store = RolynStore(modelContainer: container)
        try await store.save(Workspace(id: workspace, name: "Personal"))
        try await store.save(Account(id: UUID(), name: "Cash", iconAsset: "banknote.fill", currency: .pln,
                                     initialBalance: Money(amountMinor: 0, currency: .pln), sortOrder: 0, isMain: true))
        return store
    }

    func testBackupLeavesOutEntriesWithoutTheirGoalOrAccount() async throws {
        let store = try await makeStoreWithOrphans()
        let trip = goal()
        try await store.saveGoal(trip)
        let entry = SavingsGoal.Entry(id: UUID(), amountMinor: 50_000, date: day(2026, 2, 1))
        try await store.saveGoalEntry(entry, goalId: trip.id)

        let archive = try BackupArchive.decode(try await store.makeBackupArchive(createdAt: Date()).encoded())
        XCTAssertEqual(archive.goalEntries?.map(\.id), [entry.id])
        XCTAssertNil(archive.quickTemplates)
    }

    func testSharingLeavesOutEntriesWithoutTheirGoalOrAccount() async throws {
        let store = try await makeStoreWithOrphans()
        let snapshot = try await store.sharingSnapshot(workspaceID: workspace)
        XCTAssertFalse(snapshot.contains { ["GoalEntry", "QuickTemplate"].contains($0.kind) })
        try WorkspaceSharingService.validate(snapshot, workspaceID: workspace)
    }

    func testDamagedGoalsAreRejectedOnRestore() async throws {
        let store = try await makeStore()
        try await store.saveGoal(goal())
        var archive = try await store.makeBackupArchive(createdAt: Date())
        archive.goals?[0].targetMinor = 0
        XCTAssertThrowsError(try BackupArchive.decode(archive.encoded()))
    }

    @MainActor
    func testScreenModelSeparatesReachedGoals() async throws {
        let deps = AppDependencies(inMemory: true)
        _ = try await deps.bootstrap()
        let model = GoalsViewModel(deps: deps)
        await model.load()
        var draft = model.draft()
        draft.name = "Bike"
        draft.target = Money(amountMinor: 1_000, currency: model.currency)
        await model.save(draft)
        XCTAssertEqual(model.active.map(\.name), ["Bike"])
        await model.record(1_000, on: Date(), goalId: draft.id)
        XCTAssertEqual(model.reached.map(\.name), ["Bike"])
        XCTAssertTrue(model.active.isEmpty)
        await model.record(-400, on: Date(), goalId: draft.id)
        XCTAssertEqual(model.percentText(try XCTUnwrap(model.goal(draft.id))), "60%")
        XCTAssertNil(model.errorMessage)
    }
}

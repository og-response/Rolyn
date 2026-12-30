import Foundation
import SwiftData

struct GoalValue: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var workspaceId: UUID
    var name: String
    var icon: String
    var colorHex: Int
    var targetMinor: Int
    var currencyCode: String
    var currencyExponent: Int
    var deadline: Date?
    var monthlyMinor: Int?
    var reminderDay: Int?
    var createdAt: Date

    init(_ record: GoalRecord) {
        id = record.id
        workspaceId = record.workspaceId
        name = record.name
        icon = record.icon
        colorHex = record.colorHex
        targetMinor = record.targetMinor
        currencyCode = record.currencyCode
        currencyExponent = record.currencyExponent
        deadline = record.deadline
        monthlyMinor = record.monthlyMinor
        reminderDay = record.reminderDay
        createdAt = record.createdAt
    }

    init(_ goal: SavingsGoal) {
        id = goal.id
        workspaceId = goal.workspaceId
        name = goal.name
        icon = goal.icon
        colorHex = Int(goal.colorHex)
        targetMinor = goal.target.amountMinor
        currencyCode = goal.target.currency.code
        currencyExponent = goal.target.currency.minorUnitExponent
        switch goal.plan {
        case .open: break
        case .deadline(let day): deadline = day
        case .monthly(let minor): monthlyMinor = minor
        }
        reminderDay = goal.reminderDay
        createdAt = goal.createdAt
    }

    func goal(entries: [SavingsGoal.Entry]) -> SavingsGoal {
        SavingsGoal(
            id: id, workspaceId: workspaceId, name: name, icon: icon,
            colorHex: UInt32(exactly: colorHex) ?? 0x8E8E93,
            target: Money(amountMinor: targetMinor, currency: Currency(code: currencyCode, minorUnitExponent: currencyExponent)),
            plan: deadline.map { .deadline($0) } ?? monthlyMinor.map { .monthly($0) } ?? .open,
            reminderDay: reminderDay, createdAt: createdAt, entries: entries
        )
    }

    func write(to record: GoalRecord) {
        record.workspaceId = workspaceId
        record.name = name
        record.icon = icon
        record.colorHex = colorHex
        record.targetMinor = targetMinor
        record.currencyCode = currencyCode
        record.currencyExponent = currencyExponent
        record.deadline = deadline
        record.monthlyMinor = monthlyMinor
        record.reminderDay = reminderDay
    }

    func insert(into context: ModelContext) {
        let record = GoalRecord(id: id, workspaceId: workspaceId, createdAt: createdAt)
        write(to: record)
        context.insert(record)
    }
}

struct GoalEntryValue: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var goalId: UUID
    var workspaceId: UUID
    var amountMinor: Int
    var date: Date

    init(_ record: GoalEntryRecord) {
        id = record.id
        goalId = record.goalId
        workspaceId = record.workspaceId
        amountMinor = record.amountMinor
        date = record.date
    }

    func insert(into context: ModelContext) {
        context.insert(GoalEntryRecord(id: id, goalId: goalId, workspaceId: workspaceId, amountMinor: amountMinor, date: date))
    }
}

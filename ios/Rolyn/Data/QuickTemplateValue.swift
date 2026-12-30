import Foundation
import SwiftData

struct QuickTemplateValue: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var workspaceId: UUID
    var name: String
    var amountMinor: Int
    var currencyCode: String
    var currencyExponent: Int
    var accountId: UUID
    var categoryId: UUID
    var subcategoryId: UUID?
    var createdAt: Date

    init(_ record: QuickTemplateRecord) {
        id = record.id
        workspaceId = record.workspaceId
        name = record.name
        amountMinor = record.amountMinor
        currencyCode = record.currencyCode
        currencyExponent = record.currencyExponent
        accountId = record.accountId
        categoryId = record.categoryId
        subcategoryId = record.subcategoryId
        createdAt = record.createdAt
    }

    init(_ template: QuickTemplate) {
        id = template.id
        workspaceId = template.workspaceId
        name = template.name
        amountMinor = template.money.amountMinor
        currencyCode = template.money.currency.code
        currencyExponent = template.money.currency.minorUnitExponent
        accountId = template.accountId
        categoryId = template.categoryId
        subcategoryId = template.subcategoryId
        createdAt = template.createdAt
    }

    var template: QuickTemplate {
        QuickTemplate(
            id: id, workspaceId: workspaceId, name: name,
            money: Money(amountMinor: amountMinor, currency: Currency(code: currencyCode, minorUnitExponent: currencyExponent)),
            accountId: accountId, categoryId: categoryId, subcategoryId: subcategoryId, createdAt: createdAt
        )
    }

    func write(to record: QuickTemplateRecord) {
        record.workspaceId = workspaceId
        record.name = name
        record.amountMinor = amountMinor
        record.currencyCode = currencyCode
        record.currencyExponent = currencyExponent
        record.accountId = accountId
        record.categoryId = categoryId
        record.subcategoryId = subcategoryId
    }

    func insert(into context: ModelContext) {
        let record = QuickTemplateRecord(id: id, workspaceId: workspaceId, createdAt: createdAt)
        write(to: record)
        context.insert(record)
    }
}

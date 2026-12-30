import Foundation

struct ParsedVoiceTransaction: Sendable, Equatable, Hashable {
    enum Kind: String, Sendable { case expense, income }

    var amount: Decimal
    var currencyCode: String?
    var kind: Kind
    var categoryName: String?
    var merchant: String?
    var date: Date
    var note: String
    var confidence: Double
}

import Foundation

struct Subscription: Identifiable, Hashable, Codable, Sendable {
    enum Cadence: String, Codable, Hashable, Sendable, CaseIterable, Identifiable {
        case monthly
        case yearly
        var id: String { rawValue }
        var label: String { self == .monthly ? "Monthly" : "Yearly" }
    }

    var id = UUID()
    var name: String
    var amount: Money
    var cadence: Cadence
    var nextChargeDate: Date
    var colorHex: UInt32
    var logoData: Data?

    var currency: Currency { amount.currency }
    var monogram: String { name.first.map { String($0).uppercased() } ?? "?" }
    var monthlyMinor: Int { cadence == .monthly ? amount.amountMinor : Int((Double(amount.amountMinor) / 12.0).rounded()) }
    var yearlyMinor: Int {
        guard cadence == .monthly else { return amount.amountMinor }
        let (value, overflow) = amount.amountMinor.multipliedReportingOverflow(by: 12)
        return overflow ? (amount.amountMinor < 0 ? Int.min : Int.max) : value
    }
}


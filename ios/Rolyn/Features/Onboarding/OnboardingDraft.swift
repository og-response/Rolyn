import Foundation

struct OnboardingDraft: Codable, Equatable {
    enum Wallet: String, Codable, CaseIterable, Identifiable {
        case card, cash

        var id: String { rawValue }
        var title: String { self == .card ? "Card" : "Cash" }
        var icon: String { self == .card ? "creditcard.fill" : "banknote.fill" }
        var colorHex: UInt32 { self == .card ? 0x3A3A3C : 0x2FA84C }
        var question: String {
            self == .card ? "How much is on your main card?" : "How much cash do you have?"
        }
    }

    struct Bill: Codable, Equatable, Identifiable {
        var id = UUID()
        var kind: BillKind
        var name: String
        var amount: Decimal
        var day: Int
    }

    enum BillKind: String, Codable, CaseIterable, Identifiable {
        case rent, internet, phone, electricity, other

        static let colorHex: UInt32 = 0x6B6BE0
        static let presets: [BillKind] = [.rent, .internet, .phone, .electricity]

        var id: String { rawValue }

        var title: String {
            switch self {
            case .rent: "Rent"
            case .internet: "Internet"
            case .phone: "Phone"
            case .electricity: "Electricity"
            case .other: "Something else"
            }
        }

        var icon: String {
            switch self {
            case .rent: "house.fill"
            case .internet: "wifi"
            case .phone: "iphone"
            case .electricity: "bolt.fill"
            case .other: "doc.text.fill"
            }
        }
    }

    var wallet = Wallet.card
    var balance: Decimal = 0
    var paydayDay: Int?
    var bills: [Bill] = []
    var isSaved = false

    func bill(_ kind: BillKind) -> Bill? { bills.first { $0.kind == kind } }

    mutating func put(_ bill: Bill) {
        if let index = bills.firstIndex(where: { $0.id == bill.id }) {
            bills[index] = bill
        } else {
            bills.append(bill)
        }
    }
}

extension OnboardingDraft {
    static func load(from defaults: UserDefaults) -> OnboardingDraft {
        defaults.data(forKey: OnboardingGate.draftKey)
            .flatMap { try? JSONDecoder().decode(OnboardingDraft.self, from: $0) } ?? OnboardingDraft()
    }

    func store(in defaults: UserDefaults) {
        defaults.set(try? JSONEncoder().encode(self), forKey: OnboardingGate.draftKey)
    }

    func account(replacing placeholder: Account, currency: Currency) -> Account? {
        guard let money = Money(validating: balance, currency: currency) else { return nil }
        var account = placeholder
        account.currency = currency
        account.initialBalance = money
        guard money.amountMinor > 0 else { return account }
        account.name = wallet.title
        account.iconAsset = wallet.icon
        account.iconColorHex = wallet.colorHex
        return account
    }

    func subscriptions(currency: Currency, now: Date, calendar: Calendar) -> [Subscription] {
        bills.compactMap { bill in
            guard let money = Money(validating: bill.amount, currency: currency), money.amountMinor > 0 else { return nil }
            return Subscription(
                id: bill.id,
                name: bill.name,
                amount: money,
                cadence: .monthly,
                nextChargeDate: Self.nextDate(day: bill.day, now: now, calendar: calendar),
                colorHex: BillKind.colorHex
            )
        }
    }

    static func nextDate(day: Int, now: Date, calendar: Calendar) -> Date {
        RecurringEngine.firstOccurrence(onOrAfter: now, schedule: .monthly(day: day), calendar: calendar)
    }
}

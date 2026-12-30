import Foundation

struct Loan: Codable, Hashable, Sendable {
    enum Effect: String, CaseIterable, Codable, Sendable { case shortenTerm, reducePayment }

    var balance: Money
    var annualRate: Decimal
    var payment: Money
    var effect: Effect = .shortenTerm
    var savingsAccountId: UUID?
}

struct LoanPayment: Identifiable, Hashable, Sendable {
    let id: Int
    let date: Date
    let payment: Int
    let interest: Int
    let principal: Int
    let balance: Int
}

struct LoanOutlook: Hashable, Sendable {
    var months: Int
    var totalInterest: Int
    var payment: Int
    var schedule: [LoanPayment]

    var remainingBalance: Int { schedule.last?.balance ?? 0 }
    var isPaidOff: Bool { remainingBalance == 0 }
}

struct LoanTip: Hashable, Sendable {
    enum Kind: Hashable, Sendable { case monthly, lumpSum }
    var kind: Kind
    var amount: Int
    var monthsSaved: Int
    var interestSaved: Int
    var newPayment: Int?
}

enum LoanCalculatorError: Error, Equatable { case invalidBalance, invalidRate, invalidPayment, paymentTooLow, termUnavailable }

enum LoanAdvisor {
    static let maxMonths = 600

    static func outlook(
        for loan: Loan,
        extraMonthly: Int = 0,
        lumpSum: Int = 0,
        from start: Date = .now,
        calendar: Calendar = .current
    ) throws -> LoanOutlook {
        guard loan.balance.amountMinor > 0 else { throw LoanCalculatorError.invalidBalance }
        guard loan.annualRate >= 0, loan.annualRate < 100 else { throw LoanCalculatorError.invalidRate }
        guard loan.payment.amountMinor > 0 else { throw LoanCalculatorError.invalidPayment }

        let rate = loan.annualRate
        let opening = Decimal(loan.balance.amountMinor)
        guard Decimal(loan.payment.amountMinor) > interest(on: opening, rate: rate) else { throw LoanCalculatorError.paymentTooLow }

        var payment = Decimal(loan.payment.amountMinor)
        var balance = max(0, opening - Decimal(max(0, lumpSum)))
        if lumpSum > 0, loan.effect == .reducePayment, balance > 0 {
            let base = try outlook(for: loan, from: start, calendar: calendar)
            guard base.isPaidOff else { throw LoanCalculatorError.termUnavailable }
            payment = recastPayment(balance: balance, rate: rate, months: base.months, originalPayment: loan.payment.amountMinor)
        }
        let monthly = payment + Decimal(max(0, extraMonthly))

        var rows: [LoanPayment] = []
        var totalInterest: Decimal = 0
        while balance > 0, rows.count < maxMonths {
            let interest = Self.interest(on: balance, rate: rate)
            let principal = min(balance, monthly - interest)
            balance -= principal
            totalInterest += interest
            let date = calendar.date(byAdding: .month, value: rows.count + 1, to: start) ?? start
            rows.append(LoanPayment(
                id: rows.count + 1, date: date, payment: int(interest + principal),
                interest: int(interest), principal: int(principal), balance: int(balance)
            ))
        }
        return LoanOutlook(months: rows.count, totalInterest: int(totalInterest), payment: int(payment), schedule: rows)
    }

    static func tips(for loan: Loan, freeSavings: Int = 0) throws -> [LoanTip] {
        let base = try outlook(for: loan)
        guard base.isPaidOff else { return [] }
        let step = 100 * minorPerUnit(loan.payment.currency)
        var amounts: [Int] = []
        for share in [Decimal(5), 10, 25] {
            let amount = max(step, int(rounded(Decimal(loan.payment.amountMinor) * share / 100 / Decimal(step))) * step)
            if !amounts.contains(amount) { amounts.append(amount) }
        }
        var tips = try amounts.map { amount in
            let plan = try outlook(for: loan, extraMonthly: amount)
            return LoanTip(kind: .monthly, amount: amount, monthsSaved: base.months - plan.months,
                           interestSaved: base.totalInterest - plan.totalInterest)
        }
        let contribution = min(freeSavings, loan.balance.amountMinor)
        if contribution > 0 {
            let plan = try outlook(for: loan, lumpSum: contribution)
            if plan.isPaidOff {
                tips.append(LoanTip(kind: .lumpSum, amount: contribution, monthsSaved: base.months - plan.months,
                                    interestSaved: base.totalInterest - plan.totalInterest,
                                    newPayment: loan.effect == .reducePayment && plan.months > 0 ? plan.payment : nil))
            }
        }
        return tips
    }

    static func freeSavings(balance: Int, loan: Loan) -> Int {
        max(0, Money.saturatedSubtract(balance, savingsCushion(for: loan)))
    }

    static func savingsCushion(for loan: Loan) -> Int {
        Money.saturatedMultiply(3, loan.payment.amountMinor)
    }

    private static func recastPayment(balance: Decimal, rate: Decimal, months: Int, originalPayment: Int) -> Decimal {
        let estimate = rounded(annuity(balance: balance, rate: rate, months: months))
        var lower = min(originalPayment, max(1, int(estimate)))
        if paysOff(balance: balance, rate: rate, payment: lower, within: months) {
            return Decimal(lower)
        }

        var upper = originalPayment
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if paysOff(balance: balance, rate: rate, payment: middle, within: months) {
                upper = middle
            } else {
                lower = middle + 1
            }
        }
        return Decimal(lower)
    }

    private static func paysOff(balance: Decimal, rate: Decimal, payment: Int, within months: Int) -> Bool {
        var remaining = balance
        for _ in 0..<months {
            let principal = Decimal(payment) - interest(on: remaining, rate: rate)
            if principal <= 0 { return false }
            remaining -= principal
            if remaining <= 0 { return true }
        }
        return false
    }

    private static func interest(on balance: Decimal, rate: Decimal) -> Decimal {
        rounded(balance * rate / 1200)
    }

    private static func annuity(balance: Decimal, rate: Decimal, months: Int) -> Decimal {
        guard months > 0 else { return balance }
        guard rate > 0 else { return balance / Decimal(months) }
        let monthly = rate / 1200
        let growth = pow(1 + NSDecimalNumber(decimal: monthly).doubleValue, Double(-months))
        return balance * monthly / (1 - Decimal(growth))
    }

    private static func minorPerUnit(_ currency: Currency) -> Int {
        Int(pow(10, Double(currency.minorUnitExponent)))
    }

    private static func rounded(_ value: Decimal) -> Decimal {
        var source = value, result = Decimal()
        NSDecimalRound(&result, &source, 0, .plain)
        return result
    }

    private static func int(_ value: Decimal) -> Int { NSDecimalNumber(decimal: value).intValue }
}

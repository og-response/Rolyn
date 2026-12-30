import XCTest
@testable import Rolyn

final class LoanCalculatorTests: XCTestCase {
    private func loan(_ balance: Int, rate: Decimal, payment: Int, effect: Loan.Effect = .shortenTerm) -> Loan {
        Loan(balance: Money(amountMinor: balance, currency: .pln), annualRate: rate,
             payment: Money(amountMinor: payment, currency: .pln), effect: effect)
    }

    private let mortgage = Loan(balance: Money(amountMinor: 61_234_500, currency: .pln), annualRate: 5.85,
                                payment: Money(amountMinor: 380_000, currency: .pln))

    func testZeroRateSplitsBalanceEvenly() throws {
        let plan = try LoanAdvisor.outlook(for: loan(120_000, rate: 0, payment: 10_000))
        XCTAssertEqual(plan.months, 12)
        XCTAssertEqual(plan.totalInterest, 0)
        XCTAssertEqual(plan.schedule.last?.balance, 0)
    }

    func testFirstMonthSplitsInterestAndPrincipal() throws {
        let first = try XCTUnwrap(LoanAdvisor.outlook(for: mortgage).schedule.first)
        XCTAssertEqual(first.interest, 298_518)
        XCTAssertEqual(first.principal, 380_000 - 298_518)
    }

    func testExactHalfOfInterestRoundsUp() throws {
        let first = try XCTUnwrap(LoanAdvisor.outlook(for: loan(600, rate: 7, payment: 100)).schedule.first)
        XCTAssertEqual(first.interest, 4)
        XCTAssertEqual(first.principal, 96)
    }

    func testPaymentEqualToRoundedUpInterestIsTooLow() {
        XCTAssertThrowsError(try LoanAdvisor.outlook(for: loan(600, rate: 7, payment: 4))) { error in
            XCTAssertEqual(error as? LoanCalculatorError, .paymentTooLow)
        }
    }

    func testLastPaymentIsTheRemainder() throws {
        let plan = try LoanAdvisor.outlook(for: loan(100_000, rate: 12, payment: 30_000))
        XCTAssertEqual(plan.schedule.last?.balance, 0)
        XCTAssertLessThan(try XCTUnwrap(plan.schedule.last).payment, 30_000)
        XCTAssertEqual(plan.schedule.map(\.principal).reduce(0, +), 100_000)
    }

    func testMonthlyTipsAreRoundAndSaveMoreAsTheyGrow() throws {
        let tips = try LoanAdvisor.tips(for: mortgage)
        XCTAssertEqual(tips.map(\.amount), [20_000, 40_000, 100_000])
        XCTAssertTrue(tips.allSatisfy { $0.kind == .monthly && $0.monthsSaved > 0 })
        XCTAssertEqual(tips.map(\.interestSaved), tips.map(\.interestSaved).sorted())
    }

    func testLumpSumThatLowersThePaymentKeepsTheEndDate() throws {
        var reduce = mortgage
        reduce.effect = .reducePayment
        let base = try LoanAdvisor.outlook(for: reduce)
        let after = try LoanAdvisor.outlook(for: reduce, lumpSum: 1_000_000)
        XCTAssertLessThan(after.payment, base.payment)
        XCTAssertLessThanOrEqual(abs(after.months - base.months), 1)
        XCTAssertLessThan(after.totalInterest, base.totalInterest)

        let shorten = try LoanAdvisor.outlook(for: mortgage, lumpSum: 1_000_000)
        XCTAssertEqual(shorten.payment, base.payment)
        XCTAssertLessThan(shorten.months, base.months)
    }

    func testReducedPaymentDoesNotAddAnInstallmentAfterRounding() throws {
        let balance = loan(10_000_000, rate: 0, payment: 100_000, effect: .reducePayment)
        let original = try LoanAdvisor.outlook(for: balance)
        let reduced = try LoanAdvisor.outlook(for: balance, lumpSum: 10_051)
        XCTAssertEqual(original.months, 100)
        XCTAssertEqual(reduced.months, original.months)
        XCTAssertEqual(reduced.payment, 99_900)
        XCTAssertTrue(reduced.isPaidOff)
    }

    func testSavingsKeepThreePaymentsAsCushion() {
        XCTAssertEqual(LoanAdvisor.freeSavings(balance: 2_000_000, loan: mortgage), 2_000_000 - 3 * 380_000)
        XCTAssertEqual(LoanAdvisor.freeSavings(balance: 900_000, loan: mortgage), 0)
    }

    func testPaymentBelowInterestIsRejected() {
        XCTAssertThrowsError(try LoanAdvisor.outlook(for: loan(61_234_500, rate: 5.85, payment: 250_000))) {
            XCTAssertEqual($0 as? LoanCalculatorError, .paymentTooLow)
        }
        XCTAssertThrowsError(try LoanAdvisor.outlook(for: loan(0, rate: 5, payment: 1))) {
            XCTAssertEqual($0 as? LoanCalculatorError, .invalidBalance)
        }
    }

    func testIncompleteProjectionCannotEstimateSavingsOrAReplacementPayment() throws {
        let long = loan(1_200_000, rate: 0, payment: 1_000, effect: .reducePayment)
        let projection = try LoanAdvisor.outlook(for: long)
        XCTAssertEqual(projection.remainingBalance, 600_000)
        XCTAssertFalse(projection.isPaidOff)
        XCTAssertTrue(try LoanAdvisor.tips(for: long).isEmpty)
        XCTAssertThrowsError(try LoanAdvisor.outlook(for: long, lumpSum: 10_000)) {
            XCTAssertEqual($0 as? LoanCalculatorError, .termUnavailable)
        }
    }

    func testSavingsContributionCannotExceedRemainingDebt() throws {
        let remaining = loan(80_000, rate: 6, payment: 10_000, effect: .reducePayment)
        let tip = try XCTUnwrap(LoanAdvisor.tips(for: remaining, freeSavings: 200_000).last)
        XCTAssertEqual(tip.kind, .lumpSum)
        XCTAssertEqual(tip.amount, remaining.balance.amountMinor)
        XCTAssertNil(tip.newPayment)
        XCTAssertEqual(LoanAdvisor.freeSavings(balance: .min, loan: remaining), 0)
    }

    func testSavedLoanSurvivesEncoding() throws {
        var saved = mortgage
        saved.savingsAccountId = UUID()
        saved.effect = .reducePayment
        let decoded = try JSONDecoder().decode(Loan.self, from: JSONEncoder().encode(saved))
        XCTAssertEqual(decoded, saved)
    }
}

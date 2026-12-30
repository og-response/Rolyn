import XCTest
@testable import Rolyn

@MainActor
final class HomeCopyTests: XCTestCase {
    private var calendar: Calendar { Calendar(identifier: .gregorian) }

    func testRecentDaysReadAsWords() {
        XCTAssertEqual(HomeCopy.dayTitle(date(16), now: date(16, hour: 21), calendar: calendar), "Today")
        XCTAssertEqual(HomeCopy.dayTitle(date(15, hour: 23), now: date(16, hour: 1), calendar: calendar), "Yesterday")
        XCTAssertEqual(HomeCopy.dayTitle(date(13), now: date(16), calendar: calendar), "Sunday")
    }

    func testADuePaymentSaysWhenItLeaves() {
        XCTAssertEqual(HomeCopy.dueText(date(16), now: date(16, hour: 12), calendar: calendar), "Today")
        XCTAssertEqual(HomeCopy.dueText(date(17), now: date(16, hour: 12), calendar: calendar), "Tomorrow")
        XCTAssertEqual(HomeCopy.dueText(date(18), now: date(16), calendar: calendar), "Friday, in 2 days")
        XCTAssertEqual(HomeCopy.dueText(date(28), now: date(16), calendar: calendar), "Dec 28, in 12 days")
    }

    func testTheSubtitleNamesTheAccountOnlyWhenItIsNotTheMainOne() {
        let food = Category(id: UUID(), name: "Eating out", icon: "fork.knife", colorHex: 0)
        let main = account("Main card", isMain: true)
        let cash = account("Cash", isMain: false)

        XCTAssertEqual(HomeCopy.operationSubtitle(title: "Lunch", category: food, account: main), "Eating out")
        XCTAssertEqual(HomeCopy.operationSubtitle(title: "Coffee", category: food, account: cash), "Eating out, Cash")
        XCTAssertEqual(HomeCopy.operationSubtitle(title: "Eating out", category: food, account: main), "Main card")
        XCTAssertEqual(HomeCopy.operationSubtitle(title: "Operation", category: nil, account: cash), "Cash")
    }

    func testTheCardShowsTheApprovedFigures() {
        let card = card(balance: 1_500_00, payments: [60_00, 40_00, 14_99, 150_00], end: date(28), horizon: .payday)

        XCTAssertEqual(plain(card.amountText), "1 235,01 zł")
        XCTAssertEqual(plain(card.perDayText), "102 zł a day")
        XCTAssertEqual(card.daysText, "12 days to payday")
        XCTAssertEqual(card.endLabel, "Payday")
        XCTAssertNil(card.shortfallText)
        XCTAssertEqual(card.history.first?.day, date(1), "the line starts where the period does")
        XCTAssertEqual(card.history.last?.day, date(16))
    }

    func testAShortfallReplacesTheDailyFigure() {
        let card = card(balance: 100_00, payments: [250_00], end: date(28), horizon: .payday)

        XCTAssertNil(card.perDayText)
        XCTAssertEqual(plain(card.shortfallText), "150,00 zł short")
    }

    func testTheDailyFigureNeverRoundsUp() {
        let card = card(balance: 23_90, payments: [], end: date(18), horizon: .payday)

        XCTAssertEqual(plain(card.perDayText), "11 zł a day")
    }

    func testWithoutPaydayItCountsTheDaysLeft() {
        let card = card(balance: 800_00, payments: [], end: date(32), horizon: .periodEnd)

        XCTAssertEqual(card.daysText, "16 days left")
        XCTAssertEqual(card.path.last?.day, date(31))
    }

    private func plain(_ text: String?) -> String? {
        text?.replacingOccurrences(of: "\u{00A0}", with: " ")
    }

    private func card(
        balance: Int,
        payments: [Int],
        end: Date,
        horizon: FreeToSpendPlan.Horizon
    ) -> FreeToSpendCard {
        let today = date(16)
        let daysLeft = calendar.dateComponents([.day], from: today, to: end).day!
        let plan = FreeToSpendPlan(
            balanceMinor: balance,
            end: end,
            horizon: horizon,
            daysLeft: daysLeft,
            payments: payments.map { .init(chargeId: UUID(), date: date(20), amountMinor: $0) },
            nextPayment: nil,
            path: (0...daysLeft).map {
                BalancePoint(day: calendar.date(byAdding: .day, value: $0, to: today)!, valueMinor: balance)
            }
        )
        let points = (-29...0).map {
            BalancePoint(day: calendar.date(byAdding: .day, value: $0, to: today)!, valueMinor: balance)
        }
        return FreeToSpendCard(
            plan: plan,
            balancePoints: points,
            periodStart: date(1),
            currency: .pln,
            calendar: calendar
        )
    }

    private func account(_ name: String, isMain: Bool) -> Account {
        Account(
            id: UUID(),
            name: name,
            iconAsset: "creditcard.fill",
            currency: .pln,
            initialBalance: .zero(.pln),
            sortOrder: 0,
            isMain: isMain
        )
    }

    private func date(_ day: Int, hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }
}

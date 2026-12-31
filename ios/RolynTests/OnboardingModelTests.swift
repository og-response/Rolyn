import XCTest
@testable import Rolyn

@MainActor
final class OnboardingModelTests: XCTestCase {
    private let suite = "OnboardingModelTests"
    private let settings = AppSettings.shared
    private var defaults: UserDefaults!
    private var savedCurrency = Currency.pln
    private var savedStartDay = 1

    override func setUp() async throws {
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
        savedCurrency = settings.mainCurrency
        savedStartDay = settings.startDayOfMonth
        settings.mainCurrency = .usd
        settings.startDayOfMonth = 1
    }

    override func tearDown() async throws {
        settings.mainCurrency = savedCurrency
        settings.startDayOfMonth = savedStartDay
        UserDefaults().removePersistentDomain(forName: suite)
    }

    func testHomeShowsTheNumberThatOnboardingPromised() async throws {
        let deps = try await dependencies()
        let model = model(deps)
        await model.next()
        model.draft.balance = 2_450
        await model.next()
        model.draft.paydayDay = day(in: 15)
        await model.next()
        model.draft.put(bill(.rent, 900, inDays: 3))
        model.draft.put(bill(.phone, 35, inDays: 20))
        let promised = try XCTUnwrap(model.preview?.card)
        XCTAssertEqual(promised.amountMinor, 155_000)
        await model.next()
        XCTAssertEqual(model.step, .ready)
        XCTAssertTrue(model.draft.isSaved)

        let home = HomeViewModel(deps: deps, settings: settings)
        await home.refresh()
        let shown = try XCTUnwrap(home.freeToSpend)
        XCTAssertEqual(shown.amountText, promised.amountText)
        XCTAssertEqual(shown.perDayText, promised.perDayText)
        XCTAssertEqual(shown.daysText, promised.daysText)
        XCTAssertEqual(shown.path, promised.path)

        let accounts: [Account] = try await deps.accounts.all(workspaceId: nil)
        XCTAssertEqual(accounts.map(\.name), ["Card"])
        XCTAssertEqual(accounts.first?.initialBalance, Money(amountMinor: 245_000, currency: .usd))
        XCTAssertEqual(settings.startDayOfMonth, day(in: 15))
    }

    func testSavingAgainDoesNotDuplicateBills() async throws {
        let deps = try await dependencies()
        let model = model(deps)
        model.draft.balance = 100
        model.draft.put(bill(.rent, 40, inDays: 2))
        let workspace = try await deps.activeScope().workspace.id
        for bill in model.draft.subscriptions(currency: .usd, now: model.now, calendar: .current) {
            try await deps.subscriptions.saveSubscription(bill, workspaceId: workspace)
        }
        await model.save()
        await model.save()
        let bills = try await deps.subscriptions.subscriptionItems(workspaceId: nil)
        XCTAssertEqual(bills.map(\.name), ["Rent"])
    }

    func testSkippingEverythingPromisesNothing() async throws {
        let deps = try await dependencies()
        let model = model(deps)
        await model.skip()
        XCTAssertEqual(model.step, .ready)
        XCTAssertFalse(model.draft.isSaved)
        XCTAssertNil(model.preview)
        XCTAssertEqual(settings.startDayOfMonth, 1)
        let accounts: [Account] = try await deps.accounts.all(workspaceId: nil)
        XCTAssertEqual(accounts.map(\.name), ["Cash"])
        XCTAssertEqual(accounts.first?.currency, .usd)
    }

    func testSkippingOneQuestionKeepsTheOtherAnswers() async throws {
        let model = model(try await dependencies())
        await model.next()
        model.draft.balance = 500
        await model.next()
        model.draft.paydayDay = day(in: 4)
        await model.skip()
        XCTAssertEqual(model.step, .bills)
        XCTAssertNil(model.draft.paydayDay)
        await model.skip()
        XCTAssertTrue(model.draft.isSaved)
        XCTAssertEqual(model.preview?.card.amountMinor, 50_000)
        XCTAssertEqual(settings.startDayOfMonth, 1)
    }

    func testContinueWaitsForAnAnswer() async throws {
        let model = model(try await dependencies())
        await model.next()
        XCTAssertFalse(model.canContinue)
        model.draft.balance = 10
        XCTAssertTrue(model.canContinue)
        await model.next()
        XCTAssertFalse(model.canContinue)
        model.draft.paydayDay = 5
        XCTAssertTrue(model.canContinue)
        await model.next()
        XCTAssertTrue(model.canContinue)
    }

    func testInterruptedAnswersComeBack() async throws {
        let deps = try await dependencies()
        let first = model(deps)
        await first.next()
        first.draft.wallet = .cash
        first.draft.balance = Decimal(string: "120.50") ?? 0
        await first.next()
        first.draft.paydayDay = 9
        await first.next()
        first.draft.put(bill(.other, 12, inDays: 6))

        let second = model(deps)
        XCTAssertEqual(second.step, .bills)
        XCTAssertEqual(second.draft, first.draft)
        second.back()
        XCTAssertEqual(second.step, .payday)
        XCTAssertFalse(second.movesForward)
    }

    func testAnUnknownStepStartsFromTheBeginning() async throws {
        defaults.set("setup", forKey: OnboardingGate.stepKey)
        let deps = try await dependencies()
        XCTAssertEqual(model(deps).step, .welcome)
    }

    func testExistingRecordsNeedNoQuestions() async throws {
        let deps = try await dependencies()
        let fresh = model(deps)
        await fresh.checkRecords()
        XCTAssertFalse(fresh.hasRecords)

        let accounts: [Account] = try await deps.accounts.all(workspaceId: nil)
        var account = try XCTUnwrap(accounts.first)
        account.name = "Wallet"
        try await deps.accounts.save(account)
        let returning = model(deps)
        await returning.checkRecords()
        XCTAssertTrue(returning.hasRecords)

        returning.draft.balance = 700
        await returning.save()
        let kept: [Account] = try await deps.accounts.all(workspaceId: nil)
        XCTAssertEqual(kept.map(\.name), ["Wallet"])
        XCTAssertFalse(returning.draft.isSaved)
    }

    func testAReplayChangesNoRecordsAndNoSettings() async throws {
        let deps = try await dependencies()
        let reminders = settings.paymentReminders
        defaults.set(OnboardingModel.Step.payday.rawValue, forKey: OnboardingGate.stepKey)
        let stored = defaults.persistentDomain(forName: suite) as NSDictionary?
        let before: [Account] = try await deps.accounts.all(workspaceId: nil)

        let replay = OnboardingModel(deps: deps, settings: settings, defaults: defaults, isReplay: true)
        XCTAssertEqual(replay.step, .welcome)
        await replay.next()
        replay.currency = .eur
        replay.draft.balance = 1_000
        await replay.next()
        replay.draft.paydayDay = day(in: 15)
        await replay.next()
        replay.draft.put(bill(.rent, 400, inDays: 3))
        let accepted = await replay.setReminders(!reminders)
        XCTAssertTrue(accepted)
        XCTAssertEqual(replay.remindsBeforeBills, !reminders)
        await replay.next()
        XCTAssertEqual(replay.step, .ready)
        XCTAssertTrue(replay.draft.isSaved)
        XCTAssertEqual(replay.preview?.card.amountMinor, 60_000)
        XCTAssertEqual(replay.preview?.card.amountText.contains("€"), true)
        replay.finish()

        let after: [Account] = try await deps.accounts.all(workspaceId: nil)
        XCTAssertEqual(after, before)
        let bills = try await deps.subscriptions.subscriptionItems(workspaceId: nil)
        XCTAssertTrue(bills.isEmpty)
        XCTAssertEqual(settings.mainCurrency, .usd)
        XCTAssertEqual(settings.startDayOfMonth, 1)
        XCTAssertEqual(settings.paymentReminders, reminders)
        XCTAssertEqual(defaults.persistentDomain(forName: suite) as NSDictionary?, stored)
    }

    func testAReplayAsksEvenWhenThereAreRecords() async throws {
        let deps = try await dependencies()
        let accounts: [Account] = try await deps.accounts.all(workspaceId: nil)
        var account = try XCTUnwrap(accounts.first)
        account.name = "Wallet"
        try await deps.accounts.save(account)
        let replay = OnboardingModel(deps: deps, settings: settings, defaults: defaults, isReplay: true)
        await replay.checkRecords()
        XCTAssertFalse(replay.hasRecords)
    }

    func testBillNamesDoNotAskForABrandLogo() {
        for kind in OnboardingDraft.BillKind.presets {
            XCTAssertNil(BrandDomainGuesser.logoQuery(for: kind.title), kind.title)
        }
    }

    func testEveryDayOfTheGridMeansTheDateItShows() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Warsaw"))
        let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 1, day: 1)))
        for offset in 0..<730 {
            let today = try XCTUnwrap(calendar.date(byAdding: .day, value: offset, to: start))
            let last = UpcomingDays.lastDay(from: today, calendar: calendar)
            let open = UpcomingDays.weeks(now: today, calendar: calendar).joined().filter { $0 >= today && $0 <= last }
            let numbers = open.map { calendar.component(.day, from: $0) }
            XCTAssertEqual(Set(numbers).count, numbers.count, "\(today)")
            XCTAssertGreaterThanOrEqual(numbers.count, 28, "\(today)")
            for (date, number) in zip(open, numbers) {
                XCTAssertEqual(OnboardingDraft.nextDate(day: number, now: today, calendar: calendar), date, "\(today)")
            }
        }
    }

    private func dependencies() async throws -> AppDependencies {
        let deps = AppDependencies(inMemory: true)
        try await deps.bootstrap()
        return deps
    }

    private func model(_ deps: AppDependencies) -> OnboardingModel {
        OnboardingModel(deps: deps, settings: settings, defaults: defaults)
    }

    private func day(in days: Int) -> Int {
        Calendar.current.component(.day, from: Calendar.current.date(byAdding: .day, value: days, to: Date()) ?? Date())
    }

    private func bill(_ kind: OnboardingDraft.BillKind, _ amount: Decimal, inDays days: Int) -> OnboardingDraft.Bill {
        OnboardingDraft.Bill(kind: kind, name: kind.title, amount: amount, day: day(in: days))
    }
}

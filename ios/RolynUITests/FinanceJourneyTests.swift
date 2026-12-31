import XCTest
import UIKit

@MainActor
final class FinanceJourneyTests: XCTestCase {
    private var app: XCUIApplication!

    func testDemoExpenseFlowsIntoThreeCycleReport() {
        launch()
        attach("demo-home-empty")
        tap(app.buttons["Add transaction"])
        attach("demo-expense-entry")
        for key in ["4", "2", "7"] { tap(app.buttons[key]) }
        tap(app.buttons["add.save"])
        tap(app.buttons["Statistics"])
        attach("demo-statistics")
        tap(app.staticTexts["Three-cycle report"])
        let title = app.staticTexts["3 cycles of spending"]
        XCTAssertTrue(title.waitForExistence(timeout: 12), "A saved expense should populate the report")
        XCTAssertFalse(app.buttons["Later cycles"].isEnabled)
        attach("demo-report")
        app.swipeUp()
        XCTAssertTrue(app.buttons["Close"].isHittable, "Report navigation must stay visible when scrolled")
        XCTAssertTrue(app.buttons["Earlier cycles"].isHittable)
        attach("demo-report-detail")
    }

    func testNetWorthOpensFromStatistics() {
        launch()
        tap(app.buttons["Statistics"])
        let card = app.buttons["stats.networth"]
        for _ in 0..<6 where !card.isHittable { app.swipeUp() }
        tap(card)
        XCTAssertTrue(app.staticTexts["networth.total"].waitForExistence(timeout: 10))
        attach("demo-networth")
    }

    func testLongLoanDistinguishesProjectionFromPayoff() {
        launch()
        openSetting("Loans")
        let edit = app.buttons["Edit loan"]
        if edit.exists {
            tap(edit)
            tap(app.buttons["Remove loan"])
        }
        XCTAssertTrue(app.staticTexts["Add your loan"].waitForExistence(timeout: 6))
        attach("demo-loan-form")
        enter("12000", in: app.textFields["Left to repay"])
        enter("0", in: app.textFields["Interest rate"])
        enter("10", in: app.textFields["Monthly payment"])
        attach("demo-loan-keyboard")
        let done = app.toolbars.buttons["Done"].firstMatch
        if done.exists { tap(done) }
        tap(app.buttons["Save loan"])
        let unavailable = app.staticTexts["Payoff date unavailable"]
        XCTAssertTrue(unavailable.waitForExistence(timeout: 8))
        attach("demo-loan-long-projection")
        XCTAssertFalse(app.staticTexts["Paid off"].exists, "A loan with money still due at the 600-month limit must not show a payoff date")
        XCTAssertTrue(app.staticTexts["Balance after 50 years"].exists)
        XCTAssertFalse(app.staticTexts["Ways to pay less"].exists)
    }

    func testCreatesSubscriptionAndBudgetThenOpensImport() {
        launch()
        tap(app.buttons["Plan"])
        XCTAssertTrue(app.staticTexts["Nothing planned yet"].waitForExistence(timeout: 8))
        attach("demo-plan-empty")
        tap(app.buttons["plan.prompt.payment"])
        let name = app.textFields.firstMatch
        let amount = app.textFields.element(boundBy: 1)
        enter("Demo Music", in: name)
        enter("29.99", in: amount)
        tap(app.navigationBars.buttons["Save"])
        XCTAssertTrue(app.staticTexts["plan.hero"].waitForExistence(timeout: 8), "The payment should lead the plan")
        attach("demo-plan")
        tap(app.buttons["plan.payments"])
        XCTAssertTrue(app.staticTexts["Demo Music"].waitForExistence(timeout: 8))
        attach("demo-subscription")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)))
        XCTAssertTrue(app.buttons["plan.back"].waitForExistence(timeout: 8), "A swipe from the edge should go back to the plan")
        tap(app.buttons["plan.payments"])
        XCTAssertTrue(app.staticTexts["Demo Music"].waitForExistence(timeout: 8))
        attach("demo-payments-from-plan")
        tap(app.navigationBars.buttons.firstMatch)
        XCTAssertTrue(app.buttons["plan.back"].waitForExistence(timeout: 8))
        tap(app.buttons["plan.prompt.budget"])
        XCTAssertTrue(app.navigationBars["New budget"].waitForExistence(timeout: 8))
        tap(app.navigationBars.buttons["Close"])
        tap(app.buttons["plan.back"])
        XCTAssertTrue(app.buttons["Add transaction"].waitForExistence(timeout: 8))
        app.terminate()
        launch()
        openSetting("Accounts")
        XCTAssertTrue(app.navigationBars["Accounts"].exists)
        attach("demo-accounts")
        back()
        openSetting("Workspaces")
        XCTAssertTrue(app.navigationBars["Workspaces"].exists)
        attach("demo-workspaces")
        back()
        openSetting("Budgets")
        XCTAssertTrue(app.navigationBars["Budgets"].exists)
        tap(app.buttons["Add budget"])
        tap(app.buttons["Budget category"])
        let categories = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "food"))
        let food = categories.firstMatch
        XCTAssertTrue(food.waitForExistence(timeout: 5))
        let categoryName = food.label
        tap(food)
        for key in ["4", "0", "0"] { tap(app.buttons[key]) }
        let limit = app.otherElements["budget.limit"].exists ? app.otherElements["budget.limit"] : app.staticTexts["budget.limit"]
        tap(app.buttons["Raise the limit"])
        XCTAssertTrue((limit.value as? String ?? "").contains("410"), "A step up from 400 should be 410")
        tap(app.buttons["Lower the limit"])
        XCTAssertTrue((limit.value as? String ?? "").contains("400"))
        attach("demo-budget-form")
        tap(app.buttons["Save"])
        let savedBudget = app.staticTexts[categoryName].firstMatch
        XCTAssertTrue(savedBudget.waitForExistence(timeout: 8))
        attach("demo-budgets")
        let period = app.staticTexts["budgets.period"]
        let month = period.label
        XCTAssertFalse(app.buttons["Next month"].isEnabled, "There is nothing after the current month")
        tap(app.buttons["Previous month"])
        XCTAssertTrue(app.staticTexts["Within the limit"].waitForExistence(timeout: 5))
        XCTAssertNotEqual(period.label, month)
        attach("demo-budgets-previous")
        tap(app.buttons["Next month"])
        XCTAssertTrue(app.staticTexts["On pace"].waitForExistence(timeout: 5))
        XCTAssertEqual(period.label, month)
        tap(savedBudget)
        XCTAssertTrue(app.navigationBars[categoryName].waitForExistence(timeout: 5))
        let line = app.buttons["budget.chart.line"], ring = app.buttons["budget.chart.ring"]
        tap(line)
        let trend = app.descendants(matching: .any)["budget.trend"].firstMatch
        XCTAssertTrue(trend.waitForExistence(timeout: 5))
        trend.press(forDuration: 1)
        attach("demo-budget-detail")
        tap(ring)
        XCTAssertTrue(ring.isSelected)
        XCTAssertTrue(trend.waitForNonExistence(timeout: 5))
        let detailPeriod = app.staticTexts["budget.period"]
        tap(app.buttons["Previous month"])
        XCTAssertTrue(app.buttons["Next month"].isEnabled)
        XCTAssertNotEqual(detailPeriod.label, month)
        attach("demo-budget-detail-ring")
        back(to: "Budgets")
        tap(savedBudget)
        XCTAssertTrue(ring.waitForExistence(timeout: 5))
        XCTAssertTrue(ring.isSelected, "The chosen chart should be remembered")
        XCTAssertEqual(detailPeriod.label, month)
        tap(line)
        back(to: "Budgets")
        tap(app.buttons["Previous month"])
        back()
        openSetting("Budgets")
        XCTAssertTrue(savedBudget.waitForExistence(timeout: 5))
        XCTAssertEqual(period.label, month, "Budgets should open on the current month")
        back()
        openSetting("Import")
        XCTAssertTrue(app.buttons["Choose file"].waitForExistence(timeout: 6))
        attach("demo-import")
    }

    func testDemoWorkspaceCanBeCreatedAndSelected() {
        launch()
        openSetting("Workspaces")
        tap(app.buttons["Add workspace"])
        enter("Demo Trip", in: app.textFields.firstMatch)
        tap(app.navigationBars.buttons["Save"])
        let workspace = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "Demo Trip")).firstMatch
        XCTAssertTrue(workspace.waitForExistence(timeout: 8))
        if workspace.label == "Open Demo Trip" { tap(workspace) }
        XCTAssertTrue(app.buttons["Current workspace: Demo Trip"].waitForExistence(timeout: 8))
        attach("demo-workspace-selected")
    }

    func testOnboardingCreatesStartingBalance() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = [
            "--ui-testing", "--reset-onboarding", "-settings.mainCurrency", "USD",
            "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
        ]
        app.launch()
        press("onboarding.start")
        press("1", "5", "0", "0")
        attach("demo-onboarding-balance")
        press("onboarding.continue")
        press("day.1", "onboarding.continue")

        press("onboarding.bill.rent")
        press("4", "0", "0", "bill.save")
        press("day.\(Calendar.current.component(.day, from: Date()))", "bill.save")
        XCTAssertTrue(app.buttons["onboarding.added"].waitForExistence(timeout: 5))
        attach("demo-onboarding-bills")
        press("onboarding.continue")

        XCTAssertTrue(app.staticTexts["This is your number"].waitForExistence(timeout: 8))
        press("onboarding.automatic")
        XCTAssertTrue(app.navigationBars["Without typing"].waitForExistence(timeout: 5), "Onboarding should offer automatic capture")
        press("Close")
        press("onboarding.open")

        XCTAssertTrue(app.buttons["Add transaction"].waitForExistence(timeout: 15))
        let free = app.descendants(matching: .any)["home.freeToSpend"].firstMatch
        XCTAssertTrue(free.waitForExistence(timeout: 10))
        XCTAssertTrue(free.label.contains("1,100"), "Home should show the number onboarding showed: \(free.label)")
        attach("demo-onboarding-complete")
    }

    func testOnboardingCanBeSkipped() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = [
            "--ui-testing", "--reset-onboarding", "-settings.mainCurrency", "USD",
            "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
        ]
        app.launch()
        press("onboarding.skipAll")
        XCTAssertTrue(app.staticTexts["Rolyn is ready"].waitForExistence(timeout: 8))
        press("onboarding.open")
        XCTAssertTrue(app.buttons["Add transaction"].waitForExistence(timeout: 15))
    }

    func testTheIntroductionCanBeSeenAgainAndChangesNothing() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = [
            "--ui-testing", "--demo-data", "-settings.mainCurrency", "USD",
            "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
        ]
        app.launch()
        let free = app.descendants(matching: .any)["home.freeToSpend"].firstMatch
        XCTAssertTrue(free.waitForExistence(timeout: 15))
        let number = free.label

        tap(app.buttons["Settings"])
        tap(app.buttons["settings.introduction"])
        press("onboarding.start", "7", "0", "0", "onboarding.continue")
        press("day.1", "onboarding.continue", "onboarding.continue")
        XCTAssertTrue(app.staticTexts["This is your number"].waitForExistence(timeout: 8))
        attach("introduction-again")
        press("onboarding.open")

        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 8))
        tap(app.buttons["settings.introduction"])
        press("onboarding.close")
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 8))
        app.navigationBars["Settings"].buttons.firstMatch.tap()
        XCTAssertTrue(free.waitForExistence(timeout: 10))
        XCTAssertEqual(free.label, number)
    }

    private func press(_ names: String..., file: StaticString = #filePath, line: UInt = #line) {
        for name in names {
            let button = app.buttons[name].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 8), "No button \(name)", file: file, line: line)
            button.tap()
        }
    }

    private func launch() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "-onboarding.completed", "YES", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(app.buttons["Add transaction"].waitForExistence(timeout: 15))
    }

    private func openSetting(_ name: String) {
        if !app.navigationBars["Settings"].exists { tap(app.buttons["Settings"]) }
        tap(app.staticTexts[name].firstMatch)
    }

    private func back(to title: String = "Settings") {
        tap(app.navigationBars.buttons.firstMatch)
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5))
    }

    private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<8 {
            if element.exists && element.isHittable {
                element.tap()
                return
            }
            app.swipeUp()
        }
        XCTFail("Control not reachable: \(element)", file: file, line: line)
    }

    private func enter(_ text: String, in field: XCUIElement) {
        tap(field)
        field.typeText(text)
    }

    private func attach(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}

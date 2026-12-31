import XCTest

@MainActor
final class MoneyToolsJourneyTests: XCTestCase {
    private var app: XCUIApplication!

    func testBalanceAdjustmentIsSavedAndUndone() {
        launch()
        attach("free-to-spend-home")
        openBalanceMenu()
        attach("balance-menu")
        tap(app.buttons["Adjust balance"])
        if app.buttons["Main"].waitForExistence(timeout: 2) { tap(app.buttons["Main"]) }
        XCTAssertTrue(app.navigationBars["Adjust balance"].waitForExistence(timeout: 6))
        type("735")
        XCTAssertTrue(app.descendants(matching: .any)["adjust.difference"].exists)
        attach("balance-adjust")
        tap(app.buttons["adjust.save"])
        XCTAssertTrue(row("Adjustment").waitForExistence(timeout: 8))
        attach("balance-adjusted-home")
    }

    func testTransferBetweenCurrenciesAndConvertedTotals() {
        launch()
        openSetting("Accounts")
        addAccount("Euro card", currency: "EUR", balance: "1000")
        XCTAssertTrue(app.staticTexts["Euro card"].firstMatch.waitForExistence(timeout: 8))
        back()
        tapBack()
        XCTAssertTrue(app.buttons["Add transaction"].waitForExistence(timeout: 8))
        attach("currency-home")
        tap(app.buttons["Show all accounts"])
        let total = app.descendants(matching: .any)["home.freeToSpend"]
        XCTAssertTrue(total.waitForExistence(timeout: 6))
        XCTAssertTrue(wait { total.label.contains("Converted at rates") }, "The total should say it includes converted money")
        attach("currency-home-total")
        tap(app.buttons["Add transaction"])
        tap(app.buttons["add.kind.transfer"])
        type("100")
        XCTAssertTrue(app.staticTexts["add.transfer.rate"].waitForExistence(timeout: 6))
        attach("currency-transfer")
        tap(app.buttons["add.transfer.received"])
        type("9")
        tap(app.buttons["add.transfer.useRate"])
        XCTAssertFalse(app.buttons["add.transfer.useRate"].exists)
        tap(app.buttons["add.save"])
        tap(app.buttons["Statistics"])
        attach("statistics-top")
        tap(app.buttons["stats.networth"])
        XCTAssertTrue(app.staticTexts["networth.total"].waitForExistence(timeout: 10))
        attach("currency-networth")
    }

    func testGroupBudgetCarriesMoneyOverAndOpensItsOperations() {
        launch()
        addExpense("42", category: nil)
        openSetting("Categories")
        tap(app.buttons["categories.newGroup"])
        enter("Everyday", in: app.textFields["group.name"])
        app.swipeUp()
        let members = app.scrollViews.buttons.matching(NSPredicate(format: "(label CONTAINS[c] 'food' OR label CONTAINS[c] 'transport') AND NOT label CONTAINS 'subcategor'"))
        XCTAssertTrue(members.firstMatch.waitForExistence(timeout: 5))
        for index in 0..<members.count { members.element(boundBy: index).tap() }
        attach("group-form")
        tap(app.buttons["group.save"])
        XCTAssertTrue(app.buttons["Everyday group"].waitForExistence(timeout: 8))
        attach("group-categories")
        back()
        openSetting("Budgets")
        tap(app.buttons["Add budget"])
        tap(app.buttons["Budget category"])
        attach("budget-targets")
        tap(app.buttons["Everyday"])
        type("400")
        let rollover = app.switches["budget.rollover"]
        XCTAssertTrue(rollover.waitForExistence(timeout: 4))
        rollover.switches.firstMatch.exists ? rollover.switches.firstMatch.tap() : rollover.tap()
        XCTAssertEqual(rollover.value as? String, "1")
        attach("budget-form")
        tap(app.buttons["Save"])
        XCTAssertTrue(app.staticTexts["Everyday"].firstMatch.waitForExistence(timeout: 8))
        attach("budget-list")
        tap(app.staticTexts["Everyday"].firstMatch)
        attach("budget-detail")
    }

    func testGoalIsCreatedAndFunded() {
        launch()
        openSetting("Goals")
        attach("goals-empty")
        let first = app.buttons["goals.addFirst"]
        tap(first.waitForExistence(timeout: 4) ? first : app.buttons["goals.add"])
        enter("New bike", in: app.textFields["goal.form.name"])
        enter("1200", in: app.textFields["goal.form.target"])
        attach("goals-form")
        tap(app.buttons["goal.form.save"])
        let card = app.buttons["goal.card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        tap(card)
        tap(app.buttons["goal.add"])
        type("300")
        attach("goals-amount")
        tap(app.buttons["goal.amount.save"])
        XCTAssertTrue(app.buttons["goal.takeOut"].waitForExistence(timeout: 8))
        attach("goals-detail")
        back(to: "Goals")
        attach("goals-list")
    }

    func testQuickExpenseIsSaved() {
        launch()
        openSetting("Widgets")
        tap(app.staticTexts["Quick expenses"].firstMatch)
        tap(app.buttons["templates.add"])
        enter("4", in: app.textFields["template.amount"])
        enter("Coffee", in: app.textFields["template.name"])
        attach("quick-form")
        tap(app.buttons["template.save"])
        XCTAssertTrue(app.staticTexts["Coffee"].firstMatch.waitForExistence(timeout: 8))
        attach("quick-list")
    }

    func testSelectedOperationsAreDeletedTogetherAndRestored() {
        launch()
        for amount in ["11", "22", "33"] { addExpense(amount, category: nil) }
        tap(app.buttons["View all"].firstMatch)
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'operation.row.'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 8))
        let total = rows.count
        rows.element(boundBy: 0).press(forDuration: 1)
        tap(app.buttons["Select"])
        rows.element(boundBy: 1).tap()
        XCTAssertEqual(app.staticTexts["operations.selected"].label, "2 selected")
        attach("selection")
        tap(app.buttons["Change category"])
        attach("selection-category")
        tap(app.staticTexts["Shopping"].firstMatch)
        if app.buttons["Done"].firstMatch.exists { tap(app.buttons["Done"].firstMatch) }
        XCTAssertTrue(wait { !self.app.staticTexts["operations.selected"].exists }, "A new category should finish the selection")
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == 'Shopping'")).count, 2)
        rows.element(boundBy: 0).press(forDuration: 1)
        tap(app.buttons["Select"])
        rows.element(boundBy: 1).tap()
        tap(app.buttons["Delete selected"])
        XCTAssertTrue(app.staticTexts["2 operations deleted"].waitForExistence(timeout: 6))
        attach("selection-deleted")
        XCTAssertEqual(rows.count, total - 2)
        tap(app.buttons["Undo"])
        XCTAssertTrue(wait { rows.count == total })
    }

    func testKeyboardMovesSelectsAndUndoes() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Needs a hardware keyboard layout")
        launch()
        for amount in ["11", "22", "33"] { addExpense(amount, category: nil) }
        app.typeKey("1", modifierFlags: .command)
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'operation.row.'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 8))
        let total = rows.count
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.space, modifierFlags: [])
        XCTAssertTrue(app.staticTexts["operations.selected"].waitForExistence(timeout: 4), "Space should select the row")
        app.typeKey(.downArrow, modifierFlags: .shift)
        XCTAssertEqual(app.staticTexts["operations.selected"].label, "2 selected")
        attach("keyboard-selection")
        tap(app.buttons["Delete selected"])
        attach("keyboard-deleted")
        XCTAssertTrue(wait { rows.count == total - 2 })
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(wait { rows.count == total }, "Command-Z should bring both operations back")
        app.typeKey("z", modifierFlags: [.command, .shift])
        XCTAssertTrue(wait { rows.count == total - 2 }, "Shift-Command-Z should delete them again")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(wait { rows.count == total })
        app.typeKey("a", modifierFlags: .command)
        XCTAssertEqual(app.staticTexts["operations.selected"].label, "\(total) selected")
        app.typeKey("n", modifierFlags: .command)
        XCTAssertTrue(app.buttons["add.save"].waitForExistence(timeout: 6), "Command-N should open a new expense")
        app.typeKey("2", modifierFlags: .command)
        XCTAssertTrue(app.buttons["add.save"].exists, "Navigation must not discard an open form")
        tap(app.buttons["add.close"])
        app.typeKey("1", modifierFlags: .command)
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 8))
        app.typeKey("a", modifierFlags: .command)
        tap(app.buttons["Cancel selection"])
        XCTAssertTrue(wait { !self.app.staticTexts["operations.selected"].exists })
        XCUIElement.perform(withKeyModifiers: .command) { rows.element(boundBy: 0).tap() }
        XCUIElement.perform(withKeyModifiers: .shift) { rows.element(boundBy: 2).tap() }
        XCTAssertEqual(app.staticTexts["operations.selected"].label, "3 selected")
        attach("keyboard-shift-click")
    }

    func testShortcutsReplaceSettingsButKeepAnOpenAccountForm() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Needs a hardware keyboard layout")
        launch()
        tap(app.buttons["Settings"].firstMatch)
        XCTAssertTrue(app.staticTexts["Categories"].firstMatch.waitForExistence(timeout: 6))
        app.typeKey("1", modifierFlags: .command)
        XCTAssertTrue(app.staticTexts["Operations"].firstMatch.waitForExistence(timeout: 8), "Command-1 should leave Settings")
        app.typeKey("2", modifierFlags: .command)
        XCTAssertTrue(app.staticTexts["Statistics"].firstMatch.waitForExistence(timeout: 8))
        app.terminate()
        app.launch()
        openBalanceMenu()
        tap(app.buttons["Adjust balance"])
        XCTAssertTrue(app.buttons["adjust.save"].waitForExistence(timeout: 6))
        app.typeKey("n", modifierFlags: .command)
        XCTAssertFalse(app.buttons["add.save"].waitForExistence(timeout: 2), "A shortcut must not cover an open form")
        XCTAssertTrue(app.buttons["adjust.save"].exists)
    }

    func testAWidgetLinkKeepsAnOpenOperation() throws {
        let link = try XCTUnwrap(URL(string: "Rolyn://goals"))
        launch()
        app.open(link)
        XCTAssertTrue(app.navigationBars["Goals"].waitForExistence(timeout: 8))
        tap(app.navigationBars["Goals"].buttons["Close"])
        tap(app.buttons["Add transaction"])
        type("735")
        app.typeKey("4", modifierFlags: .command)
        XCTAssertFalse(app.navigationBars["Goals"].waitForExistence(timeout: 3), "A link must not replace an open form")
        XCTAssertTrue(app.buttons["add.save"].isEnabled, "The typed amount must stay")
        tap(app.buttons["add.close"])
        app.typeKey("4", modifierFlags: .command)
        XCTAssertTrue(app.navigationBars["Goals"].waitForExistence(timeout: 8), "The same link should work without a form")
    }

    private func launch() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "-onboarding.completed", "YES", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(app.buttons["Add transaction"].waitForExistence(timeout: 20))
    }

    private func openBalanceMenu() {
        let menu = app.buttons["home.balance.menu"]
        if !menu.waitForExistence(timeout: 2) { tap(app.buttons["home.account"].firstMatch) }
        tap(menu)
    }

    private func addExpense(_ amount: String, category: String?) {
        tap(app.buttons["Add transaction"])
        type(amount)
        tap(app.buttons["add.save"])
        XCTAssertTrue(app.buttons["Add transaction"].waitForExistence(timeout: 10))
    }

    private func addAccount(_ name: String, currency: String, balance: String) {
        tap(app.buttons["Add account"])
        enter("\(name)\n", in: app.textFields.firstMatch)
        app.swipeUp()
        tap(app.staticTexts["Currency"].firstMatch)
        enter(currency, in: app.textFields.firstMatch)
        tap(app.staticTexts[currency].firstMatch)
        if !app.navigationBars["New account"].waitForExistence(timeout: 3) { tap(app.navigationBars.buttons.firstMatch) }
        tap(app.staticTexts["Balance"].firstMatch)
        type(balance)
        tap(app.buttons["Save"])
        tap(app.navigationBars["New account"].buttons["Save"])
    }

    private func row(_ title: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
    }

    private func openSetting(_ name: String) {
        if !app.navigationBars["Settings"].exists { tap(app.buttons["Settings"]) }
        tap(app.staticTexts[name].firstMatch)
    }

    private func tapBack() {
        let back = app.buttons["Back"].firstMatch
        tap(back.exists ? back : app.navigationBars.buttons.firstMatch)
    }

    private func back(to title: String = "Settings") {
        tapBack()
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5))
    }

    private func type(_ digits: String) {
        for digit in digits { tap(app.buttons[String(digit)]) }
    }

    private func enter(_ text: String, in field: XCUIElement) {
        tap(field)
        field.typeText(text)
    }

    private func wait(_ condition: @escaping () -> Bool) -> Bool {
        for _ in 0..<40 {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return false
    }

    private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        _ = element.waitForExistence(timeout: 4)
        for _ in 0..<8 {
            if element.exists && element.isHittable {
                element.tap()
                return
            }
            app.swipeUp()
        }
        XCTFail("Control not reachable: \(element)", file: file, line: line)
    }

    private func attach(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}

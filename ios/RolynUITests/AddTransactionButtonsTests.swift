import XCTest
import UIKit

@MainActor
final class AddTransactionButtonsTests: XCTestCase {

    private var app: XCUIApplication!

    func testTransactionEntryOnRotatedIPad() throws {
        #if targetEnvironment(macCatalyst)
        throw XCTSkip("Mac Catalyst")
        #else
        guard UIDevice.current.userInterfaceIdiom == .pad else {
            throw XCTSkip("iPad landscape coverage")
        }
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        verifyExpenseScreenButtonsRespondAndSave()
        // Rolyn is an iPhone app. iPad runs it in the system's compatibility window.
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "demo-ipad-compatibility"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        #endif
    }

    func testExpenseScreenButtonsRespondAndSave() {
        #if !targetEnvironment(macCatalyst)
        XCUIDevice.shared.orientation = .portrait
        #endif
        verifyExpenseScreenButtonsRespondAndSave()
    }

    private func verifyExpenseScreenButtonsRespondAndSave() {
        launchApp()

        let add = app.buttons["Add transaction"]
        XCTAssertTrue(add.waitForExistence(timeout: 10), "Home did not show the add button")
        add.tap()

        XCTAssertTrue(app.buttons["add.close"].waitForExistence(timeout: 4), "add screen did not open")

        tapControl("add.kind.income")
        tapControl("add.kind.transfer")
        XCTAssertTrue(app.staticTexts["From"].waitForExistence(timeout: 2), "Transfer did not open")

        tapControl("add.kind.expense")
        XCTAssertTrue(app.buttons["add.kind.expense"].isSelected)
        let operationName = app.textFields["add.operationName"]
        XCTAssertTrue(operationName.waitForExistence(timeout: 3))
        XCTAssertEqual(operationName.placeholderValue, "Note")
        attach(app, name: "expense-operation-name")

        tapControl("add.date")
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 3), "Date picker did not open")
        app.buttons["Done"].tap()

        tapControl("add.category.search")
        XCTAssertTrue(app.navigationBars["Category"].waitForExistence(timeout: 3), "Categories did not open")
        XCTAssertFalse(app.keyboards.firstMatch.exists, "The keyboard must not cover the categories")
        tapControl("category.new")
        XCTAssertTrue(app.navigationBars["Category"].waitForNonExistence(timeout: 4))
        XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 4), "New category did not open")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["add.close"].waitForExistence(timeout: 4))

        XCTAssertTrue(app.buttons["1"].waitForExistence(timeout: 2))
        tapControl("1")
        tapControl("2")
        tapControl("5")
        XCTAssertTrue(
            (app.descendants(matching: .any)["add.amount"].firstMatch.value as? String ?? "").contains("125"),
            "Three taps must type three digits"
        )

        let save = app.buttons["add.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 2))
        XCTAssertTrue(save.isEnabled, "Save stayed disabled after entering an amount")
        tapControl("add.save")

        XCTAssertTrue(add.waitForExistence(timeout: 6), "Save did not return to Home")
    }

    func testTheCategoryInTheMiddleOfTheRowIsTheChosenOne() throws {
        launchApp()
        let add = app.buttons["Add transaction"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()
        let wheel = app.scrollViews["add.category.wheel"]
        XCTAssertTrue(wheel.waitForExistence(timeout: 6))
        let chosen = wheel.buttons.matching(NSPredicate(format: "selected == true")).firstMatch

        for _ in 0..<2 {
            let before = chosen.label
            let from = wheel.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.35))
            from.press(forDuration: 0.02, thenDragTo: from.withOffset(CGVector(dx: -110, dy: 0)))
            XCTAssertTrue(waitUntil { chosen.exists && chosen.label != before }, "A swipe did not pick another category")
            assertCentred(chosen, in: wheel)
        }
        attach(app, name: "add-category-wheel")

        for _ in 0..<4 {
            let from = wheel.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.35))
            from.press(forDuration: 0.02, thenDragTo: from.withOffset(CGVector(dx: 180, dy: 0)))
            XCTAssertTrue(wheel.exists, "Pulling the row past its start must not close the screen")
        }
        let food = wheel.buttons["Food"]
        XCTAssertTrue(food.waitForExistence(timeout: 4))
        food.tap()
        let back = app.buttons["Back to categories"]
        XCTAssertTrue(back.waitForExistence(timeout: 4), "A tap on a category must open its subcategories")
        let child = app.scrollViews["add.category.wheel"].buttons.element(boundBy: 1)
        XCTAssertTrue(waitUntil { child.exists && child.isHittable })
        let childName = child.label
        child.tap()
        XCTAssertTrue(waitUntil { chosen.exists && chosen.label == childName }, "A tap did not pick the subcategory")
        assertCentred(chosen, in: wheel)

        back.tap()
        XCTAssertTrue(app.buttons["add.category.search"].waitForExistence(timeout: 4))
        XCTAssertTrue(waitUntil { chosen.exists && chosen.label == "Food" })
        assertCentred(chosen, in: wheel)
    }

    private func assertCentred(
        _ tile: XCUIElement, in wheel: XCUIElement, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertTrue(
            waitUntil { abs(tile.frame.midX - wheel.frame.midX) < 3 }, "\(tile.label) is not in the middle",
            file: file, line: line
        )
    }

    private func waitUntil(_ condition: () -> Bool) -> Bool {
        for _ in 0..<30 {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        }
        return condition()
    }

    func testNoteStaysAboveTheKeyboard() {
        launchApp()
        let add = app.buttons["Add transaction"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()

        let note = app.textFields["add.operationName"]
        XCTAssertTrue(note.waitForExistence(timeout: 6))
        note.tap()
        note.typeText("Coffee")
        attach(app, name: "add-note-keyboard")
        XCTAssertEqual(note.value as? String, "Coffee")
        let keyboard = app.keyboards.firstMatch
        if keyboard.exists, keyboard.frame.height > 100 {
            XCTAssertLessThanOrEqual(note.frame.maxY, keyboard.frame.minY)
        }
        tapControl("add.amount")
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 4), "A tap beside the note must close the keyboard")
        tapControl("7")
        XCTAssertTrue(app.buttons["add.save"].isEnabled)
    }

    func testApplePayShortcutIsListedInShortcuts() {
        launchApp()
        app.buttons["Settings"].tap()
        revealAndTap(app.staticTexts["Wallet & Apple Pay"])
        let captureMethod = app.descendants(matching: .any)["applePay.captureMethod"].firstMatch
        if captureMethod.waitForExistence(timeout: 6) {
            revealAndTap(captureMethod)
            revealAndTap(app.buttons["Card tap"])
        }
        revealAndTap(app.buttons["Set up without the prepared shortcut"])
        revealAndTap(app.descendants(matching: .any)["applePay.openShortcuts"].firstMatch)

        let shortcuts = XCUIApplication(bundleIdentifier: "com.apple.shortcuts")
        XCTAssertTrue(shortcuts.wait(for: .runningForeground, timeout: 15))
        XCTAssertTrue(shortcuts.navigationBars["Rolyn"].waitForExistence(timeout: 15))
        let welcome = shortcuts.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "New in Shortcuts")).firstMatch
        if welcome.waitForExistence(timeout: 3) {
            let next = shortcuts.buttons["Continue"]
            XCTAssertTrue(next.waitForExistence(timeout: 5))
            next.tap()
            XCTAssertTrue(welcome.waitForNonExistence(timeout: 8))
        }
        for action in ["Log Apple Pay Purchase", "Log Wallet Payment"] {
            let shortcut = shortcuts.descendants(matching: .any).matching(NSPredicate(format: "label == %@", action)).firstMatch
            XCTAssertTrue(shortcut.waitForExistence(timeout: 20), "Missing Rolyn App Shortcut: \(action)")
        }
        attach(shortcuts, name: "shortcuts-from-rolyn")
    }

    private func revealAndTap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<10 {
            if element.exists && element.isHittable {
                element.tap()
                return
            }
            app.swipeUp()
        }
        XCTFail("Could not reach \(element)", file: file, line: line)
    }

    private func attach(_ app: XCUIApplication, name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testCloseDismissesWithoutSaving() {
        launchApp()

        let add = app.buttons["Add transaction"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()
        XCTAssertTrue(app.buttons["add.close"].waitForExistence(timeout: 10), "add screen did not open")
        tapControl("add.close")
        XCTAssertTrue(add.waitForExistence(timeout: 4), "Close did not return to Home")
    }

    private func launchApp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += ["--ui-testing", "-onboarding.completed", "YES"]
        app.launch()
    }

    private func tapControl(_ identifier: String) {
        let element = app.descendants(matching: .any)[identifier].firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: 4), "Missing control \(identifier)")
        if element.isHittable {
            element.tap()
        } else {
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
    }
}

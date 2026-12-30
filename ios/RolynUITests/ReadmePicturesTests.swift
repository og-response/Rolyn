import XCTest

/// Takes the pictures of the README with invented data. Skipped unless
/// `TEST_RUNNER_README_PICTURES=1` is set; the pictures are attachments of the result.
@MainActor
final class ReadmePicturesTests: XCTestCase {
    func testPictures() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["README_PICTURES"] == "1", "Set TEST_RUNNER_README_PICTURES=1")
        continueAfterFailure = true
        for look in ["light", "dark"] {
            let home = launch(look)
            snap(home, "\(look)-home")
            home.swipeUp()
            snap(home, "\(look)-home-lower")
            for screen in ["plan", "statistics", "operations", "budgets", "subscriptions", "goals"] {
                let app = launch(look)
                app.open(try XCTUnwrap(URL(string: "Rolyn://\(screen)")))
                snap(app, "\(look)-\(screen)")
            }
            let forecast = launch(look, ["-settings.homeShortcuts", "(insights)"])
            tap(forecast.buttons["Forecast"])
            snap(forecast, "\(look)-forecast")
            addOperation(look)
            askOlyn(look)
        }
    }

    private func addOperation(_ look: String) {
        let app = launch(look)
        tap(app.buttons["Add transaction"])
        for key in ["2", "4", ".", "9", "0"] { tap(app.buttons[key]) }
        tap(app.scrollViews["add.category.wheel"].buttons["Food"])
        snap(app, "\(look)-add")
    }

    private func askOlyn(_ look: String) {
        let app = launch(look, ["-settings.homeShortcuts", "(ask)"])
        tap(app.buttons["Olyn AI"])
        let onDevice = app.buttons["On device only"]
        let field = app.descendants(matching: .any)["olyn.input"].firstMatch
        for question in ["12 coffee with Anna", "Analyse my spending this month"] {
            tap(field)
            field.typeText(question)
            tap(app.buttons["olyn.send"])
            if onDevice.waitForExistence(timeout: 3) { onDevice.tap() }
            sleep(2)
        }
        snap(app, "\(look)-olyn")
    }

    private func launch(_ look: String, _ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--demo-data", "-settings.appearance", look,
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_IE"] + extra
        app.launch()
        return app
    }

    private func tap(_ element: XCUIElement) {
        XCTAssertTrue(element.firstMatch.waitForExistence(timeout: 8), "\(element)")
        element.firstMatch.tap()
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        sleep(3)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

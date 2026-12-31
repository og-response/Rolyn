import StoreKitTest
import XCTest

@MainActor
final class CoffeeUITests: XCTestCase {
    private var session: SKTestSession!

    override func setUp() async throws {
        continueAfterFailure = false
        launchOnceSoThatTheTestStoreKnowsTheApp()
        let file = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Coffee", withExtension: "storekit"))
        session = try SKTestSession(contentsOf: file)
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
    }

    override func tearDown() async throws {
        session.clearTransactions()
        session = nil
    }

    func testACoffeeIsBoughtFromSettingsAndThanked() throws {
        for look in ["light", "dark"] {
            let app = try openCoffee(look)
            let espresso = app.buttons["coffee.espresso"]
            XCTAssertTrue(espresso.waitForExistence(timeout: 10))
            snap("\(look)-coffee")
            espresso.tap()
            let thanks = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Thank you for the coffee'")).firstMatch
            XCTAssertTrue(thanks.waitForExistence(timeout: 10))
            snap("\(look)-coffee-thanks")
            app.terminate()
        }
    }

    func testTheScreenOffersToTryAgainWhenTheAppStoreDoesNotAnswer() async throws {
        try await session.setSimulatedError(.generic(.networkError(URLError(.notConnectedToInternet))), forAPI: .loadProducts)
        let app = try openCoffee("light")
        let retry = app.buttons["Try again"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        snap("light-coffee-no-answer")
        try await session.setSimulatedError(nil, forAPI: .loadProducts)
        retry.tap()
        XCTAssertTrue(app.buttons["coffee.espresso"].waitForExistence(timeout: 10))
        app.terminate()
    }

    func testTheLargestTextKeepsEveryCoffeeReachable() throws {
        let app = try openCoffee("light", extra: ["-settings.textSize", "large"])
        XCTAssertTrue(app.buttons["coffee.espresso"].waitForExistence(timeout: 10))
        snap("largest-coffee")
        let cake = app.buttons["coffee.cake"]
        for _ in 0..<4 where !cake.isHittable { app.swipeUp() }
        snap("largest-coffee-end")
        XCTAssertTrue(cake.isHittable)
        app.terminate()
    }

    private func launchOnceSoThatTheTestStoreKnowsTheApp() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing"]
        app.launch()
        app.terminate()
    }

    private func openCoffee(_ look: String, extra: [String] = []) throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--demo-data", "-settings.appearance", look,
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + extra
        app.launch()
        app.open(try XCTUnwrap(URL(string: "Rolyn://settings")))
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 8))
        snap("\(look)-settings")
        let coffee = app.buttons["settings.coffee"]
        for _ in 0..<12 where !coffee.isHittable { app.swipeUp() }
        snap("\(look)-settings-end")
        coffee.tap()
        return app
    }

    private func snap(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

import XCTest

@MainActor
final class ScreenshotTourTests: XCTestCase {

    private struct Look {
        let name: String
        let arguments: [String]
    }

    private let looks: [Look] = [
        Look(name: "light", arguments: ["-settings.appearance", "light"]),
        Look(name: "dark", arguments: ["-settings.appearance", "dark"]),
        Look(name: "large-text", arguments: [
            "-settings.appearance", "light",
            "-settings.textSize", "large",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL",
        ]),
    ]

    private let homeDestinations: [(name: String, label: String, shortcut: String?)] = [
        ("add-transaction", "Add transaction", nil),
        ("settings", "Settings", nil),
        ("statistics", "Statistics", nil),
        ("plan", "Plan", nil),
        ("budgets", "Budgets", "budgets"),
        ("subscriptions", "Subscriptions", "subscriptions"),
        ("forecast", "Forecast", "insights"),
    ]

    func testScreenshotTour() {
        continueAfterFailure = true
        #if !targetEnvironment(macCatalyst)
        XCUIDevice.shared.orientation = .portrait
        #endif
        seedOneExpense()
        for look in looks {
            let onboarding = launch(look, extra: ["--reset-onboarding"])
            snap(onboarding, look, "onboarding")
            onboarding.terminate()

            let home = launch(look)
            snap(home, look, "home")
            home.terminate()

            for destination in homeDestinations {
                let app = launch(look, extra: destination.shortcut.map { ["-settings.homeShortcuts", "(\($0))"] } ?? [])
                if open(destination.label, in: app) {
                    sleep(2)
                    snap(app, look, destination.name)
                } else {
                    snap(app, look, "\(destination.name)-not-found")
                }
                app.terminate()
            }

            let paywall = launch(look, extra: ["--show-paywall"])
            sleep(3)
            snap(paywall, look, "paywall")
            paywall.terminate()
        }
    }

    private func seedOneExpense() {
        let app = launch(looks[0])
        guard open("Add transaction", in: app) else { app.terminate(); return }
        for key in ["1", "2", "5"] {
            let button = app.buttons[key]
            if button.waitForExistence(timeout: 4) { button.tap() }
        }
        let save = app.buttons["add.save"]
        if save.waitForExistence(timeout: 3), save.isEnabled { save.tap() }
        sleep(2)
        app.terminate()
    }

    private func launch(_ look: Look, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        var arguments = look.arguments + extra
        if !extra.contains("--reset-onboarding") {
            arguments += ["-onboarding.completed", "YES"]
        }
        app.launchArguments = arguments
        app.launch()
        sleep(3)
        return app
    }

    private func open(_ label: String, in app: XCUIApplication) -> Bool {
        let button = app.buttons[label].firstMatch
        let element = button.waitForExistence(timeout: 5)
            ? button
            : app.descendants(matching: .any)[label].firstMatch
        guard element.exists else { return false }
        if element.isHittable {
            element.tap()
        } else {
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        return true
    }

    private func snap(_ app: XCUIApplication, _ look: Look, _ screen: String) {
        let name = "\(look.name)-\(screen)"
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)

        guard let home = ProcessInfo.processInfo.environment["SIMULATOR_HOST_HOME"] else { return }
        let folder = URL(fileURLWithPath: home).appendingPathComponent("rolyn-screenshots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? screenshot.pngRepresentation.write(to: folder.appendingPathComponent("\(name).png"))
    }
}

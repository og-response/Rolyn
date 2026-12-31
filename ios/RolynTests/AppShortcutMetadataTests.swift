import XCTest
@testable import Rolyn

final class AppShortcutMetadataTests: XCTestCase {
    private struct Metadata: Decodable {
        struct Shortcut: Decodable {
            struct Title: Decodable { let key: String }
            let actionIdentifier: String
            let shortTitle: Title
        }

        struct Action: Decodable { let isDiscoverable: Bool }

        let autoShortcuts: [Shortcut]
        let actions: [String: Action]
    }

    func testTheAppOffersItsCommandsToShortcuts() throws {
        let url = try XCTUnwrap(Bundle.main.url(
            forResource: "extract", withExtension: "actionsdata", subdirectory: "Metadata.appintents"
        ))
        let metadata = try JSONDecoder().decode(Metadata.self, from: Data(contentsOf: url))

        XCTAssertEqual(
            Dictionary(uniqueKeysWithValues: metadata.autoShortcuts.map { ($0.actionIdentifier, $0.shortTitle.key) }),
            [
                "LogExpenseIntent": "Log Apple Pay Purchase",
                "LogWalletNotificationIntent": "Log Wallet Payment",
                "LogBankMessageIntent": "Log Bank Message"
            ]
        )
        for shortcut in metadata.autoShortcuts {
            XCTAssertEqual(metadata.actions[shortcut.actionIdentifier]?.isDiscoverable, true, shortcut.actionIdentifier)
        }
    }
}

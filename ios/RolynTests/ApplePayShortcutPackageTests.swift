import XCTest
@testable import Rolyn

final class ApplePayShortcutPackageTests: XCTestCase {
    func testBothModesExportTheirOwnSignedPackageWithoutChangingBytes() throws {
        for mode in ApplePayShortcutPackage.Mode.allCases {
            let bundled = try XCTUnwrap(Bundle.main.url(forResource: mode.resourceName, withExtension: "shortcut"))
            let exported = try ApplePayShortcutPackage.exportURL(for: mode)
            XCTAssertEqual(exported.lastPathComponent, "\(mode.resourceName).shortcut")
            XCTAssertEqual(try Data(contentsOf: exported), try Data(contentsOf: bundled))
        }
        XCTAssertEqual(try ApplePayShortcutPackage.exportURL(),
                       try ApplePayShortcutPackage.exportURL(for: .cardTap))
    }

    func testMissingWalletPackageDoesNotFallBackToCardPayment() throws {
        let bundle = try fixtureBundle(resources: ["Rolyn Apple Pay.shortcut": Data("AEA1".utf8) + Data(repeating: 0, count: 32)])
        XCTAssertThrowsError(try ApplePayShortcutPackage.exportURL(for: .wallet, bundle: bundle)) { error in
            guard case ApplePayShortcutPackage.InstallationError.missingSignedShortcut(.wallet) = error else {
                return XCTFail("Expected the missing Wallet package error, got \(error)")
            }
        }
    }

    func testUnsignedAndTruncatedPackagesAreRejectedBeforeExport() throws {
        for data in [Data("<?xml version=\"1.0\"?><plist/>".utf8), Data("AEA1".utf8)] {
            let bundle = try fixtureBundle(resources: ["Rolyn Wallet.shortcut": data])
            XCTAssertThrowsError(try ApplePayShortcutPackage.exportURL(for: .wallet, bundle: bundle)) { error in
                guard case ApplePayShortcutPackage.InstallationError.invalidSignedShortcut(.wallet) = error else {
                    return XCTFail("Expected the invalid Wallet package error, got \(error)")
                }
            }
        }
    }

    func testBothIntentDescriptorsTargetTheInstalledAppAndPublishedIntent() throws {
        let bundleIdentifier = try XCTUnwrap(Bundle.main.bundleIdentifier)
        let metadataURL = try XCTUnwrap(Bundle.main.resourceURL)
            .appendingPathComponent("Metadata.appintents/extract.actionsdata")
        let metadata = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: metadataURL)) as? [String: Any])
        let published = try XCTUnwrap(metadata["actions"] as? [String: Any])
        for (file, intent) in [("Rolyn-Apple-Pay.plist", "LogExpenseIntent"),
                               ("Rolyn-Wallet.plist", "LogWalletNotificationIntent")] {
            let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .deletingLastPathComponent().appendingPathComponent("Tools/shortcuts/\(file)")
            let workflow = try XCTUnwrap(PropertyListSerialization.propertyList(
                from: Data(contentsOf: source), format: nil
            ) as? [String: Any])
            let actions = try XCTUnwrap(workflow["WFWorkflowActions"] as? [[String: Any]])
            let action = try XCTUnwrap(actions.first {
                ($0["WFWorkflowActionParameters"] as? [String: Any])?["AppIntentDescriptor"] != nil
            })
            let parameters = try XCTUnwrap(action["WFWorkflowActionParameters"] as? [String: Any])
            let descriptor = try XCTUnwrap(parameters["AppIntentDescriptor"] as? [String: Any])
            XCTAssertEqual(descriptor["BundleIdentifier"] as? String, bundleIdentifier,
                           "An action may parse as WFLinkAction while targeting the wrong installed app")
            XCTAssertEqual(descriptor["AppIntentIdentifier"] as? String, intent)
            XCTAssertEqual(action["WFWorkflowActionIdentifier"] as? String, "\(bundleIdentifier).\(intent)")
            XCTAssertNotNil(published[intent])
        }
    }

    private func fixtureBundle(resources: [String: Data]) throws -> Bundle {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShortcutFixture-\(UUID().uuidString).bundle", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": "test.shortcut.\(UUID().uuidString)",
                    "CFBundlePackageType": "BNDL", "CFBundleName": "ShortcutFixture"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: directory.appendingPathComponent("Info.plist"))
        for (name, data) in resources {
            try data.write(to: directory.appendingPathComponent(name))
        }
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return try XCTUnwrap(Bundle(url: directory))
    }
}

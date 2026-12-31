import XCTest
@testable import Rolyn

final class OnboardingGateTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "OnboardingGateTests"

    override func setUp() {
        super.setUp()
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testFreshInstallShowsOnboarding() {
        XCTAssertTrue(OnboardingGate.shouldShow(defaults: defaults, arguments: []))
        XCTAssertTrue(OnboardingGate.shouldShow(defaults: defaults, arguments: []))
    }

    func testCompletedInstallSkipsOnboarding() {
        OnboardingGate.markCompleted(defaults: defaults)
        XCTAssertFalse(OnboardingGate.shouldShow(defaults: defaults, arguments: []))
    }

    func testFinishingClearsTheAnswers() {
        defaults.set("bills", forKey: OnboardingGate.stepKey)
        OnboardingDraft(balance: 100).store(in: defaults)
        defaults.set("100", forKey: OnboardingGate.retiredKeys[0])
        OnboardingGate.markCompleted(defaults: defaults)
        for key in [OnboardingGate.stepKey, OnboardingGate.draftKey] + OnboardingGate.retiredKeys {
            XCTAssertNil(defaults.object(forKey: key), key)
        }
    }

    func testExistingInstallIsTreatedAsOnboarded() {
        for key in OnboardingGate.existingInstallKeys {
            UserDefaults().removePersistentDomain(forName: suite)
            defaults.set("value", forKey: key)
            XCTAssertFalse(OnboardingGate.shouldShow(defaults: defaults, arguments: []), key)
            XCTAssertTrue(defaults.bool(forKey: OnboardingGate.completedKey), key)
        }
    }

    func testInterruptedOnboardingResumesAfterRelaunch() {
        XCTAssertTrue(OnboardingGate.shouldShow(defaults: defaults, arguments: []))
        defaults.set("USD", forKey: "settings.mainCurrency")
        defaults.set("x", forKey: "settings.selectedWorkspaceId")
        XCTAssertTrue(OnboardingGate.shouldShow(defaults: defaults, arguments: []))
        XCTAssertFalse(defaults.bool(forKey: OnboardingGate.completedKey))
    }

    func testResetArgumentShowsOnboardingEvenForExistingInstalls() {
        OnboardingGate.markCompleted(defaults: defaults)
        defaults.set("x", forKey: "settings.selectedWorkspaceId")
        XCTAssertTrue(OnboardingGate.shouldShow(defaults: defaults, arguments: [OnboardingGate.resetArgument]))
        XCTAssertFalse(defaults.bool(forKey: OnboardingGate.completedKey))
    }

    func testOnlyTheSeededCashCountsAsUntouched() {
        let seeded = Account(
            id: Account.defaultCashId, name: "Cash", iconAsset: "banknote.fill", iconColorHex: 0x2FA84C,
            currency: .pln, initialBalance: .zero(.pln), sortOrder: 0, includeInBalance: true, isMain: true
        )
        XCTAssertTrue(seeded.isUntouchedPlaceholder)
        let edits: [(String, (inout Account) -> Void)] = [
            ("currency", { $0.currency = .usd; $0.initialBalance = .zero(.usd) }),
            ("balance", { $0.initialBalance = Money(amountMinor: 100, currency: .pln) }),
            ("name", { $0.name = "Wallet" }),
            ("color", { $0.iconColorHex = 0x123456 }),
            ("icon", { $0.iconAsset = "creditcard.fill" }),
            ("photo", { $0.imageData = Data([1]) }),
            ("excluded", { $0.includeInBalance = false }),
            ("not main", { $0.isMain = false }),
            ("order", { $0.sortOrder = 1 }),
        ]
        for (label, edit) in edits {
            var account = seeded
            edit(&account)
            XCTAssertFalse(account.isUntouchedPlaceholder, label)
        }
        let manual = Account(
            id: UUID(), name: "Cash", iconAsset: "banknote.fill", iconColorHex: 0x2FA84C,
            currency: .pln, initialBalance: .zero(.pln), sortOrder: 0, includeInBalance: true, isMain: true
        )
        XCTAssertFalse(manual.isUntouchedPlaceholder)
    }
}

import XCTest
@testable import Rolyn

final class ApplePayAutomationStatusTests: XCTestCase {
    func testOnlySavedPaymentsVerifyEachSource() throws {
        let defaults = try isolatedDefaults()
        let date = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let unsavedStates: [ApplePayAutomationStatus.State] = [
            .received, .queued, .needsAccount, .invalidAmount, .failed,
            .skipped, .duplicate, .noInput, .notAPayment,
        ]
        for source in [ApplePayCaptureSource.transaction, .walletNotification] {
            for state in unsavedStates {
                ApplePayAutomationStatus.erase(defaults: defaults)
                ApplePayAutomationStatus.record(state, source: source, at: date, defaults: defaults)
                let status = try XCTUnwrap(ApplePayAutomationStatus.load(source: source, defaults: defaults))
                XCTAssertEqual(status.state, state)
                XCTAssertEqual(status.source, source)
                XCTAssertEqual(status.date, date)
                XCTAssertNil(status.lastSuccessDate)
                XCTAssertFalse(status.hasSuccessfulPayment, "\(source): \(state)")
            }
            ApplePayAutomationStatus.record(.saved, source: source, at: date, defaults: defaults)
            XCTAssertEqual(ApplePayAutomationStatus.load(source: source, defaults: defaults)?.lastSuccessDate, date)
            XCTAssertEqual(ApplePayAutomationStatus.load(source: source, defaults: defaults)?.hasSuccessfulPayment, true)
        }
    }

    func testLastSuccessRemainsSeparateFromLaterFailuresAndIgnoredInputs() throws {
        let defaults = try isolatedDefaults()
        let savedAt = Date(timeIntervalSinceReferenceDate: 800_000_000)
        ApplePayAutomationStatus.record(.saved, source: .walletNotification, at: savedAt, defaults: defaults)
        for (index, state) in [ApplePayAutomationStatus.State.failed, .skipped, .noInput, .notAPayment, .queued].enumerated() {
            let attemptAt = savedAt.addingTimeInterval(Double(index + 1))
            ApplePayAutomationStatus.record(state, source: .walletNotification, at: attemptAt, defaults: defaults)
            let status = try XCTUnwrap(ApplePayAutomationStatus.load(source: .walletNotification, defaults: defaults))
            XCTAssertEqual(status.state, state)
            XCTAssertEqual(status.date, attemptAt)
            XCTAssertEqual(status.lastSuccessDate, savedAt)
            XCTAssertTrue(status.hasSuccessfulPayment)
        }
    }

    func testTapActivityCannotVerifyOrOverwriteWalletHistory() throws {
        let defaults = try isolatedDefaults()
        let walletSavedAt = Date(timeIntervalSinceReferenceDate: 800_000_000)
        ApplePayAutomationStatus.record(.saved, source: .walletNotification, at: walletSavedAt, defaults: defaults)
        let wallet = try XCTUnwrap(ApplePayAutomationStatus.load(source: .walletNotification, defaults: defaults))
        ApplePayAutomationStatus.record(.failed, source: .transaction, at: walletSavedAt.addingTimeInterval(1), defaults: defaults)
        XCTAssertEqual(ApplePayAutomationStatus.load(source: .walletNotification, defaults: defaults), wallet)
        XCTAssertEqual(ApplePayAutomationStatus.load(source: .transaction, defaults: defaults)?.hasSuccessfulPayment, false)
        XCTAssertEqual(ApplePayAutomationStatus.load(defaults: defaults)?.source, .transaction)
    }

    func testQueuedPaymentBecomesSuccessfulOnlyAfterItsLedgerSave() throws {
        let defaults = try isolatedDefaults()
        let receivedAt = Date(timeIntervalSinceReferenceDate: 800_000_000)
        ApplePayAutomationStatus.record(.queued, source: .walletNotification, at: receivedAt, defaults: defaults)
        XCTAssertEqual(ApplePayAutomationStatus.load(source: .walletNotification, defaults: defaults)?.hasSuccessfulPayment, false)
        let savedAt = receivedAt.addingTimeInterval(60)
        ApplePayAutomationStatus.record(.saved, source: .walletNotification, at: savedAt, defaults: defaults)
        let status = try XCTUnwrap(ApplePayAutomationStatus.load(source: .walletNotification, defaults: defaults))
        XCTAssertEqual(status.state, .saved)
        XCTAssertEqual(status.lastSuccessDate, savedAt)
        XCTAssertTrue(status.hasSuccessfulPayment)
    }

    func testLegacyRunWithoutSourceRemainsUnverifiedAndDoesNotMigrateToWallet() throws {
        let defaults = try isolatedDefaults()
        defaults.set(Data(#"{"state":"saved","date":800000000}"#.utf8), forKey: "applepay.lastRun.v1")
        let legacy = try XCTUnwrap(ApplePayAutomationStatus.load(defaults: defaults))
        XCTAssertEqual(legacy.state, .saved)
        XCTAssertNil(legacy.source)
        XCTAssertNil(legacy.lastSuccessDate)
        XCTAssertFalse(legacy.hasSuccessfulPayment)
        XCTAssertNil(ApplePayAutomationStatus.load(source: .transaction, defaults: defaults))
        XCTAssertNil(ApplePayAutomationStatus.load(source: .walletNotification, defaults: defaults))

        ApplePayAutomationStatus.record(.saved, defaults: defaults)
        XCTAssertEqual(ApplePayAutomationStatus.load(defaults: defaults)?.hasSuccessfulPayment, false)
        XCTAssertNil(ApplePayAutomationStatus.load(source: .walletNotification, defaults: defaults))
    }

    func testDuplicateCaptureDoesNotBorrowSuccessFromTheOtherSource() throws {
        let defaults = try isolatedDefaults()
        let date = Date(timeIntervalSinceReferenceDate: 800_000_000)
        ApplePayAutomationStatus.record(.saved, source: .transaction, at: date, defaults: defaults)
        ApplePayAutomationStatus.record(.duplicate, source: .walletNotification, at: date.addingTimeInterval(1), defaults: defaults)
        XCTAssertEqual(ApplePayAutomationStatus.load(source: .transaction, defaults: defaults)?.lastSuccessDate, date)
        XCTAssertNil(ApplePayAutomationStatus.load(source: .walletNotification, defaults: defaults)?.lastSuccessDate)
    }

    func testErasingStatusRemovesGlobalAndBothSourceHistories() throws {
        let defaults = try isolatedDefaults()
        ApplePayAutomationStatus.record(.saved, source: .transaction, defaults: defaults)
        ApplePayAutomationStatus.record(.saved, source: .walletNotification, defaults: defaults)
        ApplePayAutomationStatus.erase(defaults: defaults)
        XCTAssertNil(ApplePayAutomationStatus.load(defaults: defaults))
        XCTAssertNil(ApplePayAutomationStatus.load(source: .transaction, defaults: defaults))
        XCTAssertNil(ApplePayAutomationStatus.load(source: .walletNotification, defaults: defaults))
    }

    private func isolatedDefaults() throws -> UserDefaults {
        let suite = "ApplePayAutomationStatusTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }
}

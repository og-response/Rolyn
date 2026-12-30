import XCTest
@testable import Rolyn

final class ApplePayCaptureLedgerTests: XCTestCase {
    private let date = Date(timeIntervalSinceReferenceDate: 800_000_000)

    func testSamePurchasePairsAcrossSourcesWithNormalizedCurrencyAndCard() throws {
        let ledger = try isolatedLedger()
        XCTAssertNotNil(ledger.claim(amount: Decimal(string: "12.340")!, merchant: "Cafe Nero",
                                     source: .transaction, currencyCode: " pln ", card: " Visa •••• 1234 ", at: date))
        XCTAssertNil(ledger.claim(amount: Decimal(string: "12.34")!, merchant: "CAFE NERO",
                                  source: .walletNotification, currencyCode: "PLN", card: "VISA ending in 1234", at: date))
        XCTAssertNotNil(ledger.claim(amount: Decimal(string: "12.34")!, merchant: "Cafe Nero",
                                     source: .walletNotification, currencyCode: "PLN", card: "Visa •••• 1234", at: date.addingTimeInterval(61)),
                        "A pair consumes only one capture, so the next purchase remains an expense")
    }

    func testWalletFirstPairsWithTheSameCardTap() throws {
        let ledger = try isolatedLedger()
        XCTAssertNotNil(ledger.claim(amount: 5, merchant: "Shop", source: .walletNotification,
                                     currencyCode: "USD", card: "Apple Card", at: date))
        XCTAssertNil(ledger.claim(amount: 5, merchant: "Shop", source: .transaction,
                                  currencyCode: "usd", card: "APPLE CARD", at: date))
    }

    func testDifferentKnownCurrenciesAreSeparatePurchases() throws {
        let ledger = try isolatedLedger()
        XCTAssertNotNil(ledger.claim(amount: 5, merchant: "Shop", source: .transaction,
                                     currencyCode: "PLN", card: "Visa", at: date))
        XCTAssertNotNil(ledger.claim(amount: 5, merchant: "Shop", source: .walletNotification,
                                     currencyCode: "USD", card: "Visa", at: date))
        XCTAssertNil(ledger.claim(amount: 5, merchant: "Shop", source: .walletNotification,
                                  currencyCode: "PLN", card: "Visa", at: date),
                     "The different-currency capture must not consume the matching PLN capture")
    }

    func testDifferentCardsAreNotCollapsedEvenWithTheSameLastFour() throws {
        for (first, second) in [("Visa •••• 1234", "Visa •••• 5678"),
                                ("Monobank Black •••• 1234", "Revolut Visa •••• 1234"),
                                ("Personal Visa", "Business Visa")] {
            let ledger = try isolatedLedger()
            XCTAssertNotNil(ledger.claim(amount: 5, merchant: "Shop", source: .transaction,
                                         currencyCode: "PLN", card: first, at: date))
            XCTAssertNotNil(ledger.claim(amount: 5, merchant: "Shop", source: .walletNotification,
                                         currencyCode: "PLN", card: second, at: date), "\(first) / \(second)")
            XCTAssertNil(ledger.claim(amount: 5, merchant: "Shop", source: .walletNotification,
                                      currencyCode: "PLN", card: first, at: date))
        }
    }

    func testMissingOrAmbiguousIdentityDoesNotConsumeAKnownCardCapture() throws {
        let ledger = try isolatedLedger()
        XCTAssertNotNil(ledger.claim(amount: 5, merchant: "Shop", source: .transaction,
                                     currencyCode: "PLN", card: "Monobank Black", at: date))
        for (index, card) in ([nil, "", "Visa •••• 1234"] as [String?]).enumerated() {
            XCTAssertNotNil(ledger.claim(amount: 5, merchant: "Shop", source: .walletNotification,
                                         currencyCode: "PLN", card: card, at: date.addingTimeInterval(TimeInterval(61 * index))))
        }
        XCTAssertNil(ledger.claim(amount: 5, merchant: "Shop", source: .walletNotification,
                                  currencyCode: "PLN", card: "Monobank Black", at: date))
    }

    func testUnknownCurrencyDoesNotConsumeAKnownCurrencyCapture() throws {
        let ledger = try isolatedLedger()
        XCTAssertNotNil(ledger.claim(amount: 5, merchant: "Shop", source: .transaction,
                                     currencyCode: "PLN", at: date))
        XCTAssertNotNil(ledger.claim(amount: 5, merchant: "Shop", source: .walletNotification,
                                     currencyCode: " ", at: date))
        XCTAssertNil(ledger.claim(amount: 5, merchant: "Shop", source: .walletNotification,
                                  currencyCode: "PLN", at: date))
    }

    func testLegacyEntriesStillDecodeAndPairForLegacyCallers() throws {
        struct LegacyEntry: Encodable {
            let id: UUID
            let fingerprint: String
            let source: ApplePayCaptureSource
            let date: Date
        }
        let defaults = try isolatedDefaults()
        try SecureStorage.setEncryptedThrowing(
            [LegacyEntry(id: UUID(), fingerprint: "5|shop", source: .transaction, date: date)],
            forKey: "applepay.recentCaptures.v1", defaults: defaults
        )
        let ledger = ApplePayCaptureLedger(defaults: defaults)
        XCTAssertNil(ledger.claim(amount: 5, merchant: "Shop", source: .walletNotification, at: date))
        XCTAssertNotNil(ledger.claim(amount: 5, merchant: "Shop", source: .walletNotification, at: date.addingTimeInterval(61)))
    }

    func testKnownMetadataDoesNotPairAgainstALegacyUnknownEntry() throws {
        let ledger = try isolatedLedger()
        XCTAssertNotNil(ledger.claim(amount: 5, merchant: "Shop", source: .transaction, at: date))
        XCTAssertNotNil(ledger.claim(amount: 5, merchant: "Shop", source: .walletNotification,
                                     currencyCode: "PLN", card: "Visa", at: date))
    }

    func testBankFirstThenAppleTapAndWalletSaveOnce() throws {
        let ledger = try isolatedLedger()
        XCTAssertNotNil(ledger.claim(amount: money("24.5"), merchant: "Bolt", source: .bank, currencyCode: "PLN", at: date))
        XCTAssertNil(ledger.claim(amount: money("24.5"), merchant: "BOLT.EU", source: .transaction,
                                  currencyCode: "PLN", card: "Visa", at: date))
        XCTAssertNil(ledger.claim(amount: money("24.5"), merchant: "Bolt", source: .walletNotification,
                                  currencyCode: "PLN", card: "Visa", at: date))
    }

    func testAppleTapThenBankThenWalletSaveOnce() throws {
        let ledger = try isolatedLedger()
        XCTAssertNotNil(ledger.claim(amount: money("24.5"), merchant: "Bolt", source: .transaction,
                                     currencyCode: "PLN", card: "Visa", at: date))
        XCTAssertNil(ledger.claim(amount: money("24.5"), merchant: "Bolt", source: .bank, currencyCode: "PLN", at: date))
        XCTAssertNil(ledger.claim(amount: money("24.5"), merchant: "Bolt", source: .walletNotification,
                                  currencyCode: "PLN", card: "Visa", at: date))
    }

    func testWalletThenBankThenTapSaveOnce() throws {
        let ledger = try isolatedLedger()
        XCTAssertNotNil(ledger.claim(amount: money("24.5"), merchant: "Bolt", source: .walletNotification,
                                     currencyCode: "PLN", card: "Visa", at: date))
        XCTAssertNil(ledger.claim(amount: money("24.5"), merchant: "Bolt", source: .bank, currencyCode: "PLN", at: date))
        XCTAssertNil(ledger.claim(amount: money("24.5"), merchant: "Bolt", source: .transaction,
                                  currencyCode: "PLN", card: "Visa", at: date))
    }

    func testBankMerchantMatchesASharedWordIgnoringCaseAndDiacritics() throws {
        let ledger = try isolatedLedger()
        XCTAssertNotNil(ledger.claim(amount: money("12"), merchant: "Żabka Polska", source: .transaction,
                                     currencyCode: "PLN", card: "Visa", at: date))
        XCTAssertNil(ledger.claim(amount: money("12"), merchant: "ZABKA", source: .bank, currencyCode: "PLN", at: date))
        XCTAssertNotNil(ledger.claim(amount: money("7"), merchant: "Łódź Bar", source: .walletNotification,
                                     currencyCode: "PLN", at: date))
        XCTAssertNil(ledger.claim(amount: money("7"), merchant: "LODZ", source: .bank, currencyCode: "PLN", at: date))
    }

    func testBankMerchantWithoutASharedWordDoesNotMatch() throws {
        let ledger = try isolatedLedger()
        XCTAssertNotNil(ledger.claim(amount: money("12"), merchant: "Bolt", source: .transaction,
                                     currencyCode: "PLN", card: "Visa", at: date))
        XCTAssertNotNil(ledger.claim(amount: money("12"), merchant: "Uber", source: .bank, currencyCode: "PLN", at: date))
    }

    func testEmptyMerchantNeverMatchesABankReport() throws {
        let ledger = try isolatedLedger()
        XCTAssertNotNil(ledger.claim(amount: money("12"), merchant: "Bolt", source: .transaction,
                                     currencyCode: "PLN", card: "Visa", at: date))
        XCTAssertNotNil(ledger.claim(amount: money("12"), merchant: "", source: .bank, currencyCode: "PLN", at: date))
        XCTAssertNotNil(ledger.claim(amount: money("15"), merchant: "", source: .transaction,
                                     currencyCode: "PLN", card: "Visa", at: date))
        XCTAssertNotNil(ledger.claim(amount: money("15"), merchant: "Bolt", source: .bank, currencyCode: "PLN", at: date))
    }

    func testBankIgnoresCardButAppleCardsStillMustAgree() throws {
        let ledger = try isolatedLedger()
        XCTAssertNotNil(ledger.claim(amount: money("5"), merchant: "Shop", source: .transaction,
                                     currencyCode: "PLN", card: "Visa", at: date))
        XCTAssertNil(ledger.claim(amount: money("5"), merchant: "Shop", source: .bank, currencyCode: "PLN", at: date))
        XCTAssertNotNil(ledger.claim(amount: money("5"), merchant: "Shop", source: .walletNotification,
                                     currencyCode: "PLN", card: "Monobank", at: date))
    }

    func testBankNeedsEqualAmountAndCurrency() throws {
        let ledger = try isolatedLedger()
        XCTAssertNotNil(ledger.claim(amount: money("5"), merchant: "Shop", source: .bank, currencyCode: "PLN", at: date))
        XCTAssertNotNil(ledger.claim(amount: money("5"), merchant: "Shop", source: .transaction,
                                     currencyCode: "USD", card: "Visa", at: date))
        XCTAssertNotNil(ledger.claim(amount: money("6"), merchant: "Shop", source: .transaction,
                                     currencyCode: "PLN", card: "Visa", at: date))
        XCTAssertNil(ledger.claim(amount: money("5"), merchant: "Shop", source: .transaction,
                                  currencyCode: "PLN", card: "Visa", at: date))
    }

    func testBankPairsOnlyInsideTheWindow() throws {
        let ledger = try isolatedLedger()
        XCTAssertNotNil(ledger.claim(amount: money("5"), merchant: "Shop", source: .bank, currencyCode: "PLN", at: date))
        XCTAssertNotNil(ledger.claim(amount: money("5"), merchant: "Shop", source: .transaction, currencyCode: "PLN",
                                     card: "Visa", at: date.addingTimeInterval(ApplePayCaptureLedger.pairingWindow)))
    }

    func testSecondBankPurchaseWithTheSameAmountIsStillSaved() throws {
        let ledger = try isolatedLedger()
        XCTAssertNotNil(ledger.claim(amount: money("5"), merchant: "Shop", source: .transaction,
                                     currencyCode: "PLN", card: "Visa", at: date))
        XCTAssertNil(ledger.claim(amount: money("5"), merchant: "Shop", source: .bank, currencyCode: "PLN", at: date))
        XCTAssertNotNil(ledger.claim(amount: money("5"), merchant: "Shop", source: .bank, currencyCode: "PLN", at: date.addingTimeInterval(61)))
    }

    @MainActor
    func testBankCaptureSavesNothingWhenAppleClaimedFirst() async throws {
        let ledger = ApplePayCaptureLedger(defaults: try isolatedDefaults())
        XCTAssertNotNil(ledger.claim(amount: money("24.5"), merchant: "Bolt", source: .transaction,
                                     currencyCode: "PLN", card: "Visa"))
        var calls = 0
        do {
            _ = try await BankCapture(ledger: ledger).save(try bankExpense("24.5", merchant: "Bolt")) { _ in
                calls += 1
                throw CancellationError()
            }
            XCTFail("expected duplicate")
        } catch {
            XCTAssertEqual(String(describing: error), "already saved")
        }
        XCTAssertEqual(calls, 0)
    }

    @MainActor
    func testBankCaptureReleasesItsClaimWhenTheSaveFails() async throws {
        let ledger = ApplePayCaptureLedger(defaults: try isolatedDefaults())
        let capture = BankCapture(ledger: ledger)
        let expense = try bankExpense("24.5", merchant: "Bolt")
        do {
            _ = try await capture.save(expense) { _ in throw CancellationError() }
            XCTFail("expected the save failure")
        } catch is CancellationError {
        }
        let receipt = try await capture.save(expense) { receipt(for: $0) }
        XCTAssertEqual(receipt.title, "Bolt")
        XCTAssertNil(ledger.claim(amount: money("24.5"), merchant: "Bolt", source: .transaction,
                                  currencyCode: "PLN", card: "Visa"),
                     "The bank save that succeeded now pairs with the Apple Pay report")
    }

    @MainActor
    func testBankIncomeIsNeverClaimed() async throws {
        let ledger = ApplePayCaptureLedger(defaults: try isolatedDefaults())
        let income = try bankExpense("24.5", merchant: "Bolt", isIncome: true)
        _ = try await BankCapture(ledger: ledger).save(income) { receipt(for: $0) }
        XCTAssertNotNil(ledger.claim(amount: money("24.5"), merchant: "Bolt", source: .transaction,
                                     currencyCode: "PLN", card: "Visa"))
    }

    @MainActor
    func testBankCaptureTreatsTheUnnamedTitleAsNoMerchant() async throws {
        let ledger = ApplePayCaptureLedger(defaults: try isolatedDefaults())
        XCTAssertNotNil(ledger.claim(amount: money("24.5"), merchant: "Bank Fees", source: .transaction,
                                     currencyCode: "PLN", card: "Visa"))
        let unnamed = try bankExpense("24.5", merchant: BankCapture.unnamedTitle)
        _ = try await BankCapture(ledger: ledger).save(unnamed) { receipt(for: $0) }
    }

    func testBankSmsAndBankNotificationAboutOnePaymentSaveOnceInEitherOrder() throws {
        let smsFirst = try isolatedLedger()
        XCTAssertNotNil(smsFirst.claim(amount: money("24.5"), merchant: "Bolt", source: .bankMessage, currencyCode: "PLN", at: date))
        XCTAssertNil(smsFirst.claim(amount: money("24.5"), merchant: "BOLT.EU", source: .bank, currencyCode: "PLN", at: date))

        let notificationFirst = try isolatedLedger()
        XCTAssertNotNil(notificationFirst.claim(amount: money("24.5"), merchant: "Bolt", source: .bank, currencyCode: "PLN", at: date))
        XCTAssertNil(notificationFirst.claim(amount: money("24.5"), merchant: "Bolt", source: .bankMessage, currencyCode: "PLN", at: date))
    }

    func testBankSmsAndBankNotificationStillSaveOnceWhenTapAndWalletArrive() throws {
        let ledger = try isolatedLedger()
        XCTAssertNotNil(ledger.claim(amount: money("24.5"), merchant: "Bolt", source: .transaction,
                                     currencyCode: "PLN", card: "Visa", at: date))
        XCTAssertNil(ledger.claim(amount: money("24.5"), merchant: "Bolt", source: .bankMessage, currencyCode: "PLN", at: date))
        XCTAssertNil(ledger.claim(amount: money("24.5"), merchant: "Bolt", source: .bank, currencyCode: "PLN", at: date))
        XCTAssertNil(ledger.claim(amount: money("24.5"), merchant: "Bolt", source: .walletNotification,
                                  currencyCode: "PLN", card: "Visa", at: date))
    }

    func testTwoReportsFromTheSameBankSmsSourceAreTwoPurchases() throws {
        let ledger = try isolatedLedger()
        XCTAssertNotNil(ledger.claim(amount: money("5"), merchant: "Shop", source: .bankMessage, currencyCode: "PLN", at: date))
        XCTAssertNotNil(ledger.claim(amount: money("5"), merchant: "Shop", source: .bankMessage, currencyCode: "PLN", at: date.addingTimeInterval(61)))
    }

    func testBankWithoutCurrencyPairsWithAppleReportThatHasNone() throws {
        let appleFirst = try isolatedLedger()
        XCTAssertNotNil(appleFirst.claim(amount: money("24.5"), merchant: "Bolt", source: .transaction,
                                         currencyCode: nil, card: "Visa", at: date))
        XCTAssertNil(appleFirst.claim(amount: money("24.5"), merchant: "Bolt", source: .bank, currencyCode: "PLN", at: date))

        let bankFirst = try isolatedLedger()
        XCTAssertNotNil(bankFirst.claim(amount: money("24.5"), merchant: "Bolt", source: .bankMessage, currencyCode: "PLN", at: date))
        XCTAssertNil(bankFirst.claim(amount: money("24.5"), merchant: "Bolt", source: .walletNotification,
                                     currencyCode: nil, card: "Visa", at: date))
    }

    func testBankWithoutCurrencyNeedsTheSameAmountMerchantAndWindow() throws {
        let ledger = try isolatedLedger()
        XCTAssertNotNil(ledger.claim(amount: money("24.5"), merchant: "Bolt", source: .transaction,
                                     currencyCode: nil, card: "Visa", at: date))
        XCTAssertNotNil(ledger.claim(amount: money("24.5"), merchant: "Uber", source: .bank, currencyCode: "PLN", at: date))
        XCTAssertNotNil(ledger.claim(amount: money("14"), merchant: "Bolt", source: .bank, currencyCode: "PLN", at: date))
        XCTAssertNotNil(ledger.claim(amount: money("24.5"), merchant: "Bolt", source: .bank, currencyCode: "PLN",
                                     at: date.addingTimeInterval(ApplePayCaptureLedger.pairingWindow)))
    }

    func testCurrencyAdoptedFromAPairBlocksALaterDifferentCurrency() throws {
        let ledger = try isolatedLedger()
        XCTAssertNotNil(ledger.claim(amount: money("24.5"), merchant: "Bolt", source: .transaction,
                                     currencyCode: nil, card: "Visa", at: date))
        XCTAssertNil(ledger.claim(amount: money("24.5"), merchant: "Bolt", source: .bank, currencyCode: "PLN", at: date))
        XCTAssertNotNil(ledger.claim(amount: money("24.5"), merchant: "Bolt", source: .bankMessage, currencyCode: "USD", at: date))
    }

    @MainActor
    func testBankMessageCaptureSavesNothingWhenAppleClaimedFirst() async throws {
        let ledger = ApplePayCaptureLedger(defaults: try isolatedDefaults())
        XCTAssertNotNil(ledger.claim(amount: money("24.5"), merchant: "Bolt", source: .transaction,
                                     currencyCode: "PLN", card: "Visa"))
        var calls = 0
        do {
            _ = try await BankCapture(ledger: ledger, source: .bankMessage).save(try bankExpense("24.5", merchant: "Bolt")) { _ in
                calls += 1
                throw CancellationError()
            }
            XCTFail("expected duplicate")
        } catch {
            XCTAssertEqual(String(describing: error), "already saved")
        }
        XCTAssertEqual(calls, 0)
    }

    func testSameSourceRepeatWithinAMinuteIsADuplicateInEitherOrder() throws {
        let ledger = try isolatedLedger()
        XCTAssertNotNil(ledger.claim(amount: money("12"), merchant: "Shop", source: .transaction,
                                     currencyCode: "PLN", card: "Visa", at: date.addingTimeInterval(30)))
        XCTAssertNil(ledger.claim(amount: money("12"), merchant: "Shop", source: .transaction,
                                  currencyCode: "PLN", card: "Visa", at: date),
                     "The repeat may come before the first report in time")
        XCTAssertNil(ledger.claim(amount: money("12"), merchant: "Shop", source: .transaction,
                                  currencyCode: "PLN", card: "Visa", at: date.addingTimeInterval(90)),
                     "Exactly 60 seconds after the first report is still a duplicate")
        XCTAssertNotNil(ledger.claim(amount: money("12"), merchant: "Shop", source: .transaction,
                                     currencyCode: "PLN", card: "Visa", at: date.addingTimeInterval(91)))
    }

    func testDuplicatesDoNotExtendTheMinute() throws {
        let ledger = try isolatedLedger()
        XCTAssertNotNil(ledger.claim(amount: money("12"), merchant: "Shop", source: .transaction,
                                     currencyCode: "PLN", card: "Visa", at: date))
        XCTAssertNil(ledger.claim(amount: money("12"), merchant: "Shop", source: .transaction,
                                  currencyCode: "PLN", card: "Visa", at: date.addingTimeInterval(50)))
        XCTAssertNotNil(ledger.claim(amount: money("12"), merchant: "Shop", source: .transaction,
                                     currencyCode: "PLN", card: "Visa", at: date.addingTimeInterval(100)),
                        "The minute counts from the first report, so 100 seconds is a new purchase")
    }

    func testRepeatDoesNotUseUpAnotherUnpairedEntry() throws {
        let ledger = try isolatedLedger()
        XCTAssertNotNil(ledger.claim(amount: money("12"), merchant: "Shop", source: .transaction,
                                     currencyCode: "PLN", card: "Visa", at: date))
        XCTAssertNotNil(ledger.claim(amount: money("12"), merchant: "Shop", source: .transaction,
                                     currencyCode: "PLN", card: "Visa", at: date.addingTimeInterval(120)))
        XCTAssertNil(ledger.claim(amount: money("12"), merchant: "Shop", source: .bank, currencyCode: "PLN",
                                  at: date.addingTimeInterval(130)))
        XCTAssertNil(ledger.claim(amount: money("12"), merchant: "Shop", source: .bank, currencyCode: "PLN",
                                  at: date.addingTimeInterval(140)), "The bank repeat is a duplicate")
        XCTAssertNil(ledger.claim(amount: money("12"), merchant: "Shop", source: .bank, currencyCode: "PLN",
                                  at: date.addingTimeInterval(200)),
                     "The second tap is still unpaired, so this bank report pairs with it")
    }

    func testPerSourceMinuteStartsWhenThatSourcePairs() throws {
        let ledger = try isolatedLedger()
        XCTAssertNotNil(ledger.claim(amount: money("12"), merchant: "Shop", source: .transaction,
                                     currencyCode: "PLN", card: "Visa", at: date))
        XCTAssertNil(ledger.claim(amount: money("12"), merchant: "Shop", source: .bank, currencyCode: "PLN",
                                  at: date.addingTimeInterval(300)))
        XCTAssertNil(ledger.claim(amount: money("12"), merchant: "Shop", source: .bank, currencyCode: "PLN",
                                  at: date.addingTimeInterval(330)))
        XCTAssertNotNil(ledger.claim(amount: money("12"), merchant: "Shop", source: .bank, currencyCode: "PLN",
                                     at: date.addingTimeInterval(361)),
                        "61 seconds after the bank report that paired")
    }

    func testBankRepeatNeedsTheSameAmountCurrencyAndMerchantOrSharedWord() throws {
        let ledger = try isolatedLedger()
        XCTAssertNotNil(ledger.claim(amount: money("5"), merchant: "Bolt", source: .bank, currencyCode: "PLN", at: date))
        XCTAssertNotNil(ledger.claim(amount: money("5"), merchant: "Uber", source: .bank, currencyCode: "PLN",
                                     at: date.addingTimeInterval(10)),
                        "No shared merchant word, so this is another purchase")
        XCTAssertNil(ledger.claim(amount: money("5"), merchant: "BOLT.EU", source: .bank, currencyCode: "PLN",
                                  at: date.addingTimeInterval(10)),
                     "Shares the word Bolt with the first bank report")
        XCTAssertNotNil(ledger.claim(amount: money("5"), merchant: "Bolt", source: .bank, currencyCode: nil,
                                     at: date.addingTimeInterval(10)),
                        "An unknown currency is not the same currency")
    }

    func testTwoEmptyBankMerchantsAreTheSameMerchant() throws {
        let ledger = try isolatedLedger()
        XCTAssertNotNil(ledger.claim(amount: money("7"), merchant: "", source: .bank, currencyCode: "PLN", at: date))
        XCTAssertNil(ledger.claim(amount: money("7"), merchant: "", source: .bank, currencyCode: "PLN",
                                  at: date.addingTimeInterval(10)))
    }

    func testReleasedClaimLetsTheRepeatBeSaved() throws {
        let ledger = try isolatedLedger()
        let claim = try XCTUnwrap(ledger.claim(amount: money("12"), merchant: "Shop", source: .transaction,
                                               currencyCode: "PLN", card: "Visa", at: date))
        ledger.release(claim)
        XCTAssertNotNil(ledger.claim(amount: money("12"), merchant: "Shop", source: .transaction,
                                     currencyCode: "PLN", card: "Visa", at: date.addingTimeInterval(10)))
    }

    func testLegacyEntryRepeatsOnItsEntryDateForTheFirstSourceOnly() throws {
        let defaults = try isolatedDefaults()
        try SecureStorage.setEncryptedThrowing(
            [SourcesEntry(id: UUID(), fingerprint: "5|shop", sources: [.transaction, .bank], date: date,
                          currencyCode: "PLN", card: "visa")],
            forKey: "applepay.recentCaptures.v1", defaults: defaults
        )
        let ledger = ApplePayCaptureLedger(defaults: defaults)
        XCTAssertNil(ledger.claim(amount: 5, merchant: "Shop", source: .transaction, currencyCode: "PLN", card: "Visa",
                                  at: date.addingTimeInterval(10)))
        XCTAssertNotNil(ledger.claim(amount: 5, merchant: "Shop", source: .bank, currencyCode: "PLN",
                                     at: date.addingTimeInterval(10)),
                        "The bank source of a legacy entry has no repeat time")
    }

    @MainActor
    func testBankRepeatIsMeasuredWhenItArrivesNotWhenItLeavesTheGate() async throws {
        let defaults = try isolatedDefaults()
        try SecureStorage.setEncryptedThrowing(
            [SourcesEntry(id: UUID(), fingerprint: "24.5|bolt", sources: [.bank], date: Date().addingTimeInterval(-59.5),
                          currencyCode: "PLN", card: nil)],
            forKey: "applepay.recentCaptures.v1", defaults: defaults
        )
        let ledger = ApplePayCaptureLedger(defaults: defaults)
        let holder = Task { try await CaptureGate.run { try await Task.sleep(nanoseconds: 1_000_000_000) } }
        try await Task.sleep(nanoseconds: 50_000_000)
        var calls = 0
        do {
            _ = try await BankCapture(ledger: ledger).save(try bankExpense("24.5", merchant: "Bolt")) { expense in
                calls += 1
                return receipt(for: expense)
            }
            XCTFail("expected duplicate")
        } catch {
            XCTAssertEqual(String(describing: error), "already saved")
        }
        XCTAssertEqual(calls, 0)
        try await holder.value
    }

    private struct SourcesEntry: Encodable {
        let id: UUID
        let fingerprint: String
        let sources: [ApplePayCaptureSource]
        let date: Date
        let currencyCode: String?
        let card: String?
    }

    private func money(_ text: String) -> Decimal {
        Decimal(string: text)!
    }

    private func bankExpense(_ amount: String, merchant: String, isIncome: Bool = false) throws -> OlynRequest.Expense {
        let currency = try XCTUnwrap(OlynRequest.currency("PLN"))
        return OlynRequest.Expense(money: try XCTUnwrap(Money(validating: money(amount), currency: currency)),
                                   title: merchant, isIncome: isIncome)
    }

    private func receipt(for expense: OlynRequest.Expense) -> OlynExpenseReceipt {
        OlynExpenseReceipt(id: UUID(), title: expense.title, money: expense.money, accountName: "Test",
                           categoryName: nil, categoryIcon: "receipt", categoryColor: 0, isIncome: expense.isIncome)
    }

    private func isolatedLedger() throws -> ApplePayCaptureLedger {
        ApplePayCaptureLedger(defaults: try isolatedDefaults())
    }

    private func isolatedDefaults() throws -> UserDefaults {
        let suite = "ApplePayCaptureLedgerTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }
}

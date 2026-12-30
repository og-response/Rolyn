import XCTest
import CoreGraphics
@testable import Rolyn

@MainActor
final class ReceiptScanFlowTests: XCTestCase {

    private func makeLoadedViewModel() async throws -> AddTransactionViewModel {
        let deps = AppDependencies(inMemory: true)
        try await deps.bootstrap()
        let viewModel = AddTransactionViewModel(deps: deps)
        await viewModel.load()
        return viewModel
    }

    private func receipt(
        currency: Currency,
        merchant: String?,
        totalMinor: Int?,
        date: Date?,
        items: [(String, Int)] = []
    ) -> ScannedReceipt {
        ScannedReceipt(
            merchant: merchant,
            purchasedAt: date,
            currency: currency,
            subtotal: nil,
            tax: nil,
            total: totalMinor.map { Money(amountMinor: $0, currency: currency) },
            lineItems: items.map { ScannedLineItem(name: $0.0, amount: Money(amountMinor: $0.1, currency: currency)) },
            rawText: ""
        )
    }

    // MARK: - Prefill onto the Add screen

    func testApplyScanPrefillsAmountMerchantDateAndFlagsReview() async throws {
        let viewModel = try await makeLoadedViewModel()
        let currency = try XCTUnwrap(viewModel.selectedAccount?.currency)
        let date = Date(timeIntervalSince1970: 1_753_000_000)

        await viewModel.applyScan(receipt(currency: currency, merchant: "Whole Foods", totalMinor: 839, date: date))

        XCTAssertEqual(viewModel.comment, "Whole Foods")
        XCTAssertEqual(viewModel.date, date)
        let transaction = try XCTUnwrap(viewModel.makeTransaction())
        XCTAssertEqual(transaction.money.amountMinor, 839)
        XCTAssertTrue(transaction.needsReview, "a scan flags the expense for review")
    }

    func testApplyScanDoesNotOverwriteExistingComment() async throws {
        let viewModel = try await makeLoadedViewModel()
        let currency = try XCTUnwrap(viewModel.selectedAccount?.currency)
        viewModel.comment = "Note"

        await viewModel.applyScan(receipt(currency: currency, merchant: "Biedronka", totalMinor: 500, date: nil))

        XCTAssertEqual(viewModel.comment, "Note")
    }

    func testApplyScanSelectsGroceryCategoryAndMerchant() async throws {
        let viewModel = try await makeLoadedViewModel()
        let currency = try XCTUnwrap(viewModel.selectedAccount?.currency)

        await viewModel.applyScan(receipt(currency: currency, merchant: "Biedronka", totalMinor: 500, date: nil))

        XCTAssertEqual(viewModel.selectedCategory?.id, CategorySeed.ID.groceries)
        let transaction = try XCTUnwrap(viewModel.makeTransaction())
        XCTAssertEqual(transaction.originalMerchantName, "Biedronka")
        XCTAssertEqual(transaction.merchantId, MerchantSeed.ID.biedronka)
    }

    func testApplyScanPrefersExistingMerchantCategory() async throws {
        let viewModel = try await makeLoadedViewModel()
        let currency = try XCTUnwrap(viewModel.selectedAccount?.currency)
        let food = try XCTUnwrap(viewModel.categories.first {
            $0.id == CategorySeed.ID.food
        })
        let shop = Category(
            id: UUID(),
            workspaceId: food.workspaceId ?? viewModel.selectedAccount?.workspaceId,
            name: "Żabka",
            icon: "cart.fill",
            colorHex: food.colorHex,
            parentId: food.id,
            kind: .expense,
            imageData: Data([0x89, 0x50, 0x4E, 0x47])
        )
        try await viewModel.createCategory(shop)
        viewModel.selectCategory(categoryId: Category.uncategorizedId, subcategoryId: nil)

        await viewModel.applyScan(receipt(currency: currency, merchant: "ZABKA", totalMinor: 320, date: nil))

        XCTAssertEqual(viewModel.selectedCategory?.id, shop.id)
        XCTAssertEqual(viewModel.selectedCategory?.imageData, shop.imageData)
    }

    // MARK: - Saving straight from the review screen

    func testReviewSavesTheEditedReceipt() async throws {
        let viewModel = try await makeLoadedViewModel()
        let currency = try XCTUnwrap(viewModel.selectedAccount?.currency)
        await viewModel.beginScanReview(receipt(currency: currency, merchant: "Biedronka", totalMinor: 500, date: nil))
        let coffee = try XCTUnwrap(viewModel.categories.first { $0.id == CategorySeed.ID.coffee })
        viewModel.selectCategory(categoryId: try XCTUnwrap(coffee.parentId), subcategoryId: coffee.id)

        let saved = try XCTUnwrap(viewModel.finishScanReview(
            receipt(currency: currency, merchant: "Corner shop", totalMinor: 1_250, date: nil)
        ))

        XCTAssertEqual(saved.money.amountMinor, 1_250)
        XCTAssertEqual(saved.subcategoryId, coffee.id, "the category picked on the review screen wins over the guess")
        XCTAssertEqual(saved.comment, "Corner shop")
        XCTAssertEqual(saved.originalMerchantName, "Corner shop")
        XCTAssertNil(saved.merchantId, "a renamed shop is no longer the recognised one")
        XCTAssertTrue(saved.needsReview)
    }

    func testReviewGoesBackToTheFormWhenItCannotSave() async throws {
        let viewModel = try await makeLoadedViewModel()
        let currency = try XCTUnwrap(viewModel.selectedAccount?.currency)
        let other: Currency = currency == .eur ? .usd : .eur

        XCTAssertNil(viewModel.finishScanReview(
            receipt(currency: other, merchant: "Kiosk", totalMinor: 700, date: nil)
        ), "seven euros must not be saved as seven of the account's currency")
        XCTAssertNil(viewModel.finishScanReview(
            receipt(currency: currency, merchant: "Kiosk", totalMinor: nil, date: nil)
        ))
        XCTAssertEqual(viewModel.comment, "Kiosk")
    }

    func testScanningAgainStartsClean() async throws {
        let viewModel = try await makeLoadedViewModel()
        let currency = try XCTUnwrap(viewModel.selectedAccount?.currency)
        await viewModel.beginScanReview(receipt(currency: currency, merchant: "Biedronka", totalMinor: 500, date: nil))

        await viewModel.beginScanReview(receipt(currency: currency, merchant: nil, totalMinor: nil, date: nil))

        XCTAssertEqual(viewModel.comment, "")
        XCTAssertEqual(viewModel.selectedCategoryId, Category.uncategorizedId)
        XCTAssertFalse(viewModel.canSave)
    }

    // MARK: - Per-item split

    func testSplitProducesOneExpensePerItemInAccountCurrency() async throws {
        let viewModel = try await makeLoadedViewModel()
        let currency = try XCTUnwrap(viewModel.selectedAccount?.currency)
        let date = Date(timeIntervalSince1970: 1_753_000_000)

        let transactions = viewModel.makeSplitTransactions(
            items: [
                ScannedLineItem(name: "Latte", amount: Money(amountMinor: 1_299, currency: currency)),
                ScannedLineItem(name: "Croissant", amount: Money(amountMinor: 500, currency: currency)),
            ],
            currency: currency,
            merchant: "Coffee Bar",
            date: date
        )

        XCTAssertEqual(transactions.count, 2)
        XCTAssertEqual(transactions.map(\.money.amountMinor), [1_299, 500])
        XCTAssertTrue(transactions.allSatisfy { $0.money.currency == currency })
        XCTAssertTrue(transactions.allSatisfy { $0.needsReview })
        XCTAssertTrue(transactions.allSatisfy { $0.date == date })
        XCTAssertTrue(transactions.allSatisfy { $0.accountId == viewModel.selectedAccount?.id })
        XCTAssertEqual(transactions.first?.comment, "Coffee Bar · Latte")
    }

    func testSplitDropsZeroAmountItems() async throws {
        let viewModel = try await makeLoadedViewModel()
        let currency = try XCTUnwrap(viewModel.selectedAccount?.currency)

        let transactions = viewModel.makeSplitTransactions(
            items: [
                ScannedLineItem(name: "Real", amount: Money(amountMinor: 300, currency: currency)),
                ScannedLineItem(name: "Free", amount: Money(amountMinor: 0, currency: currency)),
            ],
            currency: currency, merchant: nil, date: Date()
        )

        XCTAssertEqual(transactions.count, 1)
        XCTAssertEqual(transactions.first?.comment, "Real")
    }

    // MARK: - Review VM chooses single vs split

    func testReviewDefaultsToSingleEvenWithItems() {
        let vm = ReceiptScanViewModel(defaultCurrency: .pln, now: Date())
        vm.ingest(receipt(
            currency: .pln, merchant: "Shop", totalMinor: 900, date: nil,
            items: [("A", 400), ("B", 500)]
        ))

        guard case .single(let confirmed) = vm.result() else {
            return XCTFail("default must be single")
        }
        XCTAssertEqual(confirmed.total?.amountMinor, 900)
    }

    func testReviewSplitsWhenToggledOn() {
        let vm = ReceiptScanViewModel(defaultCurrency: .pln, now: Date())
        vm.ingest(receipt(
            currency: .pln, merchant: "Shop", totalMinor: 900, date: nil,
            items: [("A", 400), ("B", 500)]
        ))
        vm.splitItems = true

        guard case .split(let items, _, _, _) = vm.result() else {
            return XCTFail("expected split")
        }
        XCTAssertEqual(items.map(\.amount.amountMinor), [400, 500])
    }

    func testSplitToggleNeedsAtLeastTwoItems() {
        let vm = ReceiptScanViewModel(defaultCurrency: .pln, now: Date())
        vm.ingest(receipt(
            currency: .pln, merchant: "Shop", totalMinor: 400, date: nil,
            items: [("A", 400)]
        ))
        vm.splitItems = true

        XCTAssertFalse(vm.canSplit)
        guard case .single = vm.result() else {
            return XCTFail("one item can't split")
        }
    }

    // MARK: - recognize() with an injected recognizer (camera-free)

    func testRecognizeIngestsRecognizerResultAndEntersReview() async {
        let date = Date(timeIntervalSince1970: 1_753_000_000)
        let canned = receipt(currency: .pln, merchant: "Whole Foods", totalMinor: 839, date: date)
        let vm = ReceiptScanViewModel(
            defaultCurrency: .pln,
            now: Date(timeIntervalSince1970: 0),
            recognizer: StubRecognizer(result: canned)
        )

        await vm.recognize([Self.pixel])

        XCTAssertEqual(vm.stage, .review)
        XCTAssertEqual(vm.merchant, "Whole Foods")
        XCTAssertEqual(vm.amountText, "8,39")
        XCTAssertEqual(vm.date, date)
    }

    func testRecognizeFailureEntersFailedStage() async {
        let vm = ReceiptScanViewModel(
            defaultCurrency: .pln,
            now: Date(),
            recognizer: FailingRecognizer()
        )

        await vm.recognize([Self.pixel])

        XCTAssertEqual(vm.stage, .failed)
        XCTAssertNotNil(vm.errorMessage)
    }

    /// A throwaway 1×1 page: `recognize` early-returns on an empty array, so the
    /// injected recognizer (which ignores the pixels) needs one page to be reached.
    private static let pixel: CGImage = {
        let context = CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        return context.makeImage()!
    }()
}

/// Returns a canned receipt without touching Vision — the seam that makes
/// `recognize()` testable.
private struct StubRecognizer: ReceiptRecognizing {
    let result: ScannedReceipt
    func recognize(images: [CGImage], defaultCurrency: Currency, now: Date) async throws -> ScannedReceipt {
        result
    }
}

private struct FailingRecognizer: ReceiptRecognizing {
    struct Boom: Error {}
    func recognize(images: [CGImage], defaultCurrency: Currency, now: Date) async throws -> ScannedReceipt {
        throw Boom()
    }
}

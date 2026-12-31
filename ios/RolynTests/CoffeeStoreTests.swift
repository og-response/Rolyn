import StoreKit
import StoreKitTest
import XCTest
@testable import Rolyn

@MainActor
final class CoffeeStoreTests: XCTestCase {
    private var session: SKTestSession!

    override func setUp() async throws {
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

    func testTheMenuHasAPriceForEveryCoffee() async {
        let store = CoffeeStore()
        await store.load()
        XCTAssertEqual(store.menu, .open)
        for coffee in Coffee.allCases { XCTAssertNotNil(store.price(of: coffee), coffee.title) }
    }

    func testClosingTheScreenWhileItLoadsIsNotAnError() async {
        let store = CoffeeStore()
        let screen = Task { await store.load() }
        screen.cancel()
        await screen.value
        XCTAssertEqual(store.menu, .loading)
        await store.load()
        XCTAssertEqual(store.menu, .open)
    }

    func testABoughtCoffeeIsThankedAndFinished() async {
        let store = CoffeeStore()
        await store.load()
        await store.buy(.espresso) { try await $0.purchase() }
        XCTAssertEqual(store.outcome, .thanks)
        XCTAssertNil(store.buying)
        for await _ in StoreKit.Transaction.unfinished { XCTFail("An unfinished coffee would arrive again at every start") }
    }

    func testTheSameCoffeeCanBeBoughtTwice() async {
        let store = CoffeeStore()
        await store.load()
        for _ in 0..<2 {
            await store.buy(.cappuccino) { try await $0.purchase() }
            XCTAssertEqual(store.outcome, .thanks)
        }
        XCTAssertEqual(session.allTransactions().count, 2)
        XCTAssertEqual(store.cups, 2)
    }

    func testACancelledPurchaseSaysNothing() async {
        let store = CoffeeStore()
        await store.load()
        await store.buy(.cake) { _ in .userCancelled }
        XCTAssertNil(store.outcome)
        await store.buy(.cake) { _ in throw StoreKitError.userCancelled }
        XCTAssertNil(store.outcome)
        XCTAssertNil(store.buying)
        XCTAssertEqual(store.cups, 0)
    }

    func testAFailedPurchaseAsksToTryAgainAndASecondOneWorks() async {
        let store = CoffeeStore()
        await store.load()
        await store.buy(.cake) { _ in throw URLError(.notConnectedToInternet) }
        XCTAssertEqual(store.outcome, .failed)
        await store.buy(.cake) { try await $0.purchase() }
        XCTAssertEqual(store.outcome, .thanks)
    }

    func testACoffeeApprovedLaterIsThankedWhenItArrives() async throws {
        let store = CoffeeStore()
        store.listen()
        await store.load()
        session.askToBuyEnabled = true
        await store.buy(.espresso) { try await $0.purchase() }
        XCTAssertEqual(store.outcome, .waiting)
        let request = try XCTUnwrap(session.allTransactions().first)
        try session.approveAskToBuyTransaction(identifier: request.identifier)
        for _ in 0..<50 where store.outcome != .thanks { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(store.outcome, .thanks)
    }
}

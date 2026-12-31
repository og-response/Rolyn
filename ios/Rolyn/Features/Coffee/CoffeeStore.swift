import Observation
import StoreKit

enum Coffee: String, CaseIterable, Identifiable {
    case espresso, cappuccino, cake

    var id: String { "com.ostinos.rolyn.coffee.\(rawValue)" }

    var title: String {
        switch self {
        case .espresso: "Espresso"
        case .cappuccino: "Cappuccino"
        case .cake: "Coffee and cake"
        }
    }

    var icon: String {
        switch self {
        case .espresso: "cup.and.saucer.fill"
        case .cappuccino: "mug.fill"
        case .cake: "birthday.cake.fill"
        }
    }
}

@MainActor
@Observable
final class CoffeeStore {
    static let shared = CoffeeStore()

    enum Menu { case loading, open, closed }
    enum Outcome { case thanks, waiting, failed }

    private(set) var menu = Menu.loading
    private(set) var buying: Coffee?
    private(set) var outcome: Outcome?
    private(set) var cups = 0
    private var products: [String: Product] = [:]
    @ObservationIgnored private var updates: Task<Void, Never>?

    var canPay: Bool { AppStore.canMakePayments }

    func listen() {
        guard updates == nil else { return }
        updates = Task { [weak self] in
            for await result in StoreKit.Transaction.updates {
                await self?.settle(result)
            }
        }
    }

    func load() async {
        guard menu != .open else { return }
        menu = .loading
        let found = (try? await Product.products(for: Coffee.allCases.map(\.id))) ?? []
        guard !Task.isCancelled, menu != .open else { return }
        products = Dictionary(first: found)
        menu = products.isEmpty ? .closed : .open
    }

    func clearOutcome() { outcome = nil }

    func price(of coffee: Coffee) -> String? { products[coffee.id]?.displayPrice }

    func buy(_ coffee: Coffee, purchase: (Product) async throws -> Product.PurchaseResult) async {
        guard buying == nil, let product = products[coffee.id] else { return }
        buying = coffee
        outcome = nil
        defer { buying = nil }
        do {
            switch try await purchase(product) {
            case .success(let result): await settle(result)
            case .pending: outcome = .waiting
            case .userCancelled: break
            @unknown default: outcome = .failed
            }
        } catch StoreKitError.userCancelled {
            return
        } catch {
            outcome = .failed
        }
    }

    private func settle(_ result: VerificationResult<StoreKit.Transaction>) async {
        let transaction = result.unsafePayloadValue
        await transaction.finish()
        guard transaction.revocationDate == nil,
              Coffee.allCases.contains(where: { $0.id == transaction.productID }) else { return }
        outcome = .thanks
        cups += 1
    }
}

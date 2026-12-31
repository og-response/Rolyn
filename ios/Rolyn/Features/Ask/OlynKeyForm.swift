import Foundation
import Observation

@MainActor
@Observable
final class OlynKeyForm {
    typealias Catalog = (OlynConnection.Provider, URL, String) async throws -> [OlynModelCatalog.Item]

    var provider: OlynConnection.Provider { didSet { if provider != oldValue { key = ""; forget() } } }
    var address: String { didSet { if address != oldValue { forget() } } }
    var key: String { didSet { if key != oldValue { forget() } } }
    var model: String?
    private(set) var models: [OlynModelCatalog.Item] = []
    private(set) var checking = false
    private(set) var error: OlynConnectionError?

    private let store: OlynConnectionStore
    private let defaults: UserDefaults
    private let catalog: Catalog
    @ObservationIgnored private var generation = 0

    init(_ connection: OlynConnection?, store: OlynConnectionStore, defaults: UserDefaults = .standard,
         catalog: @escaping Catalog = OlynModelCatalog.load) {
        provider = connection?.provider ?? .claude
        address = connection?.provider == .custom ? connection?.address.absoluteString ?? "" : ""
        key = connection?.key ?? ""
        model = connection?.model
        self.store = store
        self.defaults = defaults
        self.catalog = catalog
    }

    var name: String { url?.host().flatMap { provider == .custom ? $0 : nil } ?? provider.name }
    var modelTitle: String? { models.first { $0.id == model }?.title }
    var canCheck: Bool { !checking && url != nil && (!provider.needsKey || !cleanKey.isEmpty) }
    var canConnect: Bool { !models.isEmpty && model != nil }

    private var cleanKey: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var url: URL? { provider.address ?? OlynConnection.address(typed: address) }

    func check() async {
        guard canCheck, let url else { return }
        generation += 1
        let token = generation
        checking = true
        error = nil
        do {
            let found = try await catalog(provider, url, cleanKey)
            guard token == generation else { return }
            models = found
            if !found.contains(where: { $0.id == model }) { model = OlynModelCatalog.suggested(found, provider: provider) }
        } catch {
            guard token == generation else { return }
            if !(error is CancellationError) { self.error = OlynConnectionError(error, key: cleanKey) }
        }
        checking = false
    }

    func connect() -> OlynConnection? {
        guard canConnect, let url, let model else { return nil }
        let connection = OlynConnection(provider: provider, address: url, model: model, key: cleanKey)
        do {
            try store.connect(connection, defaults)
            return connection
        } catch {
            self.error = OlynConnectionError(error, key: cleanKey)
            return nil
        }
    }

    private func forget() {
        generation += 1
        checking = false
        models = []
        error = nil
    }
}

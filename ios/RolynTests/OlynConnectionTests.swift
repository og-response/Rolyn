import FoundationModels
import XCTest
@testable import Rolyn

@MainActor
final class OlynConnectionTests: XCTestCase {
    private let suite = "OlynConnectionTests"
    private var defaults: UserDefaults!

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    private func connection(_ provider: OlynConnection.Provider = .openAI, key: String = "test-key-1234") -> OlynConnection {
        OlynConnection(provider: provider, address: provider.address ?? URL(string: "http://127.0.0.1:1/v1")!, model: "test-model", key: key)
    }

    func testTypedAddressGetsASchemeAndAPath() {
        for (typed, expected) in [
            ("192.168.0.10:11434", "http://192.168.0.10:11434/v1"),
            ("http://localhost:1234/", "http://localhost:1234/v1"),
            ("mac-mini.local:8080/v1/chat/completions", "http://mac-mini.local:8080/v1"),
            ("ai.example.com", "https://ai.example.com/v1"),
            (" https://ai.example.com/proxy/v1/?a=1#b ", "https://ai.example.com/proxy/v1"),
        ] {
            XCTAssertEqual(OlynConnection.address(typed: typed)?.absoluteString, expected, typed)
        }
    }

    func testAnOpenAddressOutsideTheHomeNetworkIsRefused() {
        for typed in ["http://ai.example.com", "http://8.8.8.8", "http://172.32.0.1", "http://100.64.0.1", "http://192.168.0.1.example.com",
                      "ftp://localhost", "https://user:pass@example.com", "file:///etc/hosts", "", "https://"] {
            XCTAssertNil(OlynConnection.address(typed: typed), typed)
        }
    }

    func testEveryNamedServiceUsesHTTPS() {
        for provider in OlynConnection.Provider.allCases where provider != .custom {
            XCTAssertEqual(provider.address?.scheme, "https")
            XCTAssertEqual(provider.keyPage?.scheme, "https")
            XCTAssertTrue(provider.needsKey)
        }
    }

    func testTheKeyIsNeverPrinted() {
        let connection = connection(key: "secret-value-77")
        var dumped = ""
        dump(connection, to: &dumped)
        var texts = ["\(connection)", String(reflecting: connection), dumped]
        if #available(iOS 27.0, *) { texts.append(String(describing: OlynAssistant.Engine.connection(connection))) }
        for text in texts {
            XCTAssertFalse(text.contains("secret-value-77"), text)
        }
        let error = OlynConnectionError(status: 422, body: Data(#"{"error":{"message":"bad field for secret-value-77"}}"#.utf8), key: "secret-value-77")
        XCTAssertEqual(error, .reply("bad field for •••"))
    }

    func testKeychainKeepsOneConnectionAndForgetsIt() throws {
        let store = OlynConnectionStore.keychain(service: "com.ostinos.rolyn.tests.olynConnection")
        defer { store.erase() }
        store.erase()
        XCTAssertNil(store.load())
        try store.connect(connection(.claude), defaults)
        try store.connect(connection(.openAI), defaults)
        XCTAssertEqual(store.active(defaults), connection(.openAI))
        defaults.set(false, forKey: OlynConnectionStore.usesOwnKey)
        XCTAssertNil(store.active(defaults), "Device mode must not hand out the key")
        XCTAssertEqual(store.connection(defaults), connection(.openAI))
        store.remove(defaults)
        XCTAssertNil(store.load())
        XCTAssertNil(defaults.object(forKey: OlynConnectionStore.usesOwnKey))
    }

    func testAKeyLeftByADeletedAppIsErased() throws {
        let store = OlynConnectionStore.memory()
        try store.save(connection())
        XCTAssertNil(store.connection(defaults))
        XCTAssertNil(store.load())
    }

    func testServiceErrorsAreRecognised() {
        func error(_ status: Int, _ body: String) -> OlynConnectionError {
            OlynConnectionError(status: status, body: Data(body.utf8), key: "test-key-1234")
        }
        XCTAssertEqual(error(401, #"{"error":{"message":"Incorrect API key provided","code":"invalid_api_key"}}"#), .key)
        XCTAssertEqual(error(400, #"[{"error":{"code":400,"message":"Please pass a valid API key"}}]"#), .key)
        XCTAssertEqual(error(429, #"{"error":{"message":"You exceeded your quota","code":"insufficient_quota"}}"#), .credit)
        XCTAssertEqual(error(402, #"{"error":{"message":"Insufficient credits","code":402}}"#), .credit)
        XCTAssertEqual(error(429, "{}"), .busy)
        XCTAssertEqual(error(503, "upstream"), .busy)
        XCTAssertEqual(error(404, #"{"error":"model 'x' not found"}"#), .model)
        XCTAssertEqual(error(404, "<html>"), .address)
        XCTAssertEqual(error(302, ""), .address)
        XCTAssertEqual(error(418, ""), .reply("HTTP 418"))
        XCTAssertEqual(OlynConnectionError(URLError(.notConnectedToInternet), key: ""), .offline)
        XCTAssertEqual(OlynConnectionError(URLError(.cannotConnectToHost), key: ""), .address)
        if #available(iOS 27.0, *) {
            XCTAssertEqual(OlynConnectionError(answering: OlynAssistant.Failure.emptyReply, key: ""), .noAnswer)
        }
    }

    func testCatalogKeepsOnlyChatModelsNewestFirst() {
        let body = #"""
        {"data":[{"id":"models/chat-a","created":10},{"id":"text-embedding-3","created":30},{"id":"chat-b","created":20,"name":"Chat B"},
        {"id":"no-tools","created":40,"supported_parameters":["temperature"]},{"id":"with-tools","created":5,"supported_parameters":["tools"]}]}
        """#
        XCTAssertEqual(OlynModelCatalog.items(from: Data(body.utf8)),
                       [.init(id: "chat-b", title: "Chat B"), .init(id: "chat-a", title: "chat-a"), .init(id: "with-tools", title: "with-tools")])
        XCTAssertEqual(OlynModelCatalog.items(from: Data("<html>".utf8)), [])
    }

    func testCatalogRequestSendsTheKeyInTheRightHeader() throws {
        let claude = OlynModelCatalog.request(provider: .claude, address: try XCTUnwrap(OlynConnection.Provider.claude.address), key: "k")
        XCTAssertEqual(claude.url?.absoluteString, "https://api.anthropic.com/v1/models?limit=100")
        XCTAssertEqual(claude.value(forHTTPHeaderField: "x-api-key"), "k")
        XCTAssertNil(claude.value(forHTTPHeaderField: "Authorization"))
        let router = OlynModelCatalog.request(provider: .openRouter, address: try XCTUnwrap(OlynConnection.Provider.openRouter.address), key: "k")
        XCTAssertEqual(router.url?.absoluteString, "https://openrouter.ai/api/v1/models/user")
        XCTAssertEqual(router.value(forHTTPHeaderField: "Authorization"), "Bearer k")
        let server = OlynModelCatalog.request(provider: .custom, address: try XCTUnwrap(URL(string: "http://localhost:1/v1")), key: "")
        XCTAssertNil(server.value(forHTTPHeaderField: "Authorization"))
    }

    func testFormChecksTheKeyThenConnects() async throws {
        let store = OlynConnectionStore.memory()
        var asked: [String] = []
        let form = OlynKeyForm(nil, store: store, defaults: defaults) { provider, url, key in
            asked.append("\(provider.rawValue) \(url.absoluteString) \(key)")
            return [.init(id: "claude-opus-5-6", title: "Opus"), .init(id: "claude-haiku-5-5", title: "Haiku")]
        }
        XCTAssertFalse(form.canCheck)
        form.key = " test-key-1234\n"
        await form.check()
        XCTAssertEqual(asked, ["claude https://api.anthropic.com/v1 test-key-1234"])
        XCTAssertEqual(form.model, "claude-haiku-5-5")
        XCTAssertNil(store.load(), "Checking must not save the key")
        XCTAssertEqual(form.connect()?.key, "test-key-1234")
        XCTAssertEqual(store.active(defaults)?.model, "claude-haiku-5-5")
    }

    func testAChangedKeyOrServiceMustBeCheckedAgain() async {
        let form = OlynKeyForm(nil, store: .memory(), defaults: defaults) { _, _, _ in [.init(id: "one", title: "one")] }
        form.key = "test-key-1234"
        await form.check()
        XCTAssertTrue(form.canConnect)
        form.key = "test-key-9999"
        XCTAssertFalse(form.canConnect)
        await form.check()
        form.provider = .openAI
        XCTAssertFalse(form.canConnect)
        XCTAssertEqual(form.key, "", "A key must not travel to another service")
        XCTAssertNil(form.connect())
    }

    func testAWrongKeyIsExplainedAndNotSaved() async {
        let store = OlynConnectionStore.memory()
        let form = OlynKeyForm(nil, store: store, defaults: defaults) { _, _, _ in throw OlynConnectionError.key }
        form.key = "test-key-1234"
        await form.check()
        XCTAssertEqual(form.error, .key)
        XCTAssertNil(form.connect())
        XCTAssertNil(store.load())
    }

    func testAnOwnServerNeedsAnAddressButNoKey() async {
        let form = OlynKeyForm(nil, store: .memory(), defaults: defaults) { _, _, _ in [.init(id: "local-model", title: "local-model")] }
        form.provider = .custom
        XCTAssertFalse(form.canCheck)
        form.address = "http://example.com"
        XCTAssertFalse(form.canCheck, "An open address must be refused")
        form.address = "localhost:11434"
        await form.check()
        let connection = form.connect()
        XCTAssertEqual(connection?.address.absoluteString, "http://localhost:11434/v1")
        XCTAssertEqual(connection?.name, "localhost")
    }

    func testEveryErrorHasATextInEveryLanguage() {
        let errors: [OlynConnectionError] = [.key, .credit, .busy, .model, .address, .insecure, .offline, .noAnswer, .reply("x")]
        for language in OlynLanguage.allCases {
            for error in errors { XCTAssertFalse(error.text("OpenAI", language).isEmpty) }
        }
    }
}

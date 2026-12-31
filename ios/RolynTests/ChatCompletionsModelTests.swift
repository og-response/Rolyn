import FoundationModels
import XCTest
@testable import Rolyn

@available(iOS 27.0, *)
@MainActor
final class ChatCompletionsModelTests: XCTestCase {
    private var server: FakeServer!

    override func setUp() async throws { server = try await FakeServer.start() }
    override func tearDown() async throws { server.stop() }

    private func connection(key: String = "test-key-1234") -> OlynConnection {
        OlynConnection(provider: .custom, address: server.address, model: "test-model", key: key)
    }

    private func assistant(save: AssistantTools.Saver? = nil) -> OlynAssistant {
        OlynAssistant(engine: .connection(connection()), save: save) { _ in
            let account = Account(id: UUID(), name: "Test account", iconAsset: "banknote", currency: .pln,
                                  initialBalance: .init(amountMinor: 123_400, currency: .pln), sortOrder: 0)
            let now = Date()
            return .build(.init(workspace: Workspace(id: Workspace.defaultId, name: "Test"), selectedAccountID: nil,
                                accounts: [account], transactions: [], categories: [], cycles: [now...now], now: now, calendar: .current))
        }
    }

    private static func text(_ text: String) -> String {
        #"{"choices":[{"message":{"role":"assistant","content":"\#(text)"}}]}"#
    }

    private static func call(_ name: String, _ arguments: String, extra: String = "") -> String {
        let escaped = arguments.replacingOccurrences(of: "\"", with: "\\\"")
        return #"{"choices":[{"message":{"role":"assistant","content":null,"tool_calls":[{"id":"call_1","type":"function","function":{"name":"\#(name)","arguments":"\#(escaped)"}\#(extra)}]}}]}"#
    }

    func testAnswerUsesTheToolsAndKeepsTheConversation() async throws {
        server.replies = [
            .init(body: Self.call("getAccountBalances", "{}", extra: #","extra_content":{"google":{"thought_signature":"abc"}}"#)),
            .init(body: Self.text("You have 1234 PLN.")),
            .init(body: Self.text("Still 1234 PLN.")),
        ]
        let assistant = assistant()
        let first = try await assistant.answer("What is my balance?")
        XCTAssertEqual(first.text, "You have 1234 PLN.")
        let second = try await assistant.answer("And now?")
        XCTAssertEqual(second.text, "Still 1234 PLN.")

        XCTAssertEqual(server.requests.count, 3)
        for request in server.requests {
            XCTAssertTrue(request.head.hasPrefix("POST /v1/chat/completions"))
            XCTAssertTrue(request.head.lowercased().contains("authorization: bearer test-key-1234"))
        }
        let opening = try XCTUnwrap(server.requests[0].json)
        XCTAssertEqual(opening["model"] as? String, "test-model")
        XCTAssertEqual((opening["tools"] as? [[String: Any]])?.count, 8)
        let follow = try XCTUnwrap(server.requests[1].json?["messages"] as? [[String: Any]])
        XCTAssertEqual(follow.map { $0["role"] as? String }, ["system", "user", "assistant", "tool"])
        let sent = try XCTUnwrap((follow[2]["tool_calls"] as? [[String: Any]])?.first)
        XCTAssertEqual(sent["id"] as? String, "call_1")
        XCTAssertEqual(((sent["extra_content"] as? [String: Any])?["google"] as? [String: Any])?["thought_signature"] as? String, "abc")
        XCTAssertEqual(follow[3]["tool_call_id"] as? String, "call_1")
        XCTAssertTrue((follow[3]["content"] as? String)?.contains("1234") == true, "\(follow[3])")
        let last = try XCTUnwrap(server.requests[2].json?["messages"] as? [[String: Any]])
        XCTAssertEqual(last.map { $0["role"] as? String }, ["system", "user", "assistant", "tool", "assistant", "user"])
    }

    func testToolSchemasUseOnlyPlainJSONSchema() async throws {
        server.replies = [.init(body: Self.text("ok"))]
        _ = try await assistant(save: { _ in throw CancellationError() }).answer("Hi")
        let tools = try XCTUnwrap(server.requests.first?.json?["tools"] as? [[String: Any]])
        XCTAssertEqual(tools.count, 9)
        for tool in tools {
            let function = try XCTUnwrap(tool["function"] as? [String: Any])
            let parameters = try XCTUnwrap(function["parameters"] as? [String: Any])
            XCTAssertEqual(parameters["type"] as? String, "object")
            XCTAssertNotNil(parameters["properties"])
            let text = String(decoding: try JSONSerialization.data(withJSONObject: parameters), as: UTF8.self)
            for key in ["x-order", "\"title\":\"Arguments\"", "$ref"] { XCTAssertFalse(text.contains(key), text) }
        }
        let add = try XCTUnwrap(tools.compactMap { $0["function"] as? [String: Any] }.first { $0["name"] as? String == "addOperation" })
        let properties = (add["parameters"] as? [String: Any])?["properties"] as? [String: Any]
        XCTAssertEqual(Set(properties?.keys.map { $0 } ?? []), ["amount", "currency", "title", "income"])
    }

    func testASavedOperationIsNotSavedTwiceWhenTheServiceFailsAfterIt() async throws {
        server.replies = [
            .init(body: Self.call("addOperation", #"{"amount":"15","currency":"PLN","title":"Coffee","income":false}"#)),
            .init(status: 500, body: "{}"),
        ]
        var saves = 0
        let assistant = assistant(save: { operation in
            saves += 1
            return OlynExpenseReceipt(id: UUID(), title: operation.title, money: operation.money, accountName: "Test",
                                      categoryName: nil, categoryIcon: "receipt", categoryColor: 0, isIncome: operation.isIncome)
        })
        let reply = try await assistant.answer("Please add 15 PLN for coffee")
        XCTAssertEqual(saves, 1)
        XCTAssertTrue(reply.summary.hasPrefix("Coffee: "), reply.summary)
        XCTAssertTrue(reply.summary.contains("15"), reply.summary)
        XCTAssertEqual(reply.receipts.map(\.title), ["Coffee"])
        XCTAssertEqual(reply.text, "")
    }

    func testAModelThatNeverStopsCallingToolsIsStopped() async throws {
        server.replies = Array(repeating: .init(body: Self.call("getAccountBalances", "")), count: 40)
        do {
            _ = try await assistant().answer("Balance?")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(OlynConnectionError(answering: error, key: ""), .noAnswer)
        }
        XCTAssertEqual(server.requests.count, ChatCompletionsWire.toolRounds + 1)
    }

    func testARedirectNeverCarriesTheKeyAway() async throws {
        server.replies = [.init(status: 302, headers: "Location: \(server.address.absoluteString)/stolen\r\n", body: "")]
        do {
            _ = try await assistant().answer("Hi")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(OlynConnectionError(answering: error, key: ""), .address)
        }
        XCTAssertEqual(server.requests.count, 1)
    }

    func testAWrongKeyIsReported() async throws {
        server.replies = [.init(status: 401, body: #"{"error":{"message":"Incorrect API key provided"}}"#)]
        do {
            _ = try await assistant().answer("Hi")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(OlynConnectionError(answering: error, key: ""), .key)
        }
    }

    func testCatalogLoadsFromAServer() async throws {
        server.replies = [.init(body: #"{"object":"list","data":[{"id":"local-model","object":"model"}]}"#)]
        let items = try await OlynModelCatalog.load(provider: .custom, address: server.address, key: "")
        XCTAssertEqual(items.map(\.id), ["local-model"])
        XCTAssertEqual(server.requests.first?.head.hasPrefix("GET /v1/models "), true)
    }

    func testReplyParsingAcceptsTheCommonVariants() throws {
        func reply(_ message: String) throws -> ChatCompletionsWire.Reply {
            try ChatCompletionsWire.reply(from: Data(#"{"choices":[{"message":\#(message)}]}"#.utf8))
        }
        XCTAssertEqual(try reply(#"{"content":"<think>hm\nhm</think>\n Hi "}"#).text, "Hi")
        XCTAssertEqual(try reply(#"{"content":[{"type":"text","text":"A"},{"type":"text","text":"B"}]}"#).text, "AB")
        let call = try XCTUnwrap(reply(#"{"tool_calls":[{"function":{"name":"x","arguments":{"a":1}}}]}"#).calls.first)
        XCTAssertEqual(call.arguments, #"{"a":1}"#)
        XCTAssertFalse(call.id.isEmpty)
        XCTAssertThrowsError(try reply(#"{"content":""}"#)) { XCTAssertEqual($0 as? OlynConnectionError, .noAnswer) }
        XCTAssertThrowsError(try ChatCompletionsWire.reply(from: Data("<html>".utf8))) { XCTAssertEqual($0 as? OlynConnectionError, .address) }
    }
}

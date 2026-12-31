import Foundation
import FoundationModels

@available(iOS 27.0, macCatalyst 27.0, macOS 27.0, *)
struct ChatCompletionsModel: LanguageModel {
    let connection: OlynConnection

    var capabilities: LanguageModelCapabilities { LanguageModelCapabilities([.toolCalling]) }
    var executorConfiguration: OlynConnection { connection }

    struct Executor: LanguageModelExecutor {
        typealias Model = ChatCompletionsModel

        private let connection: OlynConnection

        init(configuration: OlynConnection) { connection = configuration }

        nonisolated(nonsending) func respond(
            to request: LanguageModelExecutorGenerationRequest, model: ChatCompletionsModel,
            streamingInto channel: LanguageModelExecutorGenerationChannel
        ) async throws {
            let call = try ChatCompletionsWire.request(connection, transcript: request.transcript,
                                                       tools: request.enabledToolDefinitions)
            let reply = try ChatCompletionsWire.reply(from: await OlynHTTP.data(for: call, key: connection.key))
            if !reply.text.isEmpty {
                await channel.send(.response(entryID: UUID().uuidString, action: .appendText(reply.text, tokenCount: 1)))
            }
            let entry = UUID().uuidString
            for tool in reply.calls {
                await channel.send(.toolCalls(entryID: entry, action: .toolCall(
                    id: tool.id, name: tool.name, action: .appendArguments(tool.arguments, tokenCount: 1))))
                if let extra = tool.extra {
                    await channel.send(.toolCalls(entryID: entry, action: .toolCall(
                        id: tool.id, name: tool.name, action: .updateMetadata([ChatCompletionsWire.extraKey: extra]))))
                }
            }
        }
    }
}

@available(iOS 27.0, macCatalyst 27.0, macOS 27.0, *)
enum ChatCompletionsWire {
    static let extraKey = "extraContent"
    static let toolRounds = 12

    struct Reply: Equatable {
        struct Call: Equatable {
            var id: String
            var name: String
            var arguments: String
            var extra: String?
        }

        var text = ""
        var calls: [Call] = []
    }

    static func request(_ connection: OlynConnection, transcript: Transcript, tools: [Transcript.ToolDefinition]) throws -> URLRequest {
        var request = URLRequest(url: connection.address.appending(path: "chat/completions"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !connection.key.isEmpty {
            request.setValue("Bearer " + connection.key, forHTTPHeaderField: "Authorization")
        }
        var body: [String: Any] = ["model": connection.model, "messages": try messages(transcript), "stream": false]
        if !tools.isEmpty { body["tools"] = try tools.map(definition) }
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        return request
    }

    static func messages(_ transcript: Transcript) throws -> [[String: Any]] {
        var messages: [[String: Any]] = []
        var rounds = 0
        for entry in transcript {
            switch entry {
            case let .instructions(instructions):
                messages.append(["role": "system", "content": text(instructions.segments)])
            case let .prompt(prompt):
                rounds = 0
                messages.append(["role": "user", "content": text(prompt.segments)])
            case let .response(response):
                messages.append(["role": "assistant", "content": text(response.segments)])
            case let .toolCalls(calls):
                rounds += 1
                let list = calls.map(call)
                if messages.last?["role"] as? String == "assistant", messages.last?["tool_calls"] == nil {
                    messages[messages.count - 1]["tool_calls"] = list
                } else {
                    messages.append(["role": "assistant", "content": "", "tool_calls": list])
                }
            case let .toolOutput(output):
                messages.append(["role": "tool", "tool_call_id": output.id, "content": text(output.segments)])
            default:
                continue
            }
        }
        guard rounds <= toolRounds else { throw OlynConnectionError.noAnswer }
        return messages
    }

    static func reply(from data: Data) throws -> Reply {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choice = (json["choices"] as? [[String: Any]])?.first,
              let message = choice["message"] as? [String: Any] else { throw OlynConnectionError.address }
        var reply = Reply(text: spoken(message["content"]))
        for tool in message["tool_calls"] as? [[String: Any]] ?? [] {
            guard let function = tool["function"] as? [String: Any], let name = function["name"] as? String else { continue }
            let id = tool["id"] as? String ?? ""
            reply.calls.append(.init(
                id: id.isEmpty ? UUID().uuidString : id, name: name, arguments: arguments(function["arguments"]),
                extra: (tool["extra_content"] as? [String: Any]).flatMap(encoded)
            ))
        }
        guard !reply.text.isEmpty || !reply.calls.isEmpty else { throw OlynConnectionError.noAnswer }
        return reply
    }

    static func schema(_ value: Any) -> Any {
        if let list = value as? [Any] { return list.map(schema) }
        guard let object = value as? [String: Any] else { return value }
        var clean: [String: Any] = [:]
        for (key, value) in object where schemaKeys.contains(key) {
            if nameKeys.contains(key), let named = value as? [String: Any] {
                clean[key] = named.mapValues(schema)
            } else {
                clean[key] = schema(value)
            }
        }
        if clean["type"] as? String == "object", clean["properties"] == nil { clean["properties"] = [String: Any]() }
        return clean
    }

    private static let schemaKeys: Set<String> = [
        "type", "properties", "required", "items", "enum", "const", "anyOf", "$ref", "$defs", "description", "additionalProperties",
    ]
    private static let nameKeys: Set<String> = ["properties", "$defs"]

    private static func definition(_ tool: Transcript.ToolDefinition) throws -> [String: Any] {
        let parameters = try JSONSerialization.jsonObject(with: JSONEncoder().encode(tool.parameters))
        return ["type": "function", "function": [
            "name": tool.name, "description": tool.description, "parameters": schema(parameters),
        ] as [String: Any]]
    }

    private static func call(_ call: Transcript.ToolCall) -> [String: Any] {
        var json: [String: Any] = ["id": call.id, "type": "function", "function": [
            "name": call.toolName, "arguments": call.arguments.jsonString,
        ]]
        if let extra = try? call.metadata[extraKey]?.value(String.self),
           let object = try? JSONSerialization.jsonObject(with: Data(extra.utf8)) {
            json["extra_content"] = object
        }
        return json
    }

    static func text(_ segments: [Transcript.Segment]) -> String {
        segments.compactMap { segment in
            switch segment {
            case let .text(text): text.content
            case let .structure(structure): structure.content.jsonString
            default: nil
            }
        }.joined(separator: "\n")
    }

    private static func spoken(_ content: Any?) -> String {
        let text = content as? String ?? (content as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined() ?? ""
        return text.replacing(#/^\s*<think>[\s\S]*?</think>/#, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func arguments(_ value: Any?) -> String {
        if let text = value as? String { return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "{}" : text }
        return (value as? [String: Any]).flatMap(encoded) ?? "{}"
    }

    private static func encoded(_ object: [String: Any]) -> String? {
        (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])).map { String(decoding: $0, as: UTF8.self) }
    }
}

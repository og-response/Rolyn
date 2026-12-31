import Foundation

struct OlynConnection: Codable, Hashable, Sendable {
    enum Provider: String, Codable, CaseIterable, Identifiable, Sendable {
        case claude, openAI, gemini, openRouter, custom

        var id: Self { self }

        var name: String {
            switch self {
            case .claude: "Claude"
            case .openAI: "OpenAI"
            case .gemini: "Gemini"
            case .openRouter: "OpenRouter"
            case .custom: "Custom"
            }
        }

        var address: URL? {
            switch self {
            case .claude: URL(string: "https://api.anthropic.com/v1")
            case .openAI: URL(string: "https://api.openai.com/v1")
            case .gemini: URL(string: "https://generativelanguage.googleapis.com/v1beta/openai")
            case .openRouter: URL(string: "https://openrouter.ai/api/v1")
            case .custom: nil
            }
        }

        var keyPage: URL? {
            switch self {
            case .claude: URL(string: "https://platform.claude.com/settings/keys")
            case .openAI: URL(string: "https://platform.openai.com/api-keys")
            case .gemini: URL(string: "https://aistudio.google.com/apikey")
            case .openRouter: URL(string: "https://openrouter.ai/settings/keys")
            case .custom: nil
            }
        }

        var needsKey: Bool { self != .custom }
    }

    var provider: Provider
    var address: URL
    var model: String
    var key: String

    var name: String { provider == .custom ? address.host() ?? provider.name : provider.name }

    static func address(typed: String) -> URL? {
        var text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") {
            let host = URL(string: "http://" + text)?.host() ?? ""
            text = (isLocal(host) ? "http://" : "https://") + text
        }
        guard var parts = URLComponents(string: text), let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil else { return nil }
        parts.scheme = parts.scheme?.lowercased()
        guard parts.scheme == "https" || parts.scheme == "http" && isLocal(host) else { return nil }
        parts.query = nil
        parts.fragment = nil
        var path = parts.path
        while path.hasSuffix("/") { path.removeLast() }
        if path.hasSuffix("/chat/completions") { path.removeLast("/chat/completions".count) }
        parts.path = path.isEmpty ? "/v1" : path
        return parts.url
    }

    static func isLocal(_ host: String) -> Bool {
        let host = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host == "localhost" || host.hasSuffix(".local") || host == "::1" { return true }
        let numbers = host.split(separator: ".", omittingEmptySubsequences: false).map { UInt8($0) }
        guard numbers.count == 4, let first = numbers[0], let second = numbers[1],
              numbers[2] != nil, numbers[3] != nil else { return false }
        return switch (first, second) {
        case (10, _), (127, _), (192, 168), (169, 254), (172, 16...31): true
        default: false
        }
    }
}

extension OlynConnection: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    var description: String { "\(name) \(model)" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: ["provider": provider, "address": address, "model": model]) }
}

enum OlynConnectionError: Error, Equatable {
    case key, credit, busy, model, address, insecure, offline, noAnswer, reply(String)

    init(status: Int, body: Data, key: String) {
        let json = try? JSONSerialization.jsonObject(with: body)
        let top = json as? [String: Any] ?? (json as? [[String: Any]])?.first
        let detail = top?["error"] as? [String: Any]
        let message = detail?["message"] as? String ?? top?["error"] as? String ?? top?["message"] as? String ?? ""
        let code = detail?["code"] as? String ?? ""
        let lower = message.lowercased()
        switch status {
        case 401, 403: self = .key
        case 400 where lower.contains("api key"): self = .key
        case 402: self = .credit
        case 400 where lower.contains("credit balance"): self = .credit
        case 429 where code == "insufficient_quota": self = .credit
        case 429, 500...599: self = .busy
        case 404 where lower.contains("model"): self = .model
        case 300..<400, 404, 405: self = .address
        default: self = .reply(Self.safe(message.isEmpty ? "HTTP \(status)" : message, key: key))
        }
    }

    init(_ error: any Error, key: String) {
        if let error = error as? Self { self = error; return }
        guard let url = error as? URLError else {
            self = .reply(Self.safe(error.localizedDescription, key: key))
            return
        }
        self = switch url.code {
        case .notConnectedToInternet, .dataNotAllowed, .networkConnectionLost: .offline
        case .timedOut: .noAnswer
        case .appTransportSecurityRequiresSecureConnection: .insecure
        case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .secureConnectionFailed, .badURL, .unsupportedURL: .address
        default: .reply(Self.safe(url.localizedDescription, key: key))
        }
    }

    static func safe(_ message: String, key: String) -> String {
        let hidden = key.count < 4 ? message : message.replacingOccurrences(of: key, with: "•••")
        return hidden.count > 200 ? hidden.prefix(200) + "…" : hidden
    }
}

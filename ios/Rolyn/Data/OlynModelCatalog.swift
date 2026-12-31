import Foundation

struct OlynModelCatalog {
    struct Item: Identifiable, Hashable, Sendable {
        let id: String
        var title: String
    }

    static func request(provider: OlynConnection.Provider, address: URL, key: String) -> URLRequest {
        var url = address.appending(path: provider == .openRouter ? "models/user" : "models")
        if provider == .claude { url.append(queryItems: [URLQueryItem(name: "limit", value: "100")]) }
        var request = URLRequest(url: url, timeoutInterval: 20)
        if provider == .claude {
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        } else if !key.isEmpty {
            request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        }
        return request
    }

    static func load(provider: OlynConnection.Provider, address: URL, key: String) async throws -> [Item] {
        let data = try await OlynHTTP.data(for: request(provider: provider, address: address, key: key), key: key)
        let items = items(from: data)
        guard !items.isEmpty else { throw OlynConnectionError.model }
        return items
    }

    static func items(from data: Data) -> [Item] {
        guard let list = try? JSONDecoder().decode(List.self, from: data) else { return [] }
        let usable = list.data.filter { entry in
            if let supported = entry.supported_parameters, !supported.contains("tools") { return false }
            let id = entry.id.lowercased()
            return !otherUses.contains { id.contains($0) }
        }
        let sorted = usable.allSatisfy({ $0.created != nil })
            ? usable.sorted { ($0.created ?? 0, $1.id) > ($1.created ?? 0, $0.id) }
            : usable
        return sorted.map { entry in
            let id = entry.id.hasPrefix("models/") ? String(entry.id.dropFirst("models/".count)) : entry.id
            return Item(id: id, title: entry.display_name ?? entry.name ?? id)
        }
    }

    static func suggested(_ items: [Item], provider: OlynConnection.Provider) -> String? {
        if items.count == 1 { return items[0].id }
        guard provider == .claude else { return nil }
        return items.first { $0.id.hasPrefix("claude-haiku-5-5") }?.id
    }

    private static let otherUses = [
        "embed", "tts", "whisper", "transcribe", "image", "audio", "realtime", "moderation",
        "dall-e", "sora", "veo", "lyria", "robotics", "-live", "rerank",
    ]

    private struct List: Decodable {
        struct Entry: Decodable {
            var id: String
            var name: String?
            var display_name: String?
            var created: Double?
            var supported_parameters: [String]?
        }
        var data: [Entry]
    }
}

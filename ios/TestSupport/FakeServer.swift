import Foundation
import Network

final class FakeServer: @unchecked Sendable {
    struct Reply { var status = 200; var headers = ""; var body: String }
    struct Request {
        var head: String
        var body: Data
        var json: [String: Any]? { try? JSONSerialization.jsonObject(with: body) as? [String: Any] }
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "FakeServer")
    private let lock = NSLock()
    private var pending: [Reply] = []
    private var received: [Request] = []

    var replies: [Reply] {
        get { lock.withLock { pending } }
        set { lock.withLock { pending = newValue } }
    }
    var requests: [Request] { lock.withLock { received } }
    var address: URL { URL(string: "http://127.0.0.1:\(listener.port?.rawValue ?? 0)/v1")! }

    private init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    static func start() async throws -> FakeServer {
        let server = try FakeServer()
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            server.listener.stateUpdateHandler = { state in
                guard case .ready = state else { return }
                server.listener.stateUpdateHandler = nil
                done.resume()
            }
            server.listener.newConnectionHandler = { server.serve($0) }
            server.listener.start(queue: server.queue)
        }
        return server
    }

    func stop() { listener.cancel() }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        read(connection, Data())
    }

    private func read(_ connection: NWConnection, _ buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, isDone, error in
            guard let self else { return }
            var buffer = buffer
            buffer.append(data ?? Data())
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buffer[..<end.lowerBound], as: UTF8.self)
                let length = head.lowercased().components(separatedBy: "\r\n").first { $0.hasPrefix("content-length:") }
                    .flatMap { Int($0.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)) } ?? 0
                if buffer.count - end.upperBound >= length {
                    answer(connection, Request(head: head, body: Data(buffer[end.upperBound...])))
                    return
                }
            }
            if isDone || error != nil { connection.cancel() } else { read(connection, buffer) }
        }
    }

    private func answer(_ connection: NWConnection, _ request: Request) {
        let reply = lock.withLock { () -> Reply in
            received.append(request)
            return pending.isEmpty ? Reply(status: 500, body: "{}") : pending.removeFirst()
        }
        let body = Data(reply.body.utf8)
        let head = "HTTP/1.1 \(reply.status) X\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\n\(reply.headers)Connection: close\r\n\r\n"
        connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
    }
}

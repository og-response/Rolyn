import Foundation

@MainActor
enum CaptureGate {
    private static var isBusy = false
    private static var waiting: [CheckedContinuation<Void, Never>] = []

    static func run<T>(_ body: () async throws -> T) async throws -> T {
        await acquire()
        defer { release() }
        return try await body()
    }

    private static func acquire() async {
        guard isBusy else {
            isBusy = true
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    private static func release() {
        guard waiting.isEmpty else {
            waiting.removeFirst().resume()
            return
        }
        isBusy = false
    }
}

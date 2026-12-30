import Foundation
import QuartzCore

@MainActor
enum LaunchMetrics {
    static var processStart: CFTimeInterval = 0
    private static var reported = false

    static func markProcessStart() {
        processStart = CACurrentMediaTime()
    }

    static func mark(_ label: String) {
        #if DEBUG
        guard processStart > 0 else { return }
        let ms = (CACurrentMediaTime() - processStart) * 1000
        print(String(format: "Rolyn_LAUNCH: %@ at %.0f ms", label, ms))
        #endif
    }

    static func markFirstFrame() {
        guard !reported, processStart > 0 else { return }
        reported = true
        #if DEBUG
        let ms = (CACurrentMediaTime() - processStart) * 1000
        print(String(format: "Rolyn_LAUNCH: first frame in %.0f ms", ms))
        #endif
    }
}

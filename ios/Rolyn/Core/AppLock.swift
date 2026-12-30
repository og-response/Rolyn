import Foundation
import LocalAuthentication

/// When the app should ask for Face ID.
///
/// Pure decision, no framework: the rule is "locked after the app has been away
/// long enough", and a grace period is what keeps a glance at a notification
/// from costing an unlock. Tested on its own; `AppLock` does the biometrics.
struct AppLockPolicy: Equatable {
    /// Coming back within this window keeps the session open.
    static let graceSeconds: TimeInterval = 60

    var isEnabled: Bool

    func shouldLock(leftAt: Date?, now: Date) -> Bool {
        guard isEnabled else { return false }
        guard let leftAt else { return true }
        return now.timeIntervalSince(leftAt) >= Self.graceSeconds
    }
}

@MainActor
@Observable
final class AppLock {
    private(set) var isLocked: Bool
    private(set) var lastFailureMessage: String?

    @ObservationIgnored private var leftAt: Date?
    @ObservationIgnored private var isAuthenticating = false
    @ObservationIgnored private let isEnabled: @MainActor () -> Bool
    @ObservationIgnored private let authenticate: @MainActor () async throws -> Bool

    init(
        isEnabled: @escaping @MainActor () -> Bool = { AppSettings.shared.appLockEnabled },
        authenticate: @escaping @MainActor () async throws -> Bool = AppLock.verifyDeviceOwner
    ) {
        self.isEnabled = isEnabled
        self.authenticate = authenticate
        // A protected app opens locked, or the first frame is the leak.
        self.isLocked = isEnabled()
    }

    var policy: AppLockPolicy { AppLockPolicy(isEnabled: isEnabled()) }

    /// Biometrics, or a passcode where there are none — never a way through
    /// without either.
    static var isAvailable: Bool {
        var error: NSError?
        return LAContext().canEvaluatePolicy(
            .deviceOwnerAuthentication,
            error: &error
        )
    }

    static var requireUnlockTitle: String {
        switch biometryType {
        case .touchID: "Require Touch ID"
        case .opticID: "Require Optic ID"
        case .faceID: "Require Face ID"
        default: "Require device unlock"
        }
    }

    static var unlockSetupHint: String {
        switch biometryType {
        case .touchID: "Set up Touch ID or a passcode first"
        case .opticID: "Set up Optic ID or a passcode first"
        case .faceID: "Set up Face ID or a passcode first"
        default: "Set up a device passcode first"
        }
    }

    static var unlockSymbol: String {
        switch biometryType {
        case .touchID: "touchid"
        case .opticID: "opticid"
        case .faceID: "faceid"
        default: "lock.fill"
        }
    }

    private static var biometryType: LABiometryType {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
        return context.biometryType
    }

    // The first departure marks the start of an absence. Coming back passes through
    // `.inactive` again, and so does the Face ID sheet itself; neither is a new one.
    func didLeave(now: Date = Date()) {
        guard !isAuthenticating, leftAt == nil else { return }
        leftAt = now
    }

    func didBecomeActive(now: Date = Date()) {
        guard !isAuthenticating else { return }
        let away = leftAt
        leftAt = nil
        guard !isLocked, let away, policy.shouldLock(leftAt: away, now: now) else { return }
        isLocked = true
    }

    func lockNow() {
        guard isEnabled() else { return }
        isLocked = true
    }

    func unlock() async {
        guard isLocked, !isAuthenticating else { return }
        isAuthenticating = true
        defer { isAuthenticating = false }
        do {
            if try await authenticate() {
                leftAt = nil
                isLocked = false
            }
            lastFailureMessage = nil
        } catch {
            lastFailureMessage = "Couldn't verify it's you"
        }
    }

    static func verifyDeviceOwner() async throws -> Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--lock-test-pass") {
            try await Task.sleep(for: .milliseconds(1500))
            return true
        }
        #endif
        let context = LAContext()
        context.localizedFallbackTitle = "Use passcode"
        return try await context.evaluatePolicy(
            .deviceOwnerAuthentication,
            localizedReason: "Unlock Rolyn"
        )
    }
}

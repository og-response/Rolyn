import UIKit

@MainActor
final class HapticsEngine {
    static let shared = HapticsEngine()

    #if !targetEnvironment(simulator)
    private let light = UIImpactFeedbackGenerator(style: .light)
    private let medium = UIImpactFeedbackGenerator(style: .medium)
    private let success = UINotificationFeedbackGenerator()
    #endif

    private init() {}

    func prepare() {
        #if !targetEnvironment(simulator)
        light.prepare()
        medium.prepare()
        success.prepare()
        #endif
    }

    func keyTap() {
        #if !targetEnvironment(simulator)
        light.impactOccurred(intensity: 0.72)
        #endif
    }

    func action() {
        #if !targetEnvironment(simulator)
        medium.impactOccurred()
        medium.prepare()
        #endif
    }

    func saved() {
        #if !targetEnvironment(simulator)
        success.notificationOccurred(.success)
        success.prepare()
        #endif
    }
}

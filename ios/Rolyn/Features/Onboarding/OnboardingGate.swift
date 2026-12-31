import Foundation

enum OnboardingGate {
    static let completedKey = "onboarding.completed"
    static let startedKey = "onboarding.started"
    static let stepKey = "onboarding.step"
    static let draftKey = "onboarding.draft"
    static let retiredKeys = ["onboarding.balance"]
    static let resetArgument = "--reset-onboarding"
    static let existingInstallKeys = ["settings.selectedWorkspaceId", "settings.mainCurrency"]

    static func shouldShow(
        defaults: UserDefaults = .standard,
        arguments: [String] = ProcessInfo.processInfo.arguments
    ) -> Bool {
        if arguments.contains(resetArgument) {
            ([completedKey, stepKey, draftKey] + retiredKeys).forEach(defaults.removeObject)
            defaults.set(true, forKey: startedKey)
            return true
        }
        #if DEBUG
        if DemoData.isEnabled { return false }
        #endif
        if defaults.bool(forKey: completedKey) { return false }
        if !defaults.bool(forKey: startedKey),
           existingInstallKeys.contains(where: { defaults.object(forKey: $0) != nil }) {
            markCompleted(defaults: defaults)
            return false
        }
        defaults.set(true, forKey: startedKey)
        return true
    }

    static func markCompleted(defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: completedKey)
        ([stepKey, draftKey] + retiredKeys).forEach(defaults.removeObject)
    }
}

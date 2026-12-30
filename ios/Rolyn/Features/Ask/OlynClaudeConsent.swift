import Foundation

enum OlynClaudeConsent {
    static var isClaudeSupported: Bool {
        guard #available(iOS 27.0, *) else { return false }
        return true
    }

    static let consentKey = "olynClaudeConsent"
    static let automaticKey = "olynClaudeAutomatic"

    static func granted(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: consentKey) && (defaults.object(forKey: automaticKey) as? Bool ?? true)
    }

    static func clear(_ defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: consentKey)
        defaults.removeObject(forKey: automaticKey)
    }
}

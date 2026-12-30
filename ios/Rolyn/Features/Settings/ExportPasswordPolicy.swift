import Foundation

enum ExportPasswordPolicy {
    static let minimumLength = 12
    static let passphraseLength = 20
    static let maximumLength = 128

    /// Offline encrypted exports need more than a merely non-empty password:
    /// an attacker can guess without any server-side throttling.
    static func validationMessage(for password: String) -> String? {
        guard password.count >= minimumLength else {
            return "Use at least \(minimumLength) characters."
        }
        guard password.count <= maximumLength else {
            return "Use no more than \(maximumLength) characters."
        }
        guard Set(password).count >= 4 else {
            return "Avoid repeated-character passwords."
        }

        let scalars = password.unicodeScalars
        let hasLetter = scalars.contains { CharacterSet.letters.contains($0) }
        let hasNumber = scalars.contains { CharacterSet.decimalDigits.contains($0) }
        let hasNonLetter = scalars.contains {
            !CharacterSet.letters.contains($0) && !CharacterSet.whitespaces.contains($0)
        }
        guard hasLetter,
              password.count >= passphraseLength || hasNumber || hasNonLetter else {
            return "Combine letters with a number or symbol, or use a \(passphraseLength)-character passphrase."
        }
        return nil
    }
}

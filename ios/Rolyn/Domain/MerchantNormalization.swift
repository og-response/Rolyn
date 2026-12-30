import Foundation

/// Conservative normalization for matching. The original bank text is always retained separately.
struct MerchantNormalizer: Sendable {
    func normalize(_ rawValue: String) -> String {
        var value = rawValue
            .components(separatedBy: "DATA TRANSAKCJI:").first ?? rawValue
        value = value
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
        value = replacing("(?i)^\\s*(pos|card payment|card purchase|purchase)\\s*[:#-]?\\s*", in: value)
        value = replacing("[^\\p{L}\\p{N}&]+", in: value, with: " ")
        value = replacing("\\s+", in: value, with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Store/terminal IDs are useful for deduplication, but not merchant identity.
        value = replacing("(?:\\s+|^)(?:store\\s*)?#?\\d{2,}$", in: value)
        value = replacing(
            "\\s+(?:sp\\s*z\\s*o\\s*o|sp\\s*zoo|spolka\\s+z\\s+ograniczona\\s+odpowiedzialnoscia|s\\s*a|ltd|limited|llc|inc|gmbh)$",
            in: value
        )
        return replacing("\\s+", in: value, with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func replacing(_ pattern: String, in value: String, with replacement: String = "") -> String {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return value }
        return expression.stringByReplacingMatches(
            in: value,
            range: NSRange(value.startIndex..., in: value),
            withTemplate: replacement
        )
    }
}
struct MerchantResolver: Sendable {
    private struct Candidate: Sendable {
        var merchant: Merchant
        var normalizedAlias: String
    }

    private let normalizer: MerchantNormalizer
    private let candidates: [Candidate]

    init(merchants: [Merchant], normalizer: MerchantNormalizer = MerchantNormalizer()) {
        self.normalizer = normalizer
        candidates = merchants.flatMap { merchant in
            ([merchant.canonicalName] + merchant.aliases).compactMap { alias in
                let normalized = normalizer.normalize(alias)
                return normalized.isEmpty ? nil : Candidate(merchant: merchant, normalizedAlias: normalized)
            }
        }
        // Specific aliases win: `zara home` must be checked before `zara`.
        .sorted {
            let lhsWords = $0.normalizedAlias.split(separator: " ").count
            let rhsWords = $1.normalizedAlias.split(separator: " ").count
            return lhsWords == rhsWords
                ? $0.normalizedAlias.count > $1.normalizedAlias.count
                : lhsWords > rhsWords
        }
    }

    func resolve(_ rawDescription: String?) -> Merchant? {
        guard let rawDescription else { return nil }
        let value = normalizer.normalize(rawDescription)
        guard !value.isEmpty else { return nil }
        return candidates.first { candidate in
            value == candidate.normalizedAlias
                || value.hasPrefix(candidate.normalizedAlias + " ")
        }?.merchant
    }
}

extension Transaction {
    private static let bankMetadata = try? NSRegularExpression(
        pattern: #"(?i)(?:^|\s+)(?:zakup\s+przy\s+u[żz]yciu\s+karty\b|data\s+transakcji\s*:)"#
    )
    private static let bankURL = try? NSRegularExpression(pattern: #"(?i)\s+https?://"#)

    /// Keep handwritten names intact and shorten the bank description at the point of display.
    func displayTitle(merchantName: String? = nil) -> String? {
        let note = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind {
        case .transfer, .adjustment: return note.isEmpty ? nil : note
        case .expense, .income: break
        }

        let raw = originalMerchantName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let bankNote = Self.prefixBeforeBankMetadata(note, includeURL: importKey != nil || note == raw)
        if !note.isEmpty, note != raw, bankNote == nil {
            return note
        }

        if let merchantName, let title = Self.displayBankName(merchantName) {
            return title
        }
        if let bankNote, !bankNote.isEmpty {
            return Self.displayBankName(bankNote)
        }
        return raw.flatMap(Self.displayBankName)
    }

    private static func displayBankName(_ value: String) -> String? {
        let prefix = prefixBeforeBankMetadata(value, includeURL: true) ?? value
        guard !prefix.isEmpty else { return nil }
        return BrandRegistry.exact(prefix)?.name ?? prefix
    }

    private static func prefixBeforeBankMetadata(_ value: String, includeURL: Bool) -> String? {
        let range = NSRange(value.startIndex..., in: value)
        let bankMatch = bankMetadata?.firstMatch(in: value, range: range)?.range
        let urlMatch = includeURL ? bankURL?.firstMatch(in: value, range: range)?.range : nil
        let first = [bankMatch, urlMatch].compactMap { $0 }.min { $0.location < $1.location }
        guard let first, let start = Range(first, in: value)?.lowerBound else { return nil }
        return value[..<start].trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

import Foundation

/// Looks an expense-category name up in the generated keyword table.
///
/// Pure data, no network and no model: works on every device, offline, and
/// costs nothing. The table covers what an emoji depicts (Unicode CLDR) plus a
/// curated supplement for abstract categories — see
/// `Tools/build_emoji_keywords.py`.
enum EmojiKeywordIndex {

    /// Immutable search structures built together so a lookup never walks the
    /// entire keyword dictionary. Keeping the original dictionary position on
    /// every entry preserves the existing candidate order after an indexed
    /// prefix or typo search.
    struct Storage: Sendable {
        private struct Entry: Sendable {
            let keyword: String
            let characters: [Character]
            let emoji: [String]
        }

        private struct TypoBucket: Hashable, Sendable {
            let first: Character
            let length: Int
        }

        private let exact: [String: [String]]
        private let entries: [Entry]
        private let positionByKeyword: [String: Int]
        private let sortedPositions: [Int]
        private let typoPositions: [TypoBucket: [Int]]

        init(raw: String) {
            var exact: [String: [String]] = [:]
            exact.reserveCapacity(4_600)
            for line in raw.split(separator: "\n", omittingEmptySubsequences: true) {
                guard let tab = line.firstIndex(of: "\t") else { continue }
                let keyword = String(line[line.startIndex..<tab])
                let emoji = line[line.index(after: tab)...]
                    .split(separator: " ")
                    .map(String.init)
                exact[keyword] = emoji
            }

            var entries: [Entry] = []
            var positionByKeyword: [String: Int] = [:]
            var typoPositions: [TypoBucket: [Int]] = [:]
            entries.reserveCapacity(exact.count)
            positionByKeyword.reserveCapacity(exact.count)
            typoPositions.reserveCapacity(exact.count / 2)

            // Dictionary iteration was the old search order. Capture it once
            // so indexing changes cost, not which suggestions win the limit.
            for (keyword, emoji) in exact {
                let characters = Array(keyword)
                let position = entries.count
                entries.append(Entry(keyword: keyword, characters: characters, emoji: emoji))
                positionByKeyword[keyword] = position
                if let first = characters.first {
                    typoPositions[TypoBucket(first: first, length: characters.count), default: []]
                        .append(position)
                }
            }

            self.exact = exact
            self.entries = entries
            self.positionByKeyword = positionByKeyword
            self.sortedPositions = entries.indices.sorted {
                entries[$0].keyword < entries[$1].keyword
            }
            self.typoPositions = typoPositions
        }

        func contains(_ keyword: String) -> Bool {
            exact[keyword] != nil
        }

        func emoji(for query: String, limit: Int) -> [String] {
            var seen = Set<String>()
            var result: [String] = []

            func append(_ emoji: [String]) {
                for value in emoji where seen.insert(value).inserted {
                    result.append(value)
                    if result.count == limit { return }
                }
            }

            if let exact = exact[query] { append(exact) }

            if result.count < limit, query.count >= EmojiKeywordIndex.minimumStem {
                let typed = Array(query)
                var candidatePositions = positionsOfLongerPrefixes(for: query)

                // A typed inflection can also start with a complete, shorter
                // keyword: "dentistry" starts with "dentist".
                var prefix = ""
                prefix.reserveCapacity(query.utf8.count)
                for (offset, character) in typed.enumerated() {
                    prefix.append(character)
                    let length = offset + 1
                    if length >= EmojiKeywordIndex.minimumStem,
                       length < typed.count,
                       let position = positionByKeyword[prefix] {
                        candidatePositions.append(position)
                    }
                }

                candidatePositions.sort()
                for position in candidatePositions {
                    append(entries[position].emoji)
                    if result.count == limit { break }
                }
            }

            // Fuzzy matching remains a fallback only. Bucketing by the checks
            // the old loop performed first avoids visiting unrelated words.
            guard result.isEmpty, query.count >= EmojiKeywordIndex.minimumStem else {
                return result
            }
            let typed = Array(query)
            guard let first = typed.first else { return result }

            var candidatePositions: [Int] = []
            for length in max(0, typed.count - 1)...(typed.count + 1) {
                candidatePositions.append(
                    contentsOf: typoPositions[TypoBucket(first: first, length: length)] ?? []
                )
            }
            candidatePositions.sort()
            for position in candidatePositions {
                let entry = entries[position]
                guard EmojiKeywordIndex.isOneTypoApart(entry.characters, typed) else { continue }
                append(entry.emoji)
                if result.count == limit { break }
            }
            return result
        }

        /// Binary-searches the sorted keyword view, then returns positions in
        /// the original dictionary order. Prefix matches form one contiguous
        /// range in lexical order.
        private func positionsOfLongerPrefixes(for query: String) -> [Int] {
            var lower = 0
            var upper = sortedPositions.count
            while lower < upper {
                let middle = lower + (upper - lower) / 2
                if entries[sortedPositions[middle]].keyword < query {
                    lower = middle + 1
                } else {
                    upper = middle
                }
            }

            var result: [Int] = []
            var cursor = lower
            while cursor < sortedPositions.count {
                let position = sortedPositions[cursor]
                let keyword = entries[position].keyword
                guard keyword.hasPrefix(query) else { break }
                if keyword != query { result.append(position) }
                cursor += 1
            }
            return result
        }
    }
    private static let storage = Storage(raw: EmojiKeywords.raw)

    static func warmUp() {
        _ = storage
    }

    private static let minimumStem = 5

    /// Words that name a category rather than a company.
    private static let categories: Set<String> = Set(
        EmojiKeywords.categoryWords.split(separator: "\n").map(String.init)
    )

    static func namesACategory(_ name: String) -> Bool {
        categories.contains(name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    static func isEverydayWord(_ name: String) -> Bool {
        storage.contains(name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    static func emoji(for name: String, limit: Int = IconSuggestion.limit) -> [String] {
        let query = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard query.count >= 3 else { return [] }

        let whole = storage.emoji(for: query, limit: limit)
        let words = query.split(whereSeparator: \.isWhitespace)
        guard words.count > 1 else { return whole }

        var seen = Set(whole)
        var result = whole
        for word in words where word.count >= 3 && result.count < limit {
            for emoji in storage.emoji(for: String(word), limit: limit)
            where seen.insert(emoji).inserted {
                result.append(emoji)
                if result.count == limit { return result }
            }
        }
        return result
    }

    /// Edit distance ≤ 1 without building a matrix: equal lengths allow one
    /// substitution, a difference of one allows a single insertion.
    private static func isOneTypoApart(_ lhs: [Character], _ rhs: [Character]) -> Bool {
        if lhs.count == rhs.count {
            var differences = 0
            for index in lhs.indices where lhs[index] != rhs[index] {
                differences += 1
                if differences > 1 { return false }
            }
            return differences == 1
        }

        let longer = lhs.count > rhs.count ? lhs : rhs
        let shorter = lhs.count > rhs.count ? rhs : lhs
        guard longer.count == shorter.count + 1 else { return false }

        var long = 0
        var short = 0
        var skipped = false
        while long < longer.count, short < shorter.count {
            if longer[long] == shorter[short] {
                long += 1
                short += 1
                continue
            }
            if skipped { return false }
            skipped = true
            long += 1
        }
        return true
    }
}

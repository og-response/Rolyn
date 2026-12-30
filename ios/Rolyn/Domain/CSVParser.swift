import Foundation

enum CSVParser {

    static func rows(from text: String) -> [[String]] {
        rows(from: text, delimiter: detectDelimiter(in: text))
    }

    static let knownDelimiters: [Character] = [",", ";", "\t", "|"]

    static func detectDelimiter(in text: String) -> Character {
        var bestDelimiter: Character?
        var bestCount = 0

        // Quotes may legally span physical lines. Keeping quote state across
        // newlines prevents delimiters in a multiline comment from winning the
        // delimiter vote for the whole document.
        let characters = Array(stripBOM(text))
        var counts: [Character: Int] = [:]
        var insideQuotes = false
        var index = 0
        var logicalRows = 0

        func considerRow() {
            if let candidate = counts.max(by: delimiterCountIsLess), candidate.value > bestCount {
                bestDelimiter = candidate.key
                bestCount = candidate.value
            }
            counts = [:]
            logicalRows += 1
        }

        while index < characters.count, logicalRows < 64 {
            let character = characters[index]
            if character == "\"" {
                if insideQuotes, index + 1 < characters.count, characters[index + 1] == "\"" {
                    index += 2
                    continue
                }
                insideQuotes.toggle()
            } else if !insideQuotes, knownDelimiters.contains(character) {
                counts[character, default: 0] += 1
            } else if !insideQuotes, character.isNewline {
                let isSecondHalfOfCRLF = character == "\n"
                    && index > 0 && characters[index - 1] == "\r"
                if !isSecondHalfOfCRLF { considerRow() }
            }
            index += 1
        }
        if !counts.isEmpty { considerRow() }

        return bestDelimiter ?? ","
    }

    private static func delimiterCountIsLess(
        _ left: (key: Character, value: Int),
        _ right: (key: Character, value: Int)
    ) -> Bool {
        left.value == right.value
            ? knownDelimiters.firstIndex(of: left.key)! > knownDelimiters.firstIndex(of: right.key)!
            : left.value < right.value
    }

    static func rows(from text: String, delimiter: Character) -> [[String]] {
        var rows: [[String]] = []
        var field = ""
        var row: [String] = []
        var insideQuotes = false
        var sawMalformedUnescapedQuote = false
        var iterator = stripBOM(text).makeIterator()
        var pending: Character?

        func finishField() {
            row.append(field)
            field = ""
            sawMalformedUnescapedQuote = false
        }
        func finishRow() {
            finishField()
            if row.contains(where: { !$0.isEmpty }) { rows.append(row) }
            row = []
        }

        while let character = pending ?? iterator.next() {
            pending = nil

            if insideQuotes {
                if character == "\"" {
                    if let next = iterator.next() {
                        if next == "\"" {
                            field.append("\"")
                            if let afterPair = iterator.next() {
                                if sawMalformedUnescapedQuote,
                                   afterPair == delimiter || afterPair.isNewline {
                                    insideQuotes = false
                                }
                                pending = afterPair
                            } else {
                                insideQuotes = false
                            }
                        } else if next == delimiter || next.isNewline {
                            insideQuotes = false
                            pending = next
                        } else {
                            field.append("\"")
                            sawMalformedUnescapedQuote = true
                            pending = next
                        }
                    } else {
                        insideQuotes = false
                    }
                } else {
                    field.append(character)
                }
                continue
            }

            switch character {
            case "\"":
                insideQuotes = true
            case delimiter:
                finishField()
            default:
                if character.isNewline {
                    finishRow()
                } else {
                    field.append(character)
                }
            }
        }

        if !field.isEmpty || !row.isEmpty { finishRow() }
        return rows
    }

    static func dictionaries(from text: String) -> [[String: String]] {
        let all = rows(from: text)
        guard let header = all.first else { return [] }
        let keys = header.map { $0.trimmingCharacters(in: .whitespaces) }
        return all.dropFirst().map { row in
            var result: [String: String] = [:]
            for (index, key) in keys.enumerated() where !key.isEmpty {
                result[key] = index < row.count ? row[index].trimmingCharacters(in: .whitespaces) : ""
            }
            return result
        }
    }

    private static func stripBOM(_ text: String) -> String {
        text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
    }
}

enum CSVTextDecoder {
    enum Encoding: String, CaseIterable, Identifiable, Sendable {
        case automatic
        case utf8
        case windowsCP1250
        case windowsCP1251
        case windowsCP1252
        case isoLatin1

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .automatic: "Automatic"
            case .utf8: "UTF-8"
            case .windowsCP1250: "Windows-1250 (Central European)"
            case .windowsCP1251: "Windows-1251 (Cyrillic)"
            case .windowsCP1252: "Windows-1252 (Western European)"
            case .isoLatin1: "ISO-8859-1 (Latin-1)"
            }
        }

        fileprivate var stringEncoding: String.Encoding? {
            switch self {
            case .automatic: nil
            case .utf8: .utf8
            case .windowsCP1250: .windowsCP1250
            case .windowsCP1251: .windowsCP1251
            case .windowsCP1252: .windowsCP1252
            case .isoLatin1: .isoLatin1
            }
        }
    }

    static func decode(_ data: Data, encoding: Encoding = .automatic) throws -> String {
        // UTF-32 LE begins with the UTF-16 LE signature, so the longest marks
        // must be checked first. A signature describes the bytes even when a
        // different legacy encoding was selected for unsigned files.
        let byteOrderMarks: [(bytes: [UInt8], encoding: String.Encoding)] = [
            ([0xFF, 0xFE, 0x00, 0x00], .utf32LittleEndian),
            ([0x00, 0x00, 0xFE, 0xFF], .utf32BigEndian),
            ([0xEF, 0xBB, 0xBF], .utf8),
            ([0xFF, 0xFE], .utf16LittleEndian),
            ([0xFE, 0xFF], .utf16BigEndian),
        ]
        for mark in byteOrderMarks where data.starts(with: mark.bytes) {
            return try decodedText(Data(data.dropFirst(mark.bytes.count)), encoding: mark.encoding)
        }
        if let selectedEncoding = encoding.stringEncoding {
            return try decodedText(data, encoding: selectedEncoding)
        }
        if let text = String(data: data, encoding: .utf8) {
            return try readableText(text)
        }

        // Legacy encodings have overlapping byte ranges. Preserve the existing
        // Central/Western European order; Cyrillic files use an explicit choice
        // rather than silently reinterpreting Polish descriptions as Russian.
        let legacyEncodings: [String.Encoding] = [
            .windowsCP1250,
            .windowsCP1252,
            .isoLatin1,
        ]
        for encoding in legacyEncodings {
            if let text = String(data: data, encoding: encoding), !text.isEmpty {
                return try readableText(text)
            }
        }
        throw CSVTextDecodingError.invalidEncoding
    }

    private static func decodedText(_ data: Data, encoding: String.Encoding) throws -> String {
        let unitLength: Int
        switch encoding {
        case .utf16, .utf16LittleEndian, .utf16BigEndian: unitLength = 2
        case .utf32, .utf32LittleEndian, .utf32BigEndian: unitLength = 4
        default: unitLength = 1
        }
        // Foundation can silently drop a trailing partial UTF-16/32 code unit.
        guard data.count.isMultiple(of: unitLength) else {
            throw CSVTextDecodingError.invalidEncoding
        }
        guard let text = String(data: data, encoding: encoding) else {
            throw CSVTextDecodingError.invalidEncoding
        }
        return try readableText(text)
    }

    private static func readableText(_ text: String) throws -> String {
        guard !text.unicodeScalars.contains(where: { scalar in
            switch scalar.value {
            case 0...8, 11...12, 14...31, 127...159: true
            default: false
            }
        }) else {
            throw CSVTextDecodingError.binaryData
        }
        return text
    }
}

enum CSVTextDecodingError: Error, LocalizedError, Equatable {
    case invalidEncoding
    case binaryData

    var errorDescription: String? {
        switch self {
        case .invalidEncoding:
            "Couldn't decode this text file. Choose the text encoding used by your bank's export."
        case .binaryData:
            "This file contains binary data instead of readable text. Choose a CSV or text export."
        }
    }
}

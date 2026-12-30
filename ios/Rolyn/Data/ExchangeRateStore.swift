import Foundation
import os

actor ExchangeRateStore {
    struct Archive: Codable, Equatable {
        struct Coverage: Codable, Equatable {
            var from: Int
            var to: Int
        }
        var table = ExchangeRateTable.empty
        var coverage: [String: Coverage] = [:]
    }

    typealias Fetch = @Sendable (URL) async throws -> (Data, Int)

    static let longestRequestInDays = 360
    static let longestHistoryInDays = 3_660
    private static let weeklyCodes: Set<String> = [
        "ALL", "AMD", "AZN", "BAM", "GEL", "KGS", "KZT", "MDL", "MKD", "RSD", "TJS", "TMT", "UZS",
    ]
    private static let log = Logger(subsystem: "com.ostinos.rolyn", category: "ExchangeRates")

    private let fileURL: URL
    private let fetch: Fetch
    private var archive: Archive
    private var lastAttempt: [String: Date] = [:]

    init(fileURL: URL? = nil, fetch: Fetch? = nil) {
        let location = fileURL ?? URL.applicationSupportDirectory.appending(path: "ExchangeRates-v1.json")
        self.fileURL = location
        self.fetch = fetch ?? Self.liveFetch()
        archive = (try? JSONDecoder().decode(Archive.self, from: Data(contentsOf: location))) ?? Archive()
    }

    var table: ExchangeRateTable { archive.table }

    func update(codes: Set<String>, since start: Date?, now: Date, calendar: Calendar = .current) async -> Bool {
        let today = ExchangeRateTable.dayNumber(now, calendar: calendar)
        let first = max(
            today - Self.longestHistoryInDays,
            min(today, start.map { ExchangeRateTable.dayNumber($0, calendar: calendar) } ?? today)
                - ExchangeRateTable.longestGapInDays
        )
        let before = archive
        for code in Self.sourceCodes(codes).sorted() {
            if let attempt = lastAttempt[code], now.timeIntervalSince(attempt) < 3_600,
               archive.coverage[code].map({ $0.from <= first }) ?? true { continue }
            lastAttempt[code] = now
            for range in missingRanges(code: code, first: first, today: today) {
                guard await load(code: code, range: range) else {
                    lastAttempt[code] = nil
                    break
                }
            }
        }
        guard archive != before else { return false }
        save()
        return archive.table != before.table
    }

    func erase() {
        archive = Archive()
        lastAttempt = [:]
        try? FileManager.default.removeItem(at: fileURL)
    }

    static func sourceCodes(_ codes: Set<String>) -> Set<String> {
        Set(codes.compactMap { code in
            switch code {
            case "PLN": nil
            case "BGN": "EUR"
            default: CurrencyCatalog.entry(for: code) == nil ? nil : code
            }
        })
    }

    static func url(code: String, from: Int, to: Int) -> URL {
        let table = weeklyCodes.contains(code) ? "b" : "a"
        let days = "\(ExchangeRateTable.iso(day: from))/\(ExchangeRateTable.iso(day: to))"
        return URL(string: "https://api.nbp.pl/api/exchangerates/rates/\(table)/\(code.lowercased())/\(days)/?format=json")!
    }

    private func missingRanges(code: String, first: Int, today: Int) -> [ClosedRange<Int>] {
        guard let covered = archive.coverage[code] else { return Self.chunks(first...today) }
        var ranges: [ClosedRange<Int>] = []
        let lastQuote = archive.table.quotes[code]?.last?.day ?? 0
        let next = max(lastQuote, covered.to - ExchangeRateTable.longestGapInDays) + 1
        if next <= today { ranges += Self.chunks(next...today) }
        if first < covered.from { ranges += Self.chunks(first...(covered.from - 1)) }
        return ranges
    }

    private static func chunks(_ range: ClosedRange<Int>) -> [ClosedRange<Int>] {
        var result: [ClosedRange<Int>] = []
        var end = range.upperBound
        while end >= range.lowerBound {
            let start = max(range.lowerBound, end - longestRequestInDays + 1)
            result.append(start...end)
            end = start - 1
        }
        return result
    }

    private func load(code: String, range: ClosedRange<Int>) async -> Bool {
        struct Response: Decodable {
            struct Rate: Decodable { var effectiveDate: String; var mid: Decimal }
            var rates: [Rate]
        }
        do {
            let (data, status) = try await fetch(Self.url(code: code, from: range.lowerBound, to: range.upperBound))
            switch status {
            case 200:
                let quotes = try JSONDecoder().decode(Response.self, from: data).rates.compactMap { rate in
                    ExchangeRateTable.dayNumber(iso: rate.effectiveDate).map {
                        ExchangeRateTable.Quote(day: $0, zloty: rate.mid)
                    }
                }
                archive.table.merge([code: quotes])
            case 404:
                break
            default:
                return false
            }
            let known = archive.coverage[code]
            archive.coverage[code] = .init(
                from: min(known?.from ?? range.lowerBound, range.lowerBound),
                to: max(known?.to ?? range.upperBound, range.upperBound)
            )
            return true
        } catch {
            Self.log.error("exchange rates for \(code, privacy: .public) unavailable: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try JSONEncoder().encode(archive).write(to: fileURL, options: .atomic)
        } catch {
            Self.log.error("exchange rates not cached: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func liveFetch() -> Fetch {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 20
        configuration.waitsForConnectivity = false
        configuration.httpAdditionalHeaders = ["User-Agent": "Rolyn/1.0 (exchange rates; iOS)"]
        let session = URLSession(configuration: configuration)
        return { url in
            let (data, response) = try await session.data(from: url)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        }
    }
}

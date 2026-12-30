import Foundation
import SQLite3

enum StoreBackupImporter {

    struct Limits: Sendable {
        var maxFileBytes: Int
        var maxPageCount: Int
        var maxRowsPerQuery: Int
        var maxTotalRows: Int
        var maxTextBytes: Int
        var maxBlobBytes: Int
        var maxTotalValueBytes: Int
        var maxTotalImageBytes: Int
        var maxDuration: TimeInterval

        static let `default` = Limits()

        init(
            maxFileBytes: Int = 256 * 1_048_576,
            maxPageCount: Int = 131_072,
            maxRowsPerQuery: Int = 100_000,
            maxTotalRows: Int = 250_000,
            maxTextBytes: Int = 256 * 1_024,
            maxBlobBytes: Int = 8 * 1_048_576,
            maxTotalValueBytes: Int = 128 * 1_048_576,
            maxTotalImageBytes: Int = 32 * 1_048_576,
            maxDuration: TimeInterval = 15
        ) {
            self.maxFileBytes = maxFileBytes
            self.maxPageCount = maxPageCount
            self.maxRowsPerQuery = maxRowsPerQuery
            self.maxTotalRows = maxTotalRows
            self.maxTextBytes = maxTextBytes
            self.maxBlobBytes = maxBlobBytes
            self.maxTotalValueBytes = maxTotalValueBytes
            self.maxTotalImageBytes = maxTotalImageBytes
            self.maxDuration = maxDuration
        }
    }

    enum BackupError: Error, LocalizedError {
        case cannotOpen(String)
        case unsupportedFormat
        case corrupt(String)
        case noImportableData

        var errorDescription: String? {
            switch self {
            case .cannotOpen(let message):
                "Couldn't open this backup. \(message)"
            case .unsupportedFormat:
                "This .store file isn't a supported Rolyn backup."
            case .corrupt(let message):
                "The backup is damaged or incomplete. \(message)"
            case .noImportableData:
                "The backup contains no active accounts, categories, operations, or recurring rules."
            }
        }
    }

    static func parse(at url: URL, limits: Limits = .default) throws -> ImportPlan {
        try ImportFileReader.validateFile(
            at: url, maximumBytes: limits.maxFileBytes, kind: "backup"
        )
        let database = try BackupDatabase(url: url, limits: limits)
        guard try database.hasTable("ZWALLETENTITY"),
              try database.hasTable("ZCATEGORYENTITY"),
              try database.hasTable("ZOPERATIONENTITY"),
              try database.hasTable("ZCURRENCYENTITY") else {
            throw BackupError.unsupportedFormat
        }

        let images = try readImages(from: database, limits: limits)
        var problems: [(line: Int, reason: String)] = []
        let wallets = try readWallets(from: database)
        try validateUniqueIDs(in: wallets, id: \.id, kind: "account")
        let categories = try readCategories(from: database, images: images)
        try validateUniqueIDs(in: categories, id: \.id, kind: "category")
        let rows = try readOperations(
            from: database,
            wallets: wallets,
            categories: categories,
            problems: &problems
        )
        let recurringRules = try readRecurringRules(
            from: database,
            wallets: wallets,
            categories: categories,
            problems: &problems
        )
        try validateUniqueIDs(in: recurringRules, id: \.id, kind: "recurring rule")

        guard !wallets.isEmpty || !categories.isEmpty || !rows.isEmpty || !recurringRules.isEmpty else {
            throw BackupError.noImportableData
        }

        return ImportPlan(
            rows: rows,
            wallets: wallets,
            categories: categories,
            recurringRules: recurringRules,
            newWallets: wallets.map(\.name),
            newCategories: categories.map(\.name),
            newRecurringRules: recurringRules.count,
            duplicateCount: 0,
            problems: problems
        )
    }

    private static func validateUniqueIDs<T>(in records: [T], id: KeyPath<T, UUID>, kind: String) throws {
        var seen = Set<UUID>()
        for record in records where !seen.insert(record[keyPath: id]).inserted {
            throw BackupError.corrupt("The backup contains duplicate \(kind) identifiers.")
        }
    }

    // MARK: - Accounts

    private static func readWallets(from database: BackupDatabase) throws -> [ImportedWallet] {
        var result: [ImportedWallet] = []
        try database.query(
            """
            SELECT w.ZID, w.ZNAME, w.ZICON, w.ZCOLOR, w.ZINITIALBALANCE,
                   w.ZSORTORDER, w.ZINCLUDEINBALANCE, c.ZCODE, c.ZPRECISION
            FROM ZWALLETENTITY w
            LEFT JOIN ZCURRENCYENTITY c ON c.ZID = w.ZCURRENCYID
            WHERE COALESCE(w.ZISSOFTDELETED, 0) = 0
            ORDER BY w.ZSORTORDER, w.Z_PK
            """
        ) { row in
            guard let id = row.uuid(0), let name = row.text(1), !name.isEmpty else { return }
            let currency = Currency(
                code: row.text(7)?.uppercased() ?? "PLN",
                minorUnitExponent: normalizedPrecision(row.int(8))
            )
            let initial = row.decimal(4) ?? 0
            guard let initialBalance = Money(validating: initial, currency: currency) else {
                throw BackupError.corrupt("An account balance is outside the supported range.")
            }
            result.append(ImportedWallet(
                id: id,
                name: name,
                iconAsset: normalizedSymbol(row.text(2), fallback: "creditcard.fill"),
                iconColorHex: parseColor(row.text(3), fallback: 0x2FA84C),
                currency: currency,
                initialBalance: initialBalance,
                sortOrder: row.int(5),
                includeInBalance: row.int(6) != 0
            ))
        }
        return result
    }

    // MARK: - Categories and their embedded images

    private static func readImages(
        from database: BackupDatabase, limits: Limits
    ) throws -> [String: Data] {
        guard try database.hasTable("ZCATEGORYICONENTITY") else { return [:] }
        var result: [String: Data] = [:]
        var totalImageBytes = 0
        try database.query(
            """
            SELECT ZIDENTIFIEDBY, ZIMAGEDATA
            FROM ZCATEGORYICONENTITY
            WHERE ZIDENTIFIEDBY IS NOT NULL AND ZIMAGEDATA IS NOT NULL
            """
        ) { row in
            guard let identifier = row.text(0),
                  let stored = row.data(1),
                  let image = unpackImage(stored) else { return }
            totalImageBytes = Money.saturatedAdd(totalImageBytes, image.count)
            guard totalImageBytes <= limits.maxTotalImageBytes else {
                throw ImportResourceError.limitExceeded(
                    "The backup contains too much category image data."
                )
            }
            result[identifier.uppercased()] = image
        }
        return result
    }

    private static func readCategories(
        from database: BackupDatabase,
        images: [String: Data]
    ) throws -> [ImportedCategory] {
        var result: [ImportedCategory] = []
        try database.query(
            """
            SELECT ZID, ZNAME, ZICON, ZCOLOR, ZPARENTID, ZTYPE
            FROM ZCATEGORYENTITY
            WHERE COALESCE(ZISSOFTDELETED, 0) = 0
            ORDER BY ZTYPE, ZSORTORDER, Z_PK
            """
        ) { row in
            guard let id = row.uuid(0), let name = row.text(1), !name.isEmpty else { return }
            let rawIcon = row.text(2)
            let image = photoIdentifier(in: rawIcon).flatMap { images[$0.uppercased()] }
            result.append(ImportedCategory(
                id: id,
                name: name,
                icon: normalizedSymbol(rawIcon, fallback: "tag.fill"),
                colorHex: parseColor(row.text(3), fallback: 0x8E8E93),
                parentId: row.uuid(4),
                kind: categoryKind(row.text(5)),
                imageData: image
            ))
        }

        let availableIds = Set(result.map(\.id))
        for index in result.indices where result[index].parentId.map({ !availableIds.contains($0) }) == true {
            result[index].parentId = nil
        }
        return result
    }

    // MARK: - Operations

    private static func readOperations(
        from database: BackupDatabase,
        wallets: [ImportedWallet],
        categories: [ImportedCategory],
        problems: inout [(line: Int, reason: String)]
    ) throws -> [ImportedRow] {
        let walletsById = Dictionary(keepingFirst: wallets.map { ($0.id, $0) })
        let categoriesById = Dictionary(keepingFirst: categories.map { ($0.id, $0) })
        var result: [ImportedRow] = []
        var seenIds = Set<UUID>()

        try database.query(
            """
            SELECT o.Z_PK, o.ZID, o.ZOCCURREDON, o.ZTYPE, o.ZAMOUNT, o.ZCOMMENT,
                   o.ZWALLETID, w.ZNAME, o.ZDESTINATIONWALLETID, d.ZNAME,
                   o.ZCATEGORYID, cat.ZNAME, cur.ZCODE, cur.ZPRECISION
            FROM ZOPERATIONENTITY o
            LEFT JOIN ZWALLETENTITY w ON w.ZID = o.ZWALLETID
            LEFT JOIN ZWALLETENTITY d ON d.ZID = o.ZDESTINATIONWALLETID
            LEFT JOIN ZCATEGORYENTITY cat ON cat.ZID = o.ZCATEGORYID
            LEFT JOIN ZCURRENCYENTITY cur ON cur.ZID = o.ZCURRENCYID
            WHERE COALESCE(o.ZISSOFTDELETED, 0) = 0
            ORDER BY o.ZOCCURREDON, o.Z_PK
            """
        ) { row in
            let record = row.int(0)
            guard let id = row.uuid(1) else {
                problems.append((record, "Operation has no valid id"))
                return
            }
            guard seenIds.insert(id).inserted else {
                throw BackupError.corrupt("The backup contains duplicate operation identifiers.")
            }
            guard let walletId = row.uuid(6), let wallet = walletsById[walletId] else {
                problems.append((record, "Operation refers to a deleted or missing account"))
                return
            }
            guard !row.isNull(2), let amount = row.decimal(4) else {
                problems.append((record, "Operation has no valid date or amount"))
                return
            }

            let destinationId = row.uuid(8)
            let rawType = row.text(3)?.lowercased() ?? ""
            guard let kind = operationKind(rawType, amount: amount, destinationId: destinationId) else {
                problems.append((record, "Unsupported operation type “\(rawType)”"))
                return
            }
            if case .transfer = kind,
               destinationId.flatMap({ walletsById[$0] }) == nil {
                problems.append((record, "Transfer refers to a deleted or missing destination account"))
                return
            }

            let currency = Currency(
                code: row.text(12)?.uppercased() ?? wallet.currency.code,
                minorUnitExponent: row.isNull(13)
                    ? wallet.currency.minorUnitExponent
                    : normalizedPrecision(row.int(13))
            )
            let categoryId = row.uuid(10).flatMap { categoriesById[$0] == nil ? nil : $0 }
            guard let money = Money(validating: abs(amount), currency: currency) else {
                problems.append((record, "Operation amount is outside the supported range"))
                return
            }
            guard let occurredOn = row.date(2) else {
                problems.append((record, "Operation date is invalid"))
                return
            }
            result.append(ImportedRow(
                sourceId: id,
                date: occurredOn,
                kind: kind,
                money: money,
                walletName: wallet.name,
                walletId: walletId,
                destinationWalletName: destinationId.flatMap { walletsById[$0]?.name },
                destinationWalletId: destinationId,
                categoryName: categoryId.flatMap { categoriesById[$0]?.name },
                categoryId: categoryId,
                comment: row.text(5) ?? "",
                importKey: "store:\(id.uuidString.lowercased())"
            ))
        }
        return result
    }

    // MARK: - Recurring rules

    private static func readRecurringRules(
        from database: BackupDatabase,
        wallets: [ImportedWallet],
        categories: [ImportedCategory],
        problems: inout [(line: Int, reason: String)]
    ) throws -> [ImportedRecurringRule] {
        guard try database.hasTable("ZRECURRINGTEMPLATEENTITY") else { return [] }
        let walletsById = Dictionary(keepingFirst: wallets.map { ($0.id, $0) })
        let categoryIds = Set(categories.map(\.id))
        var result: [ImportedRecurringRule] = []

        try database.query(
            """
            SELECT r.Z_PK, r.ZID, r.ZNAME, r.ZAMOUNT, r.ZTYPE, r.ZDAYOFMONTH,
                   COALESCE(r.ZNEXTOCCURRENCEDATE, r.ZSTARTDATE, r.ZCREATEDAT),
                   r.ZCOMMENT, r.ZWALLETID, r.ZCATEGORYID, cur.ZCODE, cur.ZPRECISION,
                   r.ZFREQUENCY, r.ZFREQUENCYINTERVAL
            FROM ZRECURRINGTEMPLATEENTITY r
            LEFT JOIN ZCURRENCYENTITY cur ON cur.ZID = r.ZCURRENCYID
            WHERE COALESCE(r.ZISSOFTDELETED, 0) = 0 AND COALESCE(r.ZISACTIVE, 0) != 0
            ORDER BY r.Z_PK
            """
        ) { row in
            let record = row.int(0)
            guard (row.text(12)?.lowercased() ?? "") == "monthly",
                  row.int(13) == 1 else {
                problems.append((record, "Only monthly recurring rules can be imported"))
                return
            }
            guard let id = row.uuid(1),
                  let walletId = row.uuid(8),
                  let wallet = walletsById[walletId],
                  let amount = row.decimal(3),
                  !row.isNull(6) else {
                problems.append((record, "Recurring rule is incomplete"))
                return
            }
            let day = row.int(5)
            guard (1...31).contains(day) else {
                problems.append((record, "Recurring rule has an invalid day of month"))
                return
            }
            let rawType = row.text(4)?.lowercased() ?? ""
            let kind: TransactionKind
            switch rawType {
            case "expense":
                kind = .expense
            case "income":
                kind = .income
            default:
                problems.append((record, "Unsupported recurring rule type “\(rawType)”"))
                return
            }
            let currency = Currency(
                code: row.text(10)?.uppercased() ?? wallet.currency.code,
                minorUnitExponent: row.isNull(11)
                    ? wallet.currency.minorUnitExponent
                    : normalizedPrecision(row.int(11))
            )
            guard currency == wallet.currency else {
                problems.append((record, "Recurring rule currency doesn't match its account"))
                return
            }
            let categoryId = row.uuid(9).flatMap { categoryIds.contains($0) ? $0 : nil }
            guard let money = Money(validating: abs(amount), currency: currency) else {
                problems.append((record, "Recurring rule amount is outside the supported range"))
                return
            }
            guard let nextFire = row.date(6) else {
                problems.append((record, "Recurring rule date is invalid"))
                return
            }
            result.append(ImportedRecurringRule(
                id: id,
                name: row.text(2) ?? "Recurring operation",
                money: money,
                kind: kind,
                walletId: walletId,
                categoryId: categoryId,
                comment: row.text(7) ?? "",
                monthlyDay: day,
                nextFireDate: nextFire
            ))
        }
        return result
    }

    // MARK: - Value conversion

    private static func operationKind(
        _ raw: String,
        amount: Decimal,
        destinationId: UUID?
    ) -> TransactionKind? {
        switch raw {
        case "expense":
            return .expense
        case "income":
            return .income
        case "adjustment":
            return amount < 0 ? .expense : .income
        case "transfer":
            return destinationId.map(TransactionKind.transfer(toAccountId:))
        default:
            return nil
        }
    }

    private static func categoryKind(_ raw: String?) -> CategoryKind {
        switch raw?.lowercased() {
        case "income": .income
        case "expense": .expense
        default: .both
        }
    }

    private static func normalizedPrecision(_ value: Int) -> Int {
        min(max(value, 0), 6)
    }

    private static func parseColor(_ value: String?, fallback: UInt32) -> UInt32 {
        guard var value, !value.isEmpty else { return fallback }
        value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("#") { value.removeFirst() }
        guard (value.count == 6 || value.count == 8),
              let color = UInt32(value, radix: 16) else { return fallback }
        return value.count == 8 ? color >> 8 : color
    }

    private static func normalizedSymbol(_ value: String?, fallback: String) -> String {
        guard let value, !value.isEmpty,
              !value.hasPrefix("photo:"),
              value.unicodeScalars.allSatisfy(\.isASCII) else { return fallback }
        return value
    }

    private static func photoIdentifier(in value: String?) -> String? {
        guard let value, value.hasPrefix("photo:") else { return nil }
        let components = value.split(separator: ":", omittingEmptySubsequences: false)
        guard components.count > 1 else { return nil }
        return String(components[1])
    }

    private static func unpackImage(_ stored: Data) -> Data? {
        guard let marker = stored.first else { return nil }
        switch marker {
        case 0x01:
            let payload = stored.dropFirst()
            guard payload.starts(with: [0x89, 0x50, 0x4E, 0x47])
                    || payload.starts(with: [0xFF, 0xD8, 0xFF])
                    || payload.starts(with: [0x00, 0x00, 0x00]) else { return nil }
            return Data(payload)
        case 0x02:
            return nil
        default:
            return stored
        }
    }
}

// MARK: - Minimal read-only SQLite wrapper

private final class BackupDatabase {
    private var handle: OpaquePointer?
    private let limits: StoreBackupImporter.Limits
    private let deadlineUptime: TimeInterval
    private var totalRows = 0
    private var totalValueBytes = 0

    init(url: URL, limits: StoreBackupImporter.Limits) throws {
        self.limits = limits
        deadlineUptime = ProcessInfo.processInfo.systemUptime + max(0.1, limits.maxDuration)
        let encodedPath = url.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
            ?? url.path
        let uri = "file:\(encodedPath)?immutable=1"
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX
        let result = sqlite3_open_v2(uri, &handle, flags, nil)
        guard result == SQLITE_OK, handle != nil else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "Unknown SQLite error."
            if let handle { sqlite3_close(handle) }
            handle = nil
            throw StoreBackupImporter.BackupError.cannotOpen(message)
        }

        guard let handle else {
            throw StoreBackupImporter.BackupError.cannotOpen("The database is unavailable.")
        }
        let maximumValueBytes = max(limits.maxTextBytes, limits.maxBlobBytes)
        sqlite3_limit(
            handle, SQLITE_LIMIT_LENGTH,
            Int32(min(maximumValueBytes, Int(Int32.max)))
        )
        sqlite3_limit(handle, SQLITE_LIMIT_COLUMN, 128)
        sqlite3_limit(handle, SQLITE_LIMIT_SQL_LENGTH, 1_048_576)
        sqlite3_busy_timeout(handle, 100)

        let pageCount = try Self.scalarInt(handle, sql: "PRAGMA page_count")
        let pageSize = try Self.scalarInt(handle, sql: "PRAGMA page_size")
        guard pageCount >= 0, pageCount <= limits.maxPageCount,
              pageSize > 0, pageSize <= 65_536 else {
            throw ImportResourceError.limitExceeded("The backup database has too many pages.")
        }

        sqlite3_progress_handler(
            handle,
            10_000,
            { context in
                guard let context else { return 1 }
                let database = Unmanaged<BackupDatabase>
                    .fromOpaque(context)
                    .takeUnretainedValue()
                return database.hasTimedOut ? 1 : 0
            },
            Unmanaged.passUnretained(self).toOpaque()
        )
    }

    deinit {
        if let handle {
            sqlite3_progress_handler(handle, 0, nil, nil)
            sqlite3_close(handle)
        }
    }

    func hasTable(_ name: String) throws -> Bool {
        var found = false
        try query(
            "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = '\(name)' LIMIT 1"
        ) { _ in
            found = true
        }
        return found
    }

    func query(_ sql: String, row: (BackupRow) throws -> Void) throws {
        guard let handle else {
            throw StoreBackupImporter.BackupError.cannotOpen("The database is closed.")
        }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else {
            throw StoreBackupImporter.BackupError.corrupt(String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(statement) }

        var queryRows = 0

        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                guard !hasTimedOut else {
                    throw ImportResourceError.timedOut("backup")
                }
                queryRows += 1
                totalRows += 1
                guard queryRows <= limits.maxRowsPerQuery,
                      totalRows <= limits.maxTotalRows else {
                    throw ImportResourceError.limitExceeded(
                        "The backup contains too many database rows."
                    )
                }

                for index in 0..<sqlite3_column_count(statement) {
                    let type = sqlite3_column_type(statement, index)
                    guard type == SQLITE_TEXT || type == SQLITE_BLOB else { continue }
                    let byteCount = Int(sqlite3_column_bytes(statement, index))
                    let maximum = type == SQLITE_TEXT ? limits.maxTextBytes : limits.maxBlobBytes
                    guard byteCount >= 0, byteCount <= maximum else {
                        throw ImportResourceError.limitExceeded(
                            type == SQLITE_TEXT
                                ? "A text value in the backup is too large."
                                : "A binary value in the backup is too large."
                        )
                    }
                    totalValueBytes = Money.saturatedAdd(totalValueBytes, byteCount)
                    guard totalValueBytes <= limits.maxTotalValueBytes else {
                        throw ImportResourceError.limitExceeded(
                            "The backup expands to too much decoded data."
                        )
                    }
                }
                try row(BackupRow(statement: statement))
            case SQLITE_DONE:
                return
            case SQLITE_INTERRUPT:
                throw ImportResourceError.timedOut("backup")
            case SQLITE_TOOBIG, SQLITE_NOMEM:
                throw ImportResourceError.limitExceeded(
                    "A database value exceeds the safe import limit."
                )
            default:
                throw StoreBackupImporter.BackupError.corrupt(String(cString: sqlite3_errmsg(handle)))
            }
        }
    }

    private var hasTimedOut: Bool {
        ProcessInfo.processInfo.systemUptime >= deadlineUptime
    }

    private static func scalarInt(_ handle: OpaquePointer, sql: String) throws -> Int {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else {
            throw StoreBackupImporter.BackupError.corrupt(
                String(cString: sqlite3_errmsg(handle))
            )
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else {
            throw StoreBackupImporter.BackupError.corrupt(
                String(cString: sqlite3_errmsg(handle))
            )
        }
        return Int(sqlite3_column_int64(statement, 0))
    }
}

private struct BackupRow {
    let statement: OpaquePointer

    func isNull(_ index: Int32) -> Bool {
        sqlite3_column_type(statement, index) == SQLITE_NULL
    }

    func int(_ index: Int32) -> Int {
        Int(sqlite3_column_int64(statement, index))
    }

    func double(_ index: Int32) -> Double {
        sqlite3_column_double(statement, index)
    }

    /// A SQLite REAL can carry NaN/Inf or an absurd magnitude; each produces a
    /// broken `Date` that traps later calendar/aggregation math. Reject anything
    /// non-finite or far outside a plausible calendar range (~year 987–3015).
    func date(_ index: Int32) -> Date? {
        let seconds = double(index)
        guard seconds.isFinite, abs(seconds) < 3.2e10 else { return nil }
        return Date(timeIntervalSinceReferenceDate: seconds)
    }

    func text(_ index: Int32) -> String? {
        guard !isNull(index), let pointer = sqlite3_column_text(statement, index) else { return nil }
        return String(cString: pointer)
    }

    func decimal(_ index: Int32) -> Decimal? {
        guard let value = text(index) else { return nil }
        return Decimal(string: value, locale: Locale(identifier: "en_US_POSIX"))
    }

    func data(_ index: Int32) -> Data? {
        guard !isNull(index) else { return nil }
        let count = Int(sqlite3_column_bytes(statement, index))
        guard count > 0, let pointer = sqlite3_column_blob(statement, index) else { return nil }
        return Data(bytes: pointer, count: count)
    }

    func uuid(_ index: Int32) -> UUID? {
        guard let bytes = data(index), bytes.count == 16 else { return nil }
        return bytes.withUnsafeBytes { rawBuffer in
            let value = rawBuffer.bindMemory(to: UInt8.self)
            return UUID(uuid: (
                value[0], value[1], value[2], value[3],
                value[4], value[5], value[6], value[7],
                value[8], value[9], value[10], value[11],
                value[12], value[13], value[14], value[15]
            ))
        }
    }
}

import Foundation
import Compression

struct ImportedWallet: Hashable, Sendable {
    var id: UUID
    var name: String
    var iconAsset: String
    var iconColorHex: UInt32
    var currency: Currency
    var initialBalance: Money
    var sortOrder: Int
    var includeInBalance: Bool
}

struct ImportedCategory: Hashable, Sendable {
    var id: UUID
    var name: String
    var icon: String
    var colorHex: UInt32
    var parentId: UUID?
    var kind: CategoryKind
    var imageData: Data?
}

struct ImportedRecurringRule: Hashable, Sendable {
    var id: UUID
    var name: String
    var money: Money
    var kind: TransactionKind
    var walletId: UUID
    var categoryId: UUID?
    var comment: String
    var monthlyDay: Int
    var nextFireDate: Date
}

struct ImportedRow: Hashable, Sendable {
    var sourceId: UUID? = nil
    var date: Date
    var kind: TransactionKind
    var money: Money
    var walletName: String
    var walletId: UUID? = nil
    var destinationWalletName: String?
    var destinationWalletId: UUID? = nil
    var categoryName: String?
    var suggestedCategoryParentName: String? = nil
    /// The file's own parent category, as a Rolyn export writes it; `categoryName` is then its subcategory.
    var categoryParentName: String? = nil
    var categoryId: UUID? = nil
    var comment: String
    var merchantName: String? = nil
    var needsReview: Bool = false
    var importKey: String
    var deduplicationIgnoresWallet: Bool = false
    var line: Int = 0
    var received: Money? = nil

    var arrivingMoney: Money { received ?? money }
}

struct MerchantCategorySuggestion: Hashable, Sendable {
    var merchantName: String
    var parentName: String
}

enum MerchantCategorizer {
    private struct Rule {
        var merchantName: String?
        var parentName: String
        var tokens: [String]
        var exactTokens: [String] = []
        var prefixTokens: [String] = []
    }

    private static let rules: [Rule] = [
        Rule(merchantName: "Uber Eats", parentName: "Food & Drinks", tokens: ["ubereats"]),
        Rule(merchantName: "Glovo", parentName: "Food & Drinks", tokens: ["glovo"]),
        Rule(merchantName: "Wolt", parentName: "Food & Drinks", tokens: ["wolt"]),
        Rule(merchantName: "Pyszne.pl", parentName: "Food & Drinks", tokens: ["pyszne"]),
        Rule(merchantName: "McDonald’s", parentName: "Food & Drinks", tokens: ["mcdonald"]),
        Rule(merchantName: "KFC", parentName: "Food & Drinks", tokens: ["kfc"]),
        Rule(merchantName: "Burger King", parentName: "Food & Drinks", tokens: ["burgerking"]),
        Rule(merchantName: "Starbucks", parentName: "Food & Drinks", tokens: ["starbucks"]),
        Rule(merchantName: "Starbucks", parentName: "Food & Drinks", tokens: ["plsbx"]),
        Rule(merchantName: "Biedronka", parentName: "Food & Drinks", tokens: ["biedronka"]),
        Rule(merchantName: "Lidl", parentName: "Food & Drinks", tokens: ["lidl"]),
        Rule(merchantName: "Żabka", parentName: "Food & Drinks", tokens: ["zabka"]),
        Rule(merchantName: "Carrefour", parentName: "Food & Drinks", tokens: ["carrefour"]),
        Rule(merchantName: "Auchan", parentName: "Food & Drinks", tokens: ["auchan"]),
        Rule(merchantName: "Kaufland", parentName: "Food & Drinks", tokens: ["kaufland"]),
        Rule(merchantName: "Aldi", parentName: "Food & Drinks", tokens: ["aldi"]),
        Rule(merchantName: "Jakdojade", parentName: "Transport", tokens: ["jakdojade"]),
        Rule(merchantName: "Uber", parentName: "Transport", tokens: ["uber", "ubrpending"]),
        Rule(merchantName: "Bolt", parentName: "Transport", tokens: ["bolt"]),
        Rule(merchantName: "Free Now", parentName: "Transport", tokens: ["freenow"]),
        Rule(merchantName: "MPK Kraków", parentName: "Transport", tokens: ["mpkkrakow", "mpkkraków"]),
        Rule(merchantName: "Koleo", parentName: "Transport", tokens: ["koleo"]),
        Rule(merchantName: "PKP Intercity", parentName: "Transport", tokens: ["pkpintercity"]),
        Rule(merchantName: "PKP Intercity", parentName: "Transport", tokens: ["biletintercity"]),
        Rule(merchantName: "Leo Express", parentName: "Transport", tokens: ["leoexpress"]),
        Rule(merchantName: "LOT", parentName: "Transport", tokens: [], exactTokens: ["lot"]),
        Rule(merchantName: "Orlen", parentName: "Transport", tokens: ["orlen"]),
        Rule(merchantName: "Shell", parentName: "Transport", tokens: ["shell"]),
        Rule(merchantName: "Circle K", parentName: "Transport", tokens: ["circlek"]),
        Rule(merchantName: "Bershka", parentName: "Fashion", tokens: ["bershka"]),
        Rule(merchantName: "Zara", parentName: "Fashion", tokens: ["zara"]),
        Rule(merchantName: "H&M", parentName: "Fashion", tokens: ["h&m", "hennesmauritz"]),
        Rule(merchantName: "Reserved", parentName: "Fashion", tokens: ["reserved"]),
        Rule(merchantName: "Sinsay", parentName: "Fashion", tokens: ["sinsay"]),
        Rule(merchantName: "Shein", parentName: "Fashion", tokens: ["shein"]),
        Rule(merchantName: "Nike", parentName: "Fashion", tokens: ["nike"]),
        Rule(merchantName: "Puma", parentName: "Fashion", tokens: ["skleppuma"]),
        Rule(merchantName: "Pull&Bear", parentName: "Fashion", tokens: ["pull&bear", "pullbear"]),
        Rule(merchantName: "Oysho", parentName: "Fashion", tokens: ["oysho"]),
        Rule(merchantName: "Stradivarius", parentName: "Fashion", tokens: ["stradivarius"]),
        Rule(merchantName: "Koton", parentName: "Fashion", tokens: ["koton"]),
        Rule(merchantName: "Rossmann", parentName: "Health & Wellness", tokens: ["rossmann"]),
        Rule(merchantName: "Hebe", parentName: "Health & Wellness", tokens: ["hebe"]),
        Rule(merchantName: "Ziko Apteka", parentName: "Health & Wellness", tokens: ["zikoapteka"]),
        Rule(merchantName: "Dr. Max", parentName: "Health & Wellness", tokens: ["drmax"]),
        Rule(merchantName: "Super-Pharm", parentName: "Health & Wellness", tokens: ["superpharm"]),
        Rule(merchantName: "Drogerie Natura", parentName: "Health & Wellness", tokens: ["drogerienatura"]),
        Rule(merchantName: "Decathlon", parentName: "Health & Wellness", tokens: ["decathlon"]),
        Rule(merchantName: "Revolut", parentName: "Financial Services", tokens: ["revolut"]),
        Rule(merchantName: "PayU", parentName: "Financial Services", tokens: ["payu"]),
        Rule(merchantName: "PayPal", parentName: "Financial Services", tokens: ["paypal"]),
        Rule(merchantName: "Przelewy24", parentName: "Financial Services", tokens: ["przelewy24"]),
        Rule(merchantName: "Wise", parentName: "Financial Services", tokens: [], exactTokens: ["wise"]),
        Rule(merchantName: "Netflix", parentName: "Subscriptions", tokens: ["netflix"]),
        Rule(merchantName: "Spotify", parentName: "Subscriptions", tokens: ["spotify"]),
        Rule(merchantName: "Supercell", parentName: "Subscriptions", tokens: ["supercell"]),
        Rule(merchantName: "Orange Flex", parentName: "Subscriptions", tokens: ["orangeflex"]),
        Rule(merchantName: "Play", parentName: "Subscriptions", tokens: ["doladowaniaplay"]),
        Rule(merchantName: "Netia", parentName: "Subscriptions", tokens: ["netia"]),
        Rule(merchantName: "Cinema City", parentName: "Subscriptions", tokens: ["cinemacity"]),
        Rule(merchantName: "Apple", parentName: "Subscriptions", tokens: ["applecom"]),
        Rule(merchantName: "IKEA", parentName: "Home", tokens: ["ikea"]),
        Rule(merchantName: "Leroy Merlin", parentName: "Home", tokens: ["leroymerlin"]),
        Rule(merchantName: "OBI", parentName: "Home", tokens: ["marketobi"]),
        Rule(merchantName: "Media Expert", parentName: "Home", tokens: ["mediaexpert"]),
        Rule(merchantName: "Media Markt", parentName: "Home", tokens: ["mediamarkt"]),
        Rule(merchantName: "Action", parentName: "Home", tokens: [], prefixTokens: ["action"]),
        Rule(merchantName: "Polenergia", parentName: "Home", tokens: ["polenergia"]),
        Rule(merchantName: "Twinkl", parentName: "Family", tokens: ["twinkl"]),
        Rule(merchantName: "Smyk", parentName: "Family", tokens: ["smyk"]),
        Rule(merchantName: "Fundacja", parentName: "Gifts & Giving", tokens: ["fundacja"]),
        Rule(merchantName: nil, parentName: "Food & Drinks", tokens: [
            "restaurant", "restauracja", "pizzeria", "pizza", "kebab", "sushi", "cafe", "coffee",
            "cukiernia", "piekarnia", "catering", "chaczapu", "gosciniec",
        ]),
        Rule(merchantName: nil, parentName: "Health & Wellness", tokens: [
            "apteka", "pharmacy",
        ]),
    ]

    static func suggestion(
        for rawDescription: String,
        operationDescription: String = "",
        kind: TransactionKind
    ) -> MerchantCategorySuggestion? {
        guard case .expense = kind else { return nil }
        let searchable = normalized(rawDescription)
        let cleanedName = cleanedMerchantName(rawDescription)
        let cleanedSearchable = normalized(cleanedName)
        guard searchable.count >= 3 else { return nil }

        if let rule = rules.first(where: { rule in
            rule.tokens.contains { searchable.contains(normalized($0)) }
                || rule.exactTokens.contains { cleanedSearchable == normalized($0) }
                || rule.prefixTokens.contains { cleanedSearchable.hasPrefix(normalized($0)) }
        }) {
            let name = rule.merchantName ?? cleanedName
            guard name.count >= 2 else { return nil }
            return MerchantCategorySuggestion(merchantName: name, parentName: rule.parentName)
        }

        guard isCommercialOperation(operationDescription),
              isPlausibleMerchantName(cleanedName) else { return nil }
        let name = cleanedName
        guard name.count >= 2 else { return nil }
        return MerchantCategorySuggestion(merchantName: name, parentName: "Uncategorized")
    }

    private static func normalized(_ value: String) -> String {
        value
            .folding(
                options: [.diacriticInsensitive, .caseInsensitive],
                locale: Locale(identifier: "pl_PL")
            )
            .lowercased()
            .filter { $0.isLetter || $0.isNumber }
    }

    private static func cleanedMerchantName(_ value: String) -> String {
        let withoutDate = value.components(separatedBy: "DATA TRANSAKCJI:").first ?? value
        let withoutLocation = withoutDate.components(separatedBy: "/").first ?? withoutDate
        var collapsed = withoutLocation
            .replacingOccurrences(of: "\"", with: "")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(
                CharacterSet(charactersIn: "\"'")
            ))
        collapsed = replacingPattern("(?i)^www\\.", in: collapsed, with: "")
        collapsed = replacingPattern("(?i)\\.(com\\.pl|com|pl)$", in: collapsed, with: "")
        collapsed = replacingPattern(
            "(?i)(?<=\\p{L})\\s*\\*+\\d{2,}\\*.*$",
            in: collapsed,
            with: ""
        )
        collapsed = replacingPattern("(?i)(?<=\\p{L})\\d{2,}$", in: collapsed, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let letters = collapsed.filter(\.isLetter)
        if !letters.isEmpty && letters == letters.uppercased() {
            return collapsed.capitalized(with: Locale(identifier: "pl_PL"))
        }
        return collapsed
    }

    private static func isCommercialOperation(_ value: String) -> Bool {
        let token = normalized(value)
        return [
            "zakupprzyuzyciukarty",
            "blikzakupecommerce",
            "cardpurchase",
            "cardpayment",
            "pospurchase",
            "ecommercepurchase",
            "platnosckarta",
        ].contains { token.contains($0) }
    }

    private static func isPlausibleMerchantName(_ value: String) -> Bool {
        let token = normalized(value)
        guard value.count >= 2,
              value.count <= 80,
              value.contains(where: \.isLetter) else { return false }
        return ![
            "transfer", "przelew", "platnosc", "payment", "zakup", "purchase",
            "http", "https", "datatransakcji",
        ].contains(token)
    }

    private static func replacingPattern(
        _ pattern: String,
        in value: String,
        with replacement: String
    ) -> String {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return value }
        let range = NSRange(value.startIndex..., in: value)
        return expression.stringByReplacingMatches(
            in: value,
            range: range,
            withTemplate: replacement
        )
    }
}

struct ImportedStatementBalances: Hashable, Sendable {
    var opening: Money
    var closing: Money

    func matches(rows: [ImportedRow]) -> Bool {
        guard rows.allSatisfy({ $0.money.currency == opening.currency }),
              closing.currency == opening.currency else { return false }
        var net = 0
        for row in rows {
            let amount = row.money.magnitudeMinor
            let delta: Int
            switch row.kind {
            case .expense:
                delta = -amount
            case .income:
                delta = amount
            case .transfer:
                delta = -amount
            case .adjustment:
                delta = row.money.amountMinor
            }
            let (next, overflow) = net.addingReportingOverflow(delta)
            guard !overflow else { return false }
            net = next
        }
        let (result, overflow) = opening.amountMinor.addingReportingOverflow(net)
        return !overflow && result == closing.amountMinor
    }
}

struct ImportPlan: Sendable {
    /// Prevent re-namespacing when a resolved preview is later applied.
    var sharedNamespace: UUID? = nil
    var rows: [ImportedRow]
    var wallets: [ImportedWallet] = []
    var categories: [ImportedCategory] = []
    var recurringRules: [ImportedRecurringRule] = []
    var newWallets: [String]
    var newCategories: [String]
    var newRecurringRules: Int = 0
    var duplicateCount: Int
    var categoryAssignmentCount: Int = 0
    var problems: [(line: Int, reason: String)]
    var statementBalances: ImportedStatementBalances? = nil
    var statementBalanceAccountName: String? = nil

    var isEmpty: Bool {
        rows.isEmpty && wallets.isEmpty && categories.isEmpty && recurringRules.isEmpty
    }
    var currencies: Set<String> { Set(rows.map(\.money.currency.code)) }
    var hasChanges: Bool {
        rows.count > duplicateCount
            || !newWallets.isEmpty
            || !newCategories.isEmpty
            || categoryAssignmentCount > 0
            || newRecurringRules > 0
            || statementBalanceAccountName != nil
    }
}

/// A persistence-independent summary of an applied import.
struct ImportResult: Sendable, Equatable {
    var imported: Int
    var skippedDuplicates: Int
    var categorizedOperations: Int
    var createdWallets: Int
    var createdCategories: Int
    var createdRecurringRules: Int
    var reconciledAccountBalance: Bool
    var notImported: Int = 0
}

enum ImportResourceError: Error, LocalizedError, Equatable {
    case fileTooLarge(kind: String, maximumBytes: Int)
    case limitExceeded(String)
    case timedOut(String)

    var errorDescription: String? {
        switch self {
        case .fileTooLarge(let kind, let maximumBytes):
            let mebibytes = max(1, maximumBytes / 1_048_576)
            return "The \(kind) file is too large. The limit is \(mebibytes) MB."
        case .limitExceeded(let detail):
            return "The import is too large or complex. \(detail)"
        case .timedOut(let kind):
            return "Reading the \(kind) took too long and was stopped."
        }
    }
}

enum ImportFileReader {
    static func validateFile(at url: URL, maximumBytes: Int, kind: String) throws {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let number = attributes[.size] as? NSNumber else {
            throw CocoaError(.fileReadUnknown)
        }
        let size = number.int64Value
        guard size >= 0, size <= Int64(maximumBytes) else {
            throw ImportResourceError.fileTooLarge(kind: kind, maximumBytes: maximumBytes)
        }
    }

    static func readData(at url: URL, maximumBytes: Int, kind: String) throws -> Data {
        try validateFile(at: url, maximumBytes: maximumBytes, kind: kind)
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count <= maximumBytes else {
            throw ImportResourceError.fileTooLarge(kind: kind, maximumBytes: maximumBytes)
        }
        return data
    }
}

struct ImportDefaults: Sendable {
    var walletName: String = "Imported"
    var currency: Currency = .pln
    /// How to read 05/03/2026 when nothing in the file settles it; the device's own order.
    var dayFirstWhenAmbiguous: Bool = TransactionImporter.localeReadsDayFirst()

    init(
        walletName: String = "Imported",
        currency: Currency = .pln,
        dayFirstWhenAmbiguous: Bool = TransactionImporter.localeReadsDayFirst()
    ) {
        self.walletName = walletName
        self.currency = currency
        self.dayFirstWhenAmbiguous = dayFirstWhenAmbiguous
    }
}

enum TransactionImporter {

    struct Limits: Sendable {
        var maxFileBytes: Int
        var maxRows: Int
        var maxColumns: Int
        var maxCells: Int
        var maxPhysicalLineCharacters: Int
        var maxLogicalRowCharacters: Int
        var maxCellCharacters: Int

        static let `default` = Limits()

        init(
            maxFileBytes: Int = 32 * 1_048_576,
            maxRows: Int = 100_000,
            maxColumns: Int = 256,
            maxCells: Int = 2_000_000,
            maxPhysicalLineCharacters: Int = 1_048_576,
            maxLogicalRowCharacters: Int = 2 * 1_048_576,
            maxCellCharacters: Int = 256 * 1_024
        ) {
            self.maxFileBytes = maxFileBytes
            self.maxRows = maxRows
            self.maxColumns = maxColumns
            self.maxCells = maxCells
            self.maxPhysicalLineCharacters = maxPhysicalLineCharacters
            self.maxLogicalRowCharacters = maxLogicalRowCharacters
            self.maxCellCharacters = maxCellCharacters
        }
    }

    enum ImportError: Error, LocalizedError {
        case emptyFile
        case missingColumns([String])

        var errorDescription: String? {
            switch self {
            case .emptyFile:
                "This file is empty."
            case .missingColumns(let columns):
                (columns.count == 1
                    ? "Couldn't find a \(columns[0]) column."
                    : "Couldn't find the \(columns.joined(separator: " and ")) columns.")
                    + " The table's first row needs names such as Date and Amount (or Debit and Credit)."
            }
        }
    }

    struct ColumnMap: Sendable {
        var sourceId: String?
        var date: String?
        var type: String?
        var amount: String?
        var debit: String?
        var credit: String?
        var currency: String?
        var wallet: String?
        var destination: String?
        var category: String?
        var parentCategory: String?
        var subcategory: String?
        var comment: String?
        var merchant: String?
        var operationDescription: String?
        var needsReview: String?
        var createdAt: String?
        var receivedAmount: String?
        var receivedCurrency: String?

        var hasAmount: Bool { amount != nil || debit != nil || credit != nil }

        func value(for field: ColumnField) -> String? {
            switch field {
            case .sourceId: sourceId
            case .date: date
            case .type: type
            case .amount: amount
            case .debit: debit
            case .credit: credit
            case .currency: currency
            case .wallet: wallet
            case .destination: destination
            case .category: category
            case .parentCategory: parentCategory
            case .subcategory: subcategory
            case .comment: comment
            case .merchant: merchant
            case .operationDescription: operationDescription
            case .needsReview: needsReview
            case .createdAt: createdAt
            case .receivedAmount: receivedAmount
            case .receivedCurrency: receivedCurrency
            }
        }

        mutating func set(_ value: String, for field: ColumnField) {
            switch field {
            case .sourceId: sourceId = value
            case .date: date = value
            case .type: type = value
            case .amount: amount = value
            case .debit: debit = value
            case .credit: credit = value
            case .currency: currency = value
            case .wallet: wallet = value
            case .destination: destination = value
            case .category: category = value
            case .parentCategory: parentCategory = value
            case .subcategory: subcategory = value
            case .comment: comment = value
            case .merchant: merchant = value
            case .operationDescription: operationDescription = value
            case .needsReview: needsReview = value
            case .createdAt: createdAt = value
            case .receivedAmount: receivedAmount = value
            case .receivedCurrency: receivedCurrency = value
            }
        }
    }

    enum ColumnField: Sendable {
        case sourceId, date, type, amount, debit, credit, currency, wallet
        case destination, category, parentCategory, subcategory, comment, merchant
        case operationDescription, needsReview, createdAt, receivedAmount, receivedCurrency
    }

    private static let aliases: [
        (field: ColumnField, names: Set<String>)
    ] = [
        (.sourceId, [
            "rolynid", "transactionid", "operationid",
        ]),
        (.date, [
            "date", "transactiondate", "bookingdate", "valuedate", "postdate", "postingdate",
            "operationdate", "datetime", "starteddate", "completeddate", "posteddate", "dateposted",
            "дата", "датаоперации", "датаплатежа", "датапроводки", "data", "dataoperacji", "dataksiegowania",
        ]),
        (.type, [
            "type", "kind", "operationtype", "transactiontype",
            "тип", "типоперации", "rodzaj", "typ",
        ]),
        (.amount, [
            "amount", "sum", "value", "total", "transactionamount", "amountoperation",
            "сумма", "суммаоперации", "kwota", "kwotaoperacji",
        ]),
        (.debit, [
            "debit", "withdrawal", "withdrawals", "outflow", "expense", "paidout", "moneyout",
            "дебет", "расход", "списание", "obciazenie",
        ]),
        (.credit, [
            "credit", "deposit", "deposits", "inflow", "income", "paidin", "moneyin",
            "кредит", "доход", "поступление", "uznanie",
        ]),
        (.currency, [
            "currency", "curr", "ccy",
            "валюта", "waluta",
        ]),
        (.wallet, [
            "wallet", "account", "accountname", "accountnumber", "bankaccount", "card",
            "счет", "счёт", "кошелек", "кошелёк", "карта", "konto", "rachunek",
        ]),
        (.destination, [
            "destinationwallet", "destination", "destinationaccount", "toaccount",
            "targetaccount",
            "счетполучателя", "счётполучателя",
        ]),
        (.category, [
            "category", "subcategory",
            "категория", "kategoria",
        ]),
        (.parentCategory, [
            "parentcategory",
            "родительскаякатегория",
        ]),
        (.subcategory, [
            "subcategory",
            "подкатегория",
        ]),
        (.merchant, [
            "merchant", "merchantname",
            "магазин", "продавец",
        ]),
        (.comment, [
            "comment", "description", "details", "detail", "narrative", "note", "notes", "memo",
            "payee", "merchant", "title", "reference", "beneficiary", "counterparty",
            "комментарий", "описание", "назначениеплатежа", "получатель", "opis", "tytul", "odbiorca",
        ]),
        (.operationDescription, [
            "operationdescription", "bankoperationdescription",
        ]),
        (.needsReview, [
            "needsreview", "review", "requiresreview",
        ]),
        (.createdAt, [
            "createdat", "created", "timestamp",
        ]),
        (.receivedAmount, ["receivedamount"]),
        (.receivedCurrency, ["receivedcurrency"]),
    ]

    static func parse(
        csv text: String,
        defaults: ImportDefaults = ImportDefaults(),
        limits: Limits = .default
    ) throws -> ImportPlan {
        guard text.utf8.count <= limits.maxFileBytes else {
            throw ImportResourceError.fileTooLarge(
                kind: "CSV", maximumBytes: limits.maxFileBytes
            )
        }
        let delimiter = detectCSVDelimiter(in: text)
        try validateCSV(text, delimiter: delimiter, limits: limits)
        return try parse(
            tableRows: CSVParser.rows(from: text, delimiter: delimiter),
            defaults: defaults,
            limits: limits
        )
    }

    static func parse(
        tableRows: [[String]],
        defaults: ImportDefaults = ImportDefaults(),
        limits: Limits = .default
    ) throws -> ImportPlan {
        try validate(tableRows: tableRows, limits: limits)
        guard let headerIndex = tableRows.firstIndex(where: { candidate in
            let candidateMap = columnMap(for: candidate)
            return candidateMap.date != nil && candidateMap.hasAmount
        }), headerIndex + 1 < tableRows.count else {
            if tableRows.isEmpty { throw ImportError.emptyFile }
            let map = columnMap(for: tableRows.flatMap { $0 })
            var missing: [String] = []
            if map.date == nil { missing.append("Date") }
            if !map.hasAmount { missing.append("Amount") }
            throw ImportError.missingColumns(missing)
        }

        let header = tableRows[headerIndex]
        let keys = header.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        var dictionaries = tableRows.dropFirst(headerIndex + 1).map { row in
            var dictionary: [String: String] = [:]
            for (index, key) in keys.enumerated() where !key.isEmpty {
                dictionary[key] = index < row.count
                    ? row[index].trimmingCharacters(in: .whitespacesAndNewlines)
                    : ""
            }
            return dictionary
        }

        let map = columnMap(for: keys)
        var missing: [String] = []
        if map.date == nil { missing.append("Date") }
        if !map.hasAmount { missing.append("Amount") }
        guard missing.isEmpty else { throw ImportError.missingColumns(missing) }

        let dayFirst = slashDatesReadDayFirst(
            dictionaries.map { value($0, map.date) },
            fallback: defaults.dayFirstWhenAmbiguous
        )
        // A trailing payment with a bad date must remain visible as a problem.
        // Ignore only footer lines with no date and no payment amount.
        if let lastDataIndex = dictionaries.lastIndex(where: { dictionary in
            parseDate(value(dictionary, map.date), dayFirst: dayFirst) != nil
                || (!value(dictionary, map.date).isEmpty && [map.amount, map.debit, map.credit].contains { column in
                    !value(dictionary, column).isEmpty
                })
                || parseDecimal(value(dictionary, map.amount)) != nil
                || parseDecimal(value(dictionary, map.debit)) != nil
                || parseDecimal(value(dictionary, map.credit)) != nil
        }) {
            dictionaries = Array(dictionaries[...lastDataIndex])
        }
        let trustsTypeColumn = typeColumnIsTrusted(dictionaries.map { value($0, map.type) })

        var effectiveDefaults = defaults
        if map.currency == nil,
           let statementCurrency = metadataValue(
                named: ["currency"],
                before: headerIndex,
                in: tableRows
           ) {
            effectiveDefaults.currency = CurrencyCatalog.currency(code: statementCurrency)
        }

        var rows: [ImportedRow] = []
        var problems: [(line: Int, reason: String)] = []

        for (offset, dictionary) in dictionaries.enumerated() {
            let line = headerIndex + offset + 2
            do {
                var row = try makeRow(
                    from: dictionary, map: map, defaults: effectiveDefaults,
                    dayFirst: dayFirst, trustsTypeColumn: trustsTypeColumn
                )
                row.line = line
                rows.append(row)
            } catch {
                problems.append((line, (error as? LocalizedError)?.errorDescription ?? "Skipped"))
            }
        }
        distinguishRepeatedRows(&rows)

        let wallets = orderedUnique(rows.flatMap { [$0.walletName, $0.destinationWalletName].compactMap { $0 } })
        let categories = orderedUnique(rows.flatMap {
            $0.suggestedCategoryParentName == nil ? [$0.categoryParentName, $0.categoryName].compactMap { $0 } : []
        })
        let statementBalances = statementBalances(
            in: tableRows,
            currency: effectiveDefaults.currency,
            rows: rows
        )

        return ImportPlan(
            rows: rows,
            newWallets: wallets,
            newCategories: categories,
            duplicateCount: 0,
            problems: problems,
            statementBalances: statementBalances
        )
    }

    private static func validateCSV(
        _ text: String, delimiter: Character, limits: Limits
    ) throws {
        guard text.utf8.count <= limits.maxFileBytes else {
            throw ImportResourceError.fileTooLarge(
                kind: "CSV", maximumBytes: limits.maxFileBytes
            )
        }

        var insideQuotes = false
        var previousWasQuote = false
        var rowCount = 1
        var columnCount = 1
        var totalCells = 0
        var lineCharacters = 0
        var rowCharacters = 0
        var cellCharacters = 0
        var previousCharacterWasCarriageReturn = false

        func checkLengths() throws {
            guard lineCharacters <= limits.maxPhysicalLineCharacters else {
                throw ImportResourceError.limitExceeded("A CSV line is too long.")
            }
            guard rowCharacters <= limits.maxLogicalRowCharacters else {
                throw ImportResourceError.limitExceeded("A CSV row is too long.")
            }
            guard cellCharacters <= limits.maxCellCharacters else {
                throw ImportResourceError.limitExceeded("A CSV cell is too long.")
            }
        }

        for character in text {
            let isSecondHalfOfCRLF = character == "\n" && previousCharacterWasCarriageReturn
            previousCharacterWasCarriageReturn = character == "\r"
            if isSecondHalfOfCRLF { continue }

            if character == "\"" {
                if insideQuotes, previousWasQuote {
                    previousWasQuote = false
                } else if insideQuotes {
                    previousWasQuote = true
                } else {
                    insideQuotes = true
                }
            } else {
                if insideQuotes, previousWasQuote {
                    insideQuotes = false
                    previousWasQuote = false
                }
                if !insideQuotes, character == delimiter {
                    totalCells += 1
                    columnCount += 1
                    cellCharacters = 0
                    guard columnCount <= limits.maxColumns,
                          totalCells <= limits.maxCells else {
                        throw ImportResourceError.limitExceeded("The CSV has too many cells.")
                    }
                } else if !insideQuotes, character.isNewline {
                    totalCells += 1
                    guard totalCells <= limits.maxCells else {
                        throw ImportResourceError.limitExceeded("The CSV has too many cells.")
                    }
                    rowCount += 1
                    guard rowCount <= limits.maxRows else {
                        throw ImportResourceError.limitExceeded("The CSV has too many rows.")
                    }
                    columnCount = 1
                    rowCharacters = 0
                    cellCharacters = 0
                    lineCharacters = 0
                    continue
                } else {
                    cellCharacters += 1
                }
            }

            rowCharacters += 1
            if character.isNewline {
                lineCharacters = 0
            } else {
                lineCharacters += 1
            }
            try checkLengths()
        }
        totalCells += 1
        guard totalCells <= limits.maxCells else {
            throw ImportResourceError.limitExceeded("The CSV has too many cells.")
        }
    }

    private static func detectCSVDelimiter(in text: String) -> Character {
        var best: (delimiter: Character, count: Int)?
        var counts: [Character: Int] = [:]
        var insideQuotes = false
        var previousWasQuote = false
        var logicalRows = 0
        var previousWasCarriageReturn = false

        func considerRow() {
            for delimiter in CSVParser.knownDelimiters {
                let count = counts[delimiter] ?? 0
                if count > (best?.count ?? 0) {
                    best = (delimiter, count)
                }
            }
            counts = [:]
            logicalRows += 1
        }

        for character in text {
            guard logicalRows < 64 else { break }
            let secondHalfOfCRLF = character == "\n" && previousWasCarriageReturn
            previousWasCarriageReturn = character == "\r"
            if secondHalfOfCRLF { continue }

            if character == "\"" {
                if insideQuotes, previousWasQuote {
                    previousWasQuote = false
                } else if insideQuotes {
                    previousWasQuote = true
                } else {
                    insideQuotes = true
                }
                continue
            }
            if insideQuotes, previousWasQuote {
                insideQuotes = false
                previousWasQuote = false
            }
            if !insideQuotes, CSVParser.knownDelimiters.contains(character) {
                counts[character, default: 0] += 1
            } else if !insideQuotes, character.isNewline {
                considerRow()
            }
        }
        if !counts.isEmpty { considerRow() }
        return best?.delimiter ?? ","
    }

    private static func validate(tableRows: [[String]], limits: Limits) throws {
        guard tableRows.count <= limits.maxRows else {
            throw ImportResourceError.limitExceeded("The table has too many rows.")
        }
        var cells = 0
        for row in tableRows {
            guard row.count <= limits.maxColumns else {
                throw ImportResourceError.limitExceeded("A table row has too many columns.")
            }
            cells = Money.saturatedAdd(cells, row.count)
            guard cells <= limits.maxCells else {
                throw ImportResourceError.limitExceeded("The table has too many cells.")
            }
            var rowCharacters = 0
            for value in row {
                guard value.count <= limits.maxCellCharacters else {
                    throw ImportResourceError.limitExceeded("A table cell is too long.")
                }
                rowCharacters = Money.saturatedAdd(rowCharacters, value.count)
            }
            guard rowCharacters <= limits.maxLogicalRowCharacters else {
                throw ImportResourceError.limitExceeded("A table row is too long.")
            }
        }
    }

    private enum RowError: Error, LocalizedError {
        case badDate(String)
        case badAmount(String)
        case badType(String)
        case badCurrency(String)
        case noWallet
        case noDestination

        var errorDescription: String? {
            switch self {
            case .badDate(let value): value.isEmpty ? "No date" : "Unrecognized date “\(value)”"
            case .badAmount(let value): value.isEmpty ? "No amount" : "Unrecognized amount “\(value)”"
            case .badType(let value): "Unknown type “\(value)”"
            case .badCurrency(let value): "Unrecognized currency “\(value)”"
            case .noWallet: "No account"
            case .noDestination: "Transfer without a destination account"
            }
        }
    }

    static func columnMap(for keys: [String]) -> ColumnMap {
        var map = ColumnMap()
        let normalized = keys.map { (key: $0, token: normalizeHeader($0)) }
        for (field, names) in aliases where map.value(for: field) == nil {
            let normalizedNames = Set(names.map(normalizeHeader))
            if let match = normalized.first(where: { normalizedNames.contains($0.token) }) {
                map.set(match.key, for: field)
            }
        }
        return map
    }

    static func normalizeHeader(_ value: String) -> String {
        value
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .filter { $0.isLetter || $0.isNumber }
    }

    private static func makeRow(
        from dictionary: [String: String],
        map: ColumnMap,
        defaults: ImportDefaults,
        dayFirst: Bool? = nil,
        trustsTypeColumn: Bool = true
    ) throws -> ImportedRow {
        let rawDate = value(dictionary, map.date)
        guard let date = parseDate(rawDate, dayFirst: dayFirst) else { throw RowError.badDate(rawDate) }

        let wallet: String
        if map.wallet == nil {
            wallet = defaults.walletName
        } else {
            wallet = unguarded(value(dictionary, map.wallet))
            guard !wallet.isEmpty else { throw RowError.noWallet }
        }

        // The exponent has to come from the table, not from a guess: a ¥1 234
        // row read as two-decimal money lands in the ledger as ¥12,34.
        let currency: Currency
        if let rawCurrency = nonEmpty(value(dictionary, map.currency)) {
            guard let code = currencyCode(for: rawCurrency) else { throw RowError.badCurrency(rawCurrency) }
            currency = CurrencyCatalog.currency(code: code)
        } else {
            currency = defaults.currency
        }

        let rawAmount = amountText(dictionary, map: map)
        guard let amount = parseAmount(dictionary, map: map, currency: currency),
              let magnitude = Money(validating: abs(amount), currency: currency) else {
            throw RowError.badAmount(rawAmount)
        }

        let destination = nonEmpty(unguarded(value(dictionary, map.destination)))
        let rawType = value(dictionary, map.type).lowercased()
        // A bank's own type column (Card payment, SALE…) says nothing Rolyn can use; the sign decides.
        let kind = try parseKind(
            trustsTypeColumn ? normalizeHeader(rawType) : "", amount: amount, hasDestination: destination != nil
        )
        let money = kind == .adjustment && amount < 0 ? magnitude.negated : magnitude

        let received = receivedMoney(dictionary, map: map, kind: kind)

        let parentColumn = map.parentCategory.flatMap { nonEmpty(unguarded(value(dictionary, $0))) }
            .flatMap { $0.hasPrefix("Missing ") ? nil : $0 }
        let subcategoryColumn = map.parentCategory == nil
            ? nil : map.subcategory.flatMap { nonEmpty(unguarded(value(dictionary, $0))) }
        let sourceCategory = parentColumn.map { subcategoryColumn ?? $0 }
            ?? nonEmpty(unguarded(value(dictionary, map.category)))
        let categoryParent = subcategoryColumn == nil ? nil : parentColumn
        let comment = unguarded(value(dictionary, map.comment))
        let merchantName = map.merchant != nil && map.merchant != map.comment
            ? nonEmpty(unguarded(value(dictionary, map.merchant))) : nil
        let operationDescription = value(dictionary, map.operationDescription)
        let merchantSuggestion = sourceCategory == nil
            ? MerchantCategorizer.suggestion(
                for: comment,
                operationDescription: operationDescription,
                kind: kind
            )
            : nil
        let category = sourceCategory ?? merchantSuggestion?.merchantName
        let sourceId = UUID(uuidString: value(dictionary, map.sourceId))
        let needsReview = parseBoolean(value(dictionary, map.needsReview)) ?? false
        let createdAt = value(dictionary, map.createdAt)

        return ImportedRow(
            sourceId: sourceId,
            date: date,
            kind: kind,
            money: money,
            walletName: wallet,
            destinationWalletName: destination,
            categoryName: category,
            suggestedCategoryParentName: merchantSuggestion?.parentName,
            categoryParentName: categoryParent,
            comment: comment,
            merchantName: merchantName,
            needsReview: needsReview,
            importKey: makeImportKey(
                date: rawDate, type: rawType, amount: rawAmount,
                wallet: map.wallet == nil ? "" : wallet,
                category: sourceCategory ?? "", comment: comment, createdAt: createdAt
            ),
            deduplicationIgnoresWallet: map.wallet == nil,
            received: received
        )
    }

    private static func receivedMoney(
        _ dictionary: [String: String], map: ColumnMap, kind: TransactionKind
    ) -> Money? {
        guard case .transfer = kind,
              let code = currencyCode(for: value(dictionary, map.receivedCurrency)),
              let amount = Decimal(
                string: value(dictionary, map.receivedAmount), locale: Locale(identifier: "en_US_POSIX")
              ) else { return nil }
        return Money(validating: abs(amount), currency: CurrencyCatalog.currency(code: code))
    }

    private static func parseKind(
        _ raw: String, amount: Decimal, hasDestination: Bool
    ) throws -> TransactionKind {
        switch raw {
        case "expense", "withdrawal", "debit", "payment", "out", "расход", "списание", "дебет", "wydatek", "obciazenie":
            return .expense
        case "income", "deposit", "credit", "in", "доход", "поступление", "кредит", "przychod", "uznanie":
            return .income
        case "transfer", "перевод", "przelew":
            guard hasDestination else { throw RowError.noDestination }
            return .transfer(toAccountId: UUID())
        case "balanceadjustment":
            return .adjustment
        case "adjustment", "correction", "balance", "корректировка", "korekta", "":
            if hasDestination { return .transfer(toAccountId: UUID()) }
            return amount < 0 ? .expense : .income
        default:
            if hasDestination { return .transfer(toAccountId: UUID()) }
            throw RowError.badType(raw)
        }
    }

    private static func value(_ dictionary: [String: String], _ column: String?) -> String {
        guard let column else { return "" }
        return dictionary[column] ?? ""
    }

    private static func parseAmount(
        _ dictionary: [String: String], map: ColumnMap, currency: Currency
    ) -> Decimal? {
        if let single = map.amount,
           let amount = parseDecimal(value(dictionary, single), currency: currency) {
            return amount
        }
        if let credit = map.credit.flatMap({
            parseDecimal(value(dictionary, $0), currency: currency)
        }), credit != 0 {
            return abs(credit)
        }
        if let debit = map.debit.flatMap({
            parseDecimal(value(dictionary, $0), currency: currency)
        }), debit != 0 {
            return -abs(debit)
        }
        return nil
    }

    private static func amountText(_ dictionary: [String: String], map: ColumnMap) -> String {
        for column in [map.amount, map.credit, map.debit] {
            let raw = value(dictionary, column)
            if !raw.isEmpty { return raw }
        }
        return ""
    }

    private static func makeImportKey(
        date: String, type: String, amount: String,
        wallet: String, category: String, comment: String, createdAt: String
    ) -> String {
        [date, type, amount, wallet, category, comment, createdAt]
            .joined(separator: "|")
    }

    static func normalizedImportKey(_ key: String, ignoringWallet: Bool) -> String {
        guard ignoringWallet else { return key }
        var components = key.components(separatedBy: "|")
        guard components.count >= 7 else { return key }
        components[3] = ""
        return components.joined(separator: "|")
    }

    static func parseDate(_ value: String) -> Date? {
        parseDate(value, dayFirst: nil)
    }

    /// `dayFirst` settles 05/03/2026: nil leaves it unread rather than guess a month.
    static func parseDate(_ value: String, dayFirst: Bool?) -> Date? {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        if let parts = numericDateParts(trimmed) {
            let firstIsDay: Bool
            if parts.first > 12 {
                firstIsDay = true
            } else if parts.second > 12 {
                firstIsDay = false
            } else if let dayFirst {
                firstIsDay = dayFirst
            } else {
                return nil
            }
            let formatters = numericDateFormatters[NumericDateOrder(
                separator: parts.separator, dayFirst: firstIsDay
            )] ?? []
            return formatters.lazy.compactMap { $0.date(from: trimmed) }.first
        }
        for formatter in dateFormatters {
            if let date = formatter.date(from: trimmed) { return date }
        }
        return isoFractional.date(from: trimmed) ?? iso.date(from: trimmed)
    }

    /// What the file's own unambiguous dates say about the ambiguous ones: 25/03 means day first,
    /// 03/25 month first. Nothing either way falls back to the device; both ways stays unread.
    static func slashDatesReadDayFirst(_ values: [String], fallback: Bool) -> Bool? {
        var dayFirstEvidence = false
        var monthFirstEvidence = false
        for value in values {
            guard let parts = numericDateParts(value.trimmingCharacters(in: .whitespaces)) else { continue }
            if parts.first > 12, parts.second <= 12 { dayFirstEvidence = true }
            if parts.second > 12, parts.first <= 12 { monthFirstEvidence = true }
        }
        switch (dayFirstEvidence, monthFirstEvidence) {
        case (true, false): return true
        case (false, true): return false
        case (true, true): return nil
        case (false, false): return fallback
        }
    }

    static func localeReadsDayFirst(_ locale: Locale = .current) -> Bool {
        let format = DateFormatter.dateFormat(fromTemplate: "MMdd", options: 0, locale: locale) ?? "dd/MM"
        guard let day = format.firstIndex(of: "d"), let month = format.firstIndex(of: "M") else { return true }
        return day < month
    }

    private static let knownTypes: Set<String> = [
        "expense", "withdrawal", "debit", "payment", "out",
        "income", "deposit", "credit", "in",
        "transfer", "adjustment", "balanceadjustment", "correction", "balance",
        "расход", "списание", "дебет", "доход", "поступление", "кредит", "перевод", "корректировка",
        "wydatek", "obciazenie", "przychod", "uznanie", "przelew", "korekta",
    ]

    static func typeColumnIsTrusted(_ values: [String]) -> Bool {
        let filled = values
            .map(normalizeHeader)
            .filter { !$0.isEmpty }
        guard !filled.isEmpty else { return true }
        return filled.count(where: knownTypes.contains) * 2 >= filled.count
    }

    /// Two identical rows in one file are two real payments (two coffees on the same day),
    /// so each repeat gets its own key instead of being taken for a duplicate of the first.
    static func distinguishRepeatedRows(_ rows: inout [ImportedRow]) {
        var seen: [String: Int] = [:]
        for index in rows.indices where rows[index].sourceId == nil {
            let key = rows[index].importKey
            let occurrence = seen[key, default: 0] + 1
            seen[key] = occurrence
            if occurrence > 1 { rows[index].importKey = key + "|#\(occurrence)" }
        }
    }

    private static let currencySymbols: [String: String] = [
        "€": "EUR", "$": "USD", "us$": "USD", "£": "GBP", "zł": "PLN", "zl": "PLN",
        "₴": "UAH", "₽": "RUB", "₸": "KZT", "₹": "INR", "¥": "JPY", "₺": "TRY", "₩": "KRW",
    ]

    static func currencyCode(for raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        if trimmed.count == 3, trimmed.allSatisfy({ $0.isASCII && $0.isLetter }) {
            return trimmed.uppercased()
        }
        return currencySymbols[trimmed.lowercased()]
    }

    /// Rolyn's export puts ' before text starting with = + - @ so spreadsheets keep it as text.
    private static func unguarded(_ value: String) -> String {
        guard value.hasPrefix("'"),
              let next = value.dropFirst().first(where: { !$0.isWhitespace }),
              "=+-@".contains(next) else { return value }
        return String(value.dropFirst())
    }

    /// Sign-aware decimal for one spreadsheet cell. The `.`/`,` disambiguation
    /// lives in `MoneyStringParser.signedDecimal(from:)` — note it is the
    /// *ungated* rule (a lone separator is always the decimal point), distinct
    /// from the receipt parser's magnitude rule.
    static func parseDecimal(_ value: String) -> Decimal? {
        MoneyStringParser.signedDecimal(from: value)
    }

    private static func parseDecimal(_ value: String, currency: Currency) -> Decimal? {
        MoneyStringParser.signedDecimal(
            from: value,
            minorUnitExponent: currency.minorUnitExponent
        )
    }

    private static func numericDateParts(_ value: String) -> (first: Int, second: Int, separator: Character)? {
        let datePart = value.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? value
        for separator: Character in ["/", "-"] {
            let fields = datePart.split(separator: separator, omittingEmptySubsequences: false)
            guard fields.count == 3,
                  (1...2).contains(fields[0].count), (1...2).contains(fields[1].count),
                  let first = Int(fields[0]), let second = Int(fields[1]),
                  fields[2].count == 4, Int(fields[2]) != nil else { continue }
            return (first, second, separator)
        }
        return nil
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func parseBoolean(_ value: String) -> Bool? {
        switch value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "true", "yes", "1", "y": true
        case "false", "no", "0", "n", "": false
        default: nil
        }
    }

    private static func orderedUnique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0.lowercased()).inserted }
    }

    private static func metadataValue(
        named names: Set<String>,
        before headerIndex: Int,
        in rows: [[String]]
    ) -> String? {
        guard headerIndex > 0 else { return nil }
        for index in 0..<headerIndex {
            guard rows[index].contains(where: { names.contains(normalizeHeader($0)) }) else {
                continue
            }
            for following in rows[(index + 1)..<headerIndex] {
                if let value = following.lazy
                    .map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) })
                    .first(where: { !$0.isEmpty }) {
                    return value
                }
            }
        }
        return nil
    }

    private static func statementBalances(
        in tableRows: [[String]],
        currency: Currency,
        rows: [ImportedRow]
    ) -> ImportedStatementBalances? {
        guard let opening = metadataAmount(
            named: ["openingbalance", "initialbalance"],
            in: tableRows,
            currency: currency
        ), let closing = metadataAmount(
            named: ["closingbalance", "finalbalance"],
            in: tableRows,
            currency: currency
        ) else { return nil }

        guard let openingMoney = Money(validating: opening, currency: currency),
              let closingMoney = Money(validating: closing, currency: currency) else {
            return nil
        }
        let balances = ImportedStatementBalances(opening: openingMoney, closing: closingMoney)
        return balances.matches(rows: rows) ? balances : nil
    }

    private static func metadataAmount(
        named names: Set<String>, in rows: [[String]], currency: Currency
    ) -> Decimal? {
        for (rowIndex, row) in rows.enumerated() {
            guard let labelIndex = row.firstIndex(where: { names.contains(normalizeHeader($0)) }) else {
                continue
            }

            for rawValue in row.dropFirst(labelIndex + 1) {
                if let amount = parseDecimal(rawValue, currency: currency) { return amount }
            }

            if rowIndex + 1 < rows.count {
                for rawValue in rows[rowIndex + 1] {
                    if let amount = parseDecimal(rawValue, currency: currency) { return amount }
                }
            }
        }
        return nil
    }

    private struct NumericDateOrder: Hashable {
        var separator: Character
        var dayFirst: Bool
    }

    private static func formatter(_ pattern: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = pattern
        return formatter
    }

    private static let numericDateFormatters: [NumericDateOrder: [DateFormatter]] = {
        var result: [NumericDateOrder: [DateFormatter]] = [:]
        for separator: Character in ["/", "-"] {
            for dayFirst in [true, false] {
                let date = dayFirst ? "dd\(separator)MM\(separator)yyyy" : "MM\(separator)dd\(separator)yyyy"
                result[NumericDateOrder(separator: separator, dayFirst: dayFirst)] = [
                    "\(date) HH:mm:ss", "\(date) HH:mm", date,
                ].map(formatter)
            }
        }
        return result
    }()

    private static let dateFormatters: [DateFormatter] = [
        "yyyy-MM-dd HH:mm:ss",
        "yyyy-MM-dd HH:mm",
        "yyyy-MM-dd",
        "yyyy-MM-dd'T'HH:mm:ss",
        "yyyy-MM-dd'T'HH:mm",
        "dd.MM.yyyy HH:mm:ss",
        "dd.MM.yyyy HH:mm",
        "dd.MM.yyyy",
        "yyyy/MM/dd HH:mm:ss",
        "yyyy/MM/dd",
        "yyyy.MM.dd",
        "d MMM yyyy",
        "d MMMM yyyy",
        "MMM d, yyyy",
        "MMMM d, yyyy",
    ].map(formatter)

    private static let iso: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    private static let isoFractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
}

// MARK: - XLSX

enum XLSXTransactionImporter {
    struct Limits: Sendable {
        var maxFileBytes: Int
        var maxEntryCount: Int
        var maxEntryUncompressedBytes: Int
        var maxTotalUncompressedBytes: Int
        var maxCompressionRatio: Int
        var maxWorksheetRows: Int
        var maxWorksheetColumns: Int
        var maxWorksheetCells: Int
        var maxSharedStrings: Int
        var maxStringCharacters: Int
        var maxTotalStringCharacters: Int

        static let `default` = Limits()

        init(
            maxFileBytes: Int = 32 * 1_048_576,
            maxEntryCount: Int = 512,
            maxEntryUncompressedBytes: Int = 64 * 1_048_576,
            maxTotalUncompressedBytes: Int = 128 * 1_048_576,
            maxCompressionRatio: Int = 250,
            maxWorksheetRows: Int = 100_000,
            maxWorksheetColumns: Int = 256,
            maxWorksheetCells: Int = 2_000_000,
            maxSharedStrings: Int = 500_000,
            maxStringCharacters: Int = 256 * 1_024,
            maxTotalStringCharacters: Int = 64 * 1_048_576
        ) {
            self.maxFileBytes = maxFileBytes
            self.maxEntryCount = maxEntryCount
            self.maxEntryUncompressedBytes = maxEntryUncompressedBytes
            self.maxTotalUncompressedBytes = maxTotalUncompressedBytes
            self.maxCompressionRatio = maxCompressionRatio
            self.maxWorksheetRows = maxWorksheetRows
            self.maxWorksheetColumns = maxWorksheetColumns
            self.maxWorksheetCells = maxWorksheetCells
            self.maxSharedStrings = maxSharedStrings
            self.maxStringCharacters = maxStringCharacters
            self.maxTotalStringCharacters = maxTotalStringCharacters
        }
    }

    enum XLSXError: Error, LocalizedError {
        case invalidArchive
        case noWorksheet
        case unreadableWorksheet
        case unsupportedCompression

        var errorDescription: String? {
            switch self {
            case .invalidArchive:
                "This XLSX file is damaged or isn't a valid Excel workbook."
            case .noWorksheet:
                "The XLSX file has no worksheet to import."
            case .unreadableWorksheet:
                "The first worksheet couldn't be read."
            case .unsupportedCompression:
                "This XLSX file uses an unsupported compression method."
            }
        }
    }

    static func parse(
        at url: URL,
        defaults: ImportDefaults = ImportDefaults(),
        limits: Limits = .default
    ) throws -> ImportPlan {
        try parse(
            data: ImportFileReader.readData(at: url, maximumBytes: limits.maxFileBytes, kind: "XLSX"),
            defaults: defaults,
            limits: limits
        )
    }

    static func parse(
        data: Data,
        defaults: ImportDefaults = ImportDefaults(),
        limits: Limits = .default
    ) throws -> ImportPlan {
        guard data.count <= limits.maxFileBytes else {
            throw ImportResourceError.fileTooLarge(kind: "XLSX", maximumBytes: limits.maxFileBytes)
        }
        let archive = try XLSXArchive(
            data: data,
            limits: limits
        )
        let worksheetNames = archive.entryNames
            .filter { $0.hasPrefix("xl/worksheets/") && $0.hasSuffix(".xml") }
            .sorted(by: naturalSheetOrder)
        guard !worksheetNames.isEmpty else { throw XLSXError.noWorksheet }

        let sharedStrings: [String]
        if archive.entryNames.contains("xl/sharedStrings.xml") {
            sharedStrings = try SharedStringsXML.parse(
                data: archive.data(for: "xl/sharedStrings.xml"),
                limits: limits
            )
        } else {
            sharedStrings = []
        }

        let dateStyleIndexes: Set<Int>
        if archive.entryNames.contains("xl/styles.xml") {
            dateStyleIndexes = try DateStylesXML.parse(data: archive.data(for: "xl/styles.xml"))
        } else {
            dateStyleIndexes = []
        }

        let uses1904DateSystem: Bool
        if archive.entryNames.contains("xl/workbook.xml") {
            uses1904DateSystem = try WorkbookPropertiesXML.parse(
                data: archive.data(for: "xl/workbook.xml")
            )
        } else {
            uses1904DateSystem = false
        }

        let tableLimits = TransactionImporter.Limits(
            maxFileBytes: limits.maxTotalUncompressedBytes,
            maxRows: limits.maxWorksheetRows,
            maxColumns: limits.maxWorksheetColumns,
            maxCells: limits.maxWorksheetCells,
            maxPhysicalLineCharacters: limits.maxStringCharacters,
            maxLogicalRowCharacters: limits.maxStringCharacters,
            maxCellCharacters: limits.maxStringCharacters
        )
        var plans: [ImportPlan] = []
        var totalRows = 0
        var totalCells = 0
        var missingColumnsError: Error?
        for worksheetName in worksheetNames {
            let tableRows = try WorksheetXML.parse(
                data: archive.data(for: worksheetName), sharedStrings: sharedStrings,
                dateStyleIndexes: dateStyleIndexes, uses1904DateSystem: uses1904DateSystem,
                limits: limits
            )
            totalRows += tableRows.count
            totalCells += tableRows.reduce(0) { $0 + $1.count }
            guard totalRows <= limits.maxWorksheetRows, totalCells <= limits.maxWorksheetCells else {
                throw ImportResourceError.limitExceeded("The XLSX worksheets contain too many rows or cells in total.")
            }
            do {
                var plan = try TransactionImporter.parse(tableRows: tableRows, defaults: defaults, limits: tableLimits)
                if worksheetNames.count > 1 {
                    for index in plan.rows.indices where plan.rows[index].sourceId == nil {
                        plan.rows[index].importKey = "xlsx:\(worksheetName):" + plan.rows[index].importKey
                    }
                    plan.problems = plan.problems.map { ($0.line, "\(worksheetName): \($0.reason)") }
                }
                plans.append(plan)
            } catch let error as TransactionImporter.ImportError {
                // Cover pages and empty sheets often precede bank data.
                if case .missingColumns = error { missingColumnsError = error }
            }
        }
        guard var combined = plans.first else {
            throw missingColumnsError ?? TransactionImporter.ImportError.emptyFile
        }
        guard plans.count > 1 else { return combined }
        combined.rows = plans.flatMap(\.rows)
        combined.problems = plans.flatMap(\.problems)
        combined.newWallets = Array(Set(plans.flatMap(\.newWallets))).sorted()
        combined.newCategories = Array(Set(plans.flatMap(\.newCategories))).sorted()
        // A balance belongs to one statement, not the union of several sheets.
        combined.statementBalances = nil
        return combined
    }

    private static func naturalSheetOrder(_ lhs: String, _ rhs: String) -> Bool {
        func number(in name: String) -> Int {
            let digits = name.split(separator: "/").last?
                .filter(\.isNumber) ?? ""
            return Int(digits) ?? .max
        }
        return number(in: lhs) < number(in: rhs)
    }
}

private struct XLSXArchive {
    private struct Entry {
        var method: Int
        var compressedSize: Int
        var uncompressedSize: Int
        var localHeaderOffset: Int
    }

    private let bytes: Data
    private let entries: [String: Entry]
    var entryNames: Set<String> { Set(entries.keys) }

    init(data: Data, limits: XLSXTransactionImporter.Limits) throws {
        bytes = data
        guard data.count >= 22 else { throw XLSXTransactionImporter.XLSXError.invalidArchive }

        let searchStart = data.count - 22
        let searchEnd = max(0, data.count - 65_557)
        guard let endRecord = stride(from: searchStart, through: searchEnd, by: -1)
            .first(where: { data.littleEndianUInt32(at: $0) == 0x0605_4B50 }) else {
            throw XLSXTransactionImporter.XLSXError.invalidArchive
        }

        let entryCount = data.littleEndianUInt16(at: endRecord + 10)
        var cursor = data.littleEndianUInt32(at: endRecord + 16)
        guard entryCount >= 0, entryCount <= limits.maxEntryCount,
              cursor >= 0, cursor < data.count else {
            if entryCount > limits.maxEntryCount {
                throw ImportResourceError.limitExceeded("The XLSX archive has too many entries.")
            }
            throw XLSXTransactionImporter.XLSXError.invalidArchive
        }
        var parsed: [String: Entry] = [:]
        var totalUncompressedBytes = 0

        for _ in 0..<entryCount {
            guard data.littleEndianUInt32(at: cursor) == 0x0201_4B50 else {
                throw XLSXTransactionImporter.XLSXError.invalidArchive
            }
            let method = data.littleEndianUInt16(at: cursor + 10)
            let compressedSize = data.littleEndianUInt32(at: cursor + 20)
            let uncompressedSize = data.littleEndianUInt32(at: cursor + 24)
            let nameLength = data.littleEndianUInt16(at: cursor + 28)
            let extraLength = data.littleEndianUInt16(at: cursor + 30)
            let commentLength = data.littleEndianUInt16(at: cursor + 32)
            let localOffset = data.littleEndianUInt32(at: cursor + 42)
            guard method >= 0, compressedSize >= 0, uncompressedSize >= 0,
                  nameLength >= 0, extraLength >= 0, commentLength >= 0,
                  localOffset >= 0 else {
                throw XLSXTransactionImporter.XLSXError.invalidArchive
            }
            let nameStart = cursor + 46
            let nameEnd = nameStart + nameLength
            guard nameLength <= 1_024, nameEnd <= data.count,
                  let name = String(data: data[nameStart..<nameEnd], encoding: .utf8) else {
                throw XLSXTransactionImporter.XLSXError.invalidArchive
            }
            guard parsed[name] == nil else {
                throw XLSXTransactionImporter.XLSXError.invalidArchive
            }
            guard uncompressedSize <= limits.maxEntryUncompressedBytes else {
                throw ImportResourceError.limitExceeded(
                    "An XLSX entry exceeds the uncompressed-size limit."
                )
            }
            let (ratioBytes, ratioOverflow) = compressedSize.multipliedReportingOverflow(
                by: limits.maxCompressionRatio
            )
            let ratioIsSafe = compressedSize == 0
                ? uncompressedSize == 0
                : ratioOverflow || uncompressedSize <= ratioBytes
            guard limits.maxCompressionRatio > 0, ratioIsSafe else {
                throw ImportResourceError.limitExceeded(
                    "The XLSX compression ratio is unsafe."
                )
            }
            let (newTotal, overflow) = totalUncompressedBytes.addingReportingOverflow(uncompressedSize)
            guard !overflow, newTotal <= limits.maxTotalUncompressedBytes else {
                throw ImportResourceError.limitExceeded(
                    "The XLSX archive expands beyond the allowed total size."
                )
            }
            totalUncompressedBytes = newTotal
            parsed[name] = Entry(
                method: method,
                compressedSize: compressedSize,
                uncompressedSize: uncompressedSize,
                localHeaderOffset: localOffset
            )
            cursor = nameEnd + extraLength + commentLength
        }
        entries = parsed
    }

    func data(for name: String) throws -> Data {
        guard let entry = entries[name] else {
            throw XLSXTransactionImporter.XLSXError.invalidArchive
        }
        let local = entry.localHeaderOffset
        guard bytes.littleEndianUInt32(at: local) == 0x0403_4B50 else {
            throw XLSXTransactionImporter.XLSXError.invalidArchive
        }
        let nameLength = bytes.littleEndianUInt16(at: local + 26)
        let extraLength = bytes.littleEndianUInt16(at: local + 28)
        let (headerEnd, headerOverflow) = local.addingReportingOverflow(30 + nameLength + extraLength)
        let (end, endOverflow) = headerEnd.addingReportingOverflow(entry.compressedSize)
        guard !headerOverflow, !endOverflow, headerEnd >= 0, end <= bytes.count else {
            throw XLSXTransactionImporter.XLSXError.invalidArchive
        }
        let compressed = bytes.subdata(in: headerEnd..<end)

        switch entry.method {
        case 0:
            guard compressed.count == entry.uncompressedSize else {
                throw XLSXTransactionImporter.XLSXError.invalidArchive
            }
            return compressed
        case 8:
            var output = Data(count: entry.uncompressedSize)
            let decoded = output.withUnsafeMutableBytes { destination in
                compressed.withUnsafeBytes { source in
                    guard let destinationAddress = destination.bindMemory(to: UInt8.self).baseAddress,
                          let sourceAddress = source.bindMemory(to: UInt8.self).baseAddress else {
                        return 0
                    }
                    return compression_decode_buffer(
                        destinationAddress,
                        entry.uncompressedSize,
                        sourceAddress,
                        entry.compressedSize,
                        nil,
                        COMPRESSION_ZLIB
                    )
                }
            }
            guard decoded == entry.uncompressedSize else {
                throw XLSXTransactionImporter.XLSXError.invalidArchive
            }
            return output
        default:
            throw XLSXTransactionImporter.XLSXError.unsupportedCompression
        }
    }
}

private final class SharedStringsXML: NSObject, XMLParserDelegate {
    private let limits: XLSXTransactionImporter.Limits
    private(set) var strings: [String] = []
    private var current = ""
    private var isReadingText = false
    private var totalCharacters = 0
    private var limitError: ImportResourceError?

    private init(limits: XLSXTransactionImporter.Limits) {
        self.limits = limits
    }

    static func parse(
        data: Data, limits: XLSXTransactionImporter.Limits
    ) throws -> [String] {
        let delegate = SharedStringsXML(limits: limits)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldResolveExternalEntities = false
        guard parser.parse() else {
            if let error = delegate.limitError { throw error }
            throw XLSXTransactionImporter.XLSXError.unreadableWorksheet
        }
        return delegate.strings
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?,
                attributes attributeDict: [String: String] = [:]) {
        if elementName == "si" { current = "" }
        if elementName == "t" { isReadingText = true }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard isReadingText else { return }
        let newCurrentCount = Money.saturatedAdd(current.count, string.count)
        totalCharacters = Money.saturatedAdd(totalCharacters, string.count)
        guard newCurrentCount <= limits.maxStringCharacters,
              totalCharacters <= limits.maxTotalStringCharacters else {
            fail(parser, "The XLSX shared-string table is too large.")
            return
        }
        current += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?) {
        if elementName == "t" { isReadingText = false }
        if elementName == "si" {
            guard strings.count < limits.maxSharedStrings else {
                fail(parser, "The XLSX has too many shared strings.")
                return
            }
            strings.append(current)
        }
    }

    private func fail(_ parser: XMLParser, _ detail: String) {
        guard limitError == nil else { return }
        limitError = .limitExceeded(detail)
        parser.abortParsing()
    }
}

private final class WorkbookPropertiesXML: NSObject, XMLParserDelegate {
    private(set) var uses1904DateSystem = false

    static func parse(data: Data) throws -> Bool {
        let delegate = WorkbookPropertiesXML()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse() else {
            throw XLSXTransactionImporter.XLSXError.unreadableWorksheet
        }
        return delegate.uses1904DateSystem
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?,
                attributes attributeDict: [String: String] = [:]) {
        guard elementName == "workbookPr" else { return }
        let raw = attributeDict["date1904"]?.lowercased()
        uses1904DateSystem = raw == "1" || raw == "true"
    }
}

private final class DateStylesXML: NSObject, XMLParserDelegate {
    private static let builtInDateFormats = Set(14...22).union(Set(45...47))

    private var customFormats: [Int: String] = [:]
    private var insideCellFormats = false
    private var cellFormatIndex = 0
    private(set) var dateStyleIndexes: Set<Int> = []

    static func parse(data: Data) throws -> Set<Int> {
        let delegate = DateStylesXML()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse() else {
            throw XLSXTransactionImporter.XLSXError.unreadableWorksheet
        }
        return delegate.dateStyleIndexes
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?,
                attributes attributeDict: [String: String] = [:]) {
        switch elementName {
        case "numFmt":
            if let id = attributeDict["numFmtId"].flatMap(Int.init),
               let code = attributeDict["formatCode"] {
                customFormats[id] = code
            }
        case "cellXfs":
            insideCellFormats = true
            cellFormatIndex = 0
        case "xf" where insideCellFormats:
            if let id = attributeDict["numFmtId"].flatMap(Int.init),
               Self.builtInDateFormats.contains(id)
                    || customFormats[id].map(Self.looksLikeDateFormat) == true {
                dateStyleIndexes.insert(cellFormatIndex)
            }
            cellFormatIndex += 1
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?) {
        if elementName == "cellXfs" { insideCellFormats = false }
    }

    private static func looksLikeDateFormat(_ format: String) -> Bool {
        var visible = ""
        var quoted = false
        var escaped = false
        for character in format.lowercased() {
            if escaped {
                escaped = false
                continue
            }
            if character == "\\" {
                escaped = true
            } else if character == "\"" {
                quoted.toggle()
            } else if !quoted {
                visible.append(character)
            }
        }
        // `m` alone is ambiguous with ordinary numeric formats; in Excel date
        // formats it normally appears beside another date/time component.
        let strongDateToken = visible.contains("y") || visible.contains("d")
            || visible.contains("h") || visible.contains("s")
        return strongDateToken || (visible.contains("m") && visible.contains(":"))
    }
}

private final class WorksheetXML: NSObject, XMLParserDelegate {
    private let sharedStrings: [String]
    private let dateStyleIndexes: Set<Int>
    private let uses1904DateSystem: Bool
    private let limits: XLSXTransactionImporter.Limits
    private(set) var rows: [[String]] = []
    private var currentRow: [Int: String] = [:]
    private var currentColumn = 0
    private var nextColumn = 0
    private var currentType = ""
    private var currentStyleIndex: Int?
    private var currentValue = ""
    private var currentText = ""
    private var isReadingValue = false
    private var isReadingText = false
    private var totalCells = 0
    private var totalCharacters = 0
    private var encounteredRows = 0
    private var limitError: ImportResourceError?

    private init(
        sharedStrings: [String],
        dateStyleIndexes: Set<Int>,
        uses1904DateSystem: Bool,
        limits: XLSXTransactionImporter.Limits
    ) {
        self.sharedStrings = sharedStrings
        self.dateStyleIndexes = dateStyleIndexes
        self.uses1904DateSystem = uses1904DateSystem
        self.limits = limits
    }

    static func parse(
        data: Data,
        sharedStrings: [String],
        dateStyleIndexes: Set<Int>,
        uses1904DateSystem: Bool,
        limits: XLSXTransactionImporter.Limits
    ) throws -> [[String]] {
        let delegate = WorksheetXML(
            sharedStrings: sharedStrings,
            dateStyleIndexes: dateStyleIndexes,
            uses1904DateSystem: uses1904DateSystem,
            limits: limits
        )
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldResolveExternalEntities = false
        guard parser.parse() else {
            if let error = delegate.limitError { throw error }
            throw XLSXTransactionImporter.XLSXError.unreadableWorksheet
        }
        return delegate.rows
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?,
                attributes attributeDict: [String: String] = [:]) {
        switch elementName {
        case "row":
            encounteredRows = Money.saturatedAdd(encounteredRows, 1)
            guard encounteredRows <= limits.maxWorksheetRows else {
                fail(parser, "The XLSX worksheet has too many rows.")
                return
            }
            currentRow = [:]
            nextColumn = 0
        case "c":
            totalCells = Money.saturatedAdd(totalCells, 1)
            guard totalCells <= limits.maxWorksheetCells else {
                fail(parser, "The XLSX worksheet has too many cells.")
                return
            }
            currentType = attributeDict["t"] ?? ""
            currentStyleIndex = attributeDict["s"].flatMap(Int.init)
            currentValue = ""
            currentText = ""
            currentColumn = attributeDict["r"].map(Self.columnIndex) ?? nextColumn
            guard currentColumn >= 0, currentColumn < limits.maxWorksheetColumns else {
                fail(parser, "An XLSX row has too many columns.")
                return
            }
            nextColumn = currentColumn + 1
        case "v":
            isReadingValue = true
        case "t":
            isReadingText = true
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard isReadingValue || isReadingText else { return }
        totalCharacters = Money.saturatedAdd(totalCharacters, string.count)
        let destinationCount = isReadingValue ? currentValue.count : currentText.count
        guard Money.saturatedAdd(destinationCount, string.count) <= limits.maxStringCharacters,
              totalCharacters <= limits.maxTotalStringCharacters else {
            fail(parser, "The XLSX worksheet contains too much text.")
            return
        }
        if isReadingValue { currentValue += string }
        if isReadingText { currentText += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?) {
        switch elementName {
        case "v":
            isReadingValue = false
        case "t":
            isReadingText = false
        case "c":
            let value: String
            if currentType == "s", let index = Int(currentValue), sharedStrings.indices.contains(index) {
                value = sharedStrings[index]
            } else if currentType == "inlineStr" || !currentText.isEmpty {
                value = currentText
            } else if currentType == "b" {
                value = currentValue == "1" ? "TRUE" : "FALSE"
            } else if currentType.isEmpty,
                      currentStyleIndex.map(dateStyleIndexes.contains) == true,
                      let serial = Double(currentValue),
                      let dateText = Self.excelDateText(
                        serial: serial,
                        uses1904DateSystem: uses1904DateSystem
                      ) {
                value = dateText
            } else if currentType.isEmpty || currentType == "n" {
                value = Self.canonicalNumberText(currentValue)
            } else {
                value = currentValue
            }
            currentRow[currentColumn] = value
        case "row":
            guard let lastColumn = currentRow.keys.max() else { return }
            let row = (0...lastColumn).map { currentRow[$0] ?? "" }
            if row.contains(where: { !$0.isEmpty }) { rows.append(row) }
        default:
            break
        }
    }

    private func fail(_ parser: XMLParser, _ detail: String) {
        guard limitError == nil else { return }
        limitError = .limitExceeded(detail)
        parser.abortParsing()
    }

    private static func columnIndex(from reference: String) -> Int {
        var result = 0
        for scalar in reference.uppercased().unicodeScalars where scalar.value >= 65 && scalar.value <= 90 {
            let (scaled, multiplyOverflow) = result.multipliedReportingOverflow(by: 26)
            let (next, addOverflow) = scaled.addingReportingOverflow(Int(scalar.value - 64))
            guard !multiplyOverflow, !addOverflow else { return .max }
            result = next
        }
        return max(0, result - 1)
    }

    /// A numeric cell's dot is always the decimal point, but 19.999 would read as grouped thousands
    /// and 19.989999999999998 is binary noise; round it and never leave exactly three decimals.
    private static func canonicalNumberText(_ raw: String) -> String {
        guard var number = Decimal(string: raw, locale: Locale(identifier: "en_US_POSIX")) else { return raw }
        var rounded = Decimal()
        NSDecimalRound(&rounded, &number, 8, .plain)
        var text = NSDecimalNumber(decimal: rounded).description(withLocale: Locale(identifier: "en_US_POSIX"))
        if let dot = text.firstIndex(of: "."), text.distance(from: dot, to: text.endIndex) == 4 {
            text += "0"
        }
        return text
    }

    private static func excelDateText(serial: Double, uses1904DateSystem: Bool) -> String? {
        guard serial.isFinite, serial >= 0 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let base = calendar.date(from: DateComponents(
            year: uses1904DateSystem ? 1904 : 1899,
            month: uses1904DateSystem ? 1 : 12,
            day: uses1904DateSystem ? 1 : 31
        ))!
        // Excel's 1900 system includes the fictitious 29 Feb 1900. Serial 60
        // therefore aliases 28 Feb; all later serials need one day removed.
        let adjusted = uses1904DateSystem ? serial : serial - (serial >= 60 ? 1 : 0)
        let seconds = adjusted * 86_400
        guard seconds.isFinite, abs(seconds) <= Double(Int.max) else { return nil }
        let date = base.addingTimeInterval(seconds)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }
}

private extension Data {
    func littleEndianUInt16(at offset: Int) -> Int {
        guard offset >= 0, offset + 1 < count else { return -1 }
        return Int(self[offset]) | (Int(self[offset + 1]) << 8)
    }

    func littleEndianUInt32(at offset: Int) -> Int {
        guard offset >= 0, offset + 3 < count else { return -1 }
        return Int(self[offset])
            | (Int(self[offset + 1]) << 8)
            | (Int(self[offset + 2]) << 16)
            | (Int(self[offset + 3]) << 24)
    }
}

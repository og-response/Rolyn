import Foundation

struct TransactionExport: Sendable {
    let csv: String
    let operationCount: Int
}

enum TransactionExporter {

    private static let headers = [
        "Rolyn ID", "Date", "Type", "Amount", "Currency", "Account",
        "Category", "Comment", "Destination account", "Needs review",
        "Merchant", "Parent category", "Subcategory",
    ]

    static func makeCSV(
        transactions: [Transaction],
        accounts: [Account],
        categories: [Category],
        custom: Bool = false,
        mainCurrency: Currency? = nil,
        rates: ExchangeRateTable = .empty
    ) -> TransactionExport {
        // CloudKit can hold two records with one ID until they reconcile; the first one wins here.
        let accountNames = Dictionary(accounts.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let categoryNames = Dictionary(categories.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let byId = Dictionary(categories.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // Local time with its offset: a person reading the file sees their own day, and import
        // still gets the exact moment back.
        let dateFormatter = ISO8601DateFormatter()
        dateFormatter.formatOptions = [.withInternetDateTime]
        dateFormatter.timeZone = .current
        let sorted = transactions.sorted {
            $0.date == $1.date
                ? $0.id.uuidString < $1.id.uuidString
                : $0.date < $1.date
        }

        let hasReceived = sorted.contains { $0.received != nil }
        let main = mainCurrency.flatMap { main in
            sorted.contains { $0.money.currency.code != main.code } ? main : nil
        }
        let columns = headers + (custom ? [
            "Account ID", "Category ID", "Subcategory ID", "Effective category ID",
            "Merchant ID", "Categorization source", "Categorization confidence",
        ] : [])
            + (hasReceived ? ["Received amount", "Received currency"] : [])
            + (main == nil ? [] : ["Main currency amount", "Main currency"])
        var lines = [columns.map(csvField).joined(separator: ",")]
        lines.reserveCapacity(sorted.count + 1)

        for transaction in sorted {
            let kind: String
            let destination: String
            switch transaction.kind {
            case .expense:
                kind = "expense"
                destination = ""
            case .income:
                kind = "income"
                destination = ""
            case .transfer(let destinationId):
                kind = "transfer"
                destination = accountNames[destinationId] ?? ""
            case .adjustment:
                kind = "balance adjustment"
                destination = ""
            }

            let path = categoryPath(for: transaction, categories: byId)
            var fields = [
                transaction.id.uuidString.lowercased(),
                dateFormatter.string(from: transaction.date),
                kind,
                amountString(transaction.money),
                spreadsheetSafeText(transaction.money.currency.code),
                spreadsheetSafeText(accountNames[transaction.accountId] ?? "Unknown account"),
                spreadsheetSafeText(
                    transaction.effectiveCategoryId.flatMap { categoryNames[$0] } ?? ""
                ),
                spreadsheetSafeText(transaction.comment),
                spreadsheetSafeText(destination),
                transaction.needsReview ? "true" : "false",
                spreadsheetSafeText(transaction.originalMerchantName ?? ""),
                spreadsheetSafeText(path.parent),
                spreadsheetSafeText(path.child),
            ]
            if custom {
                fields += [
                    transaction.accountId.uuidString,
                    transaction.categoryId?.uuidString ?? "",
                    transaction.subcategoryId?.uuidString ?? "",
                    transaction.effectiveCategoryId?.uuidString ?? "",
                    transaction.merchantId?.uuidString ?? "",
                    transaction.categorizationSource.rawValue,
                    String(describing: transaction.categorizationConfidence),
                ]
            }
            if hasReceived {
                fields += transaction.received.map { [amountString($0), $0.currency.code] } ?? ["", ""]
            }
            if let main {
                let converted = rates.convert(transaction.money, to: main, on: transaction.date)
                fields += converted.map { [amountString($0), main.code] } ?? ["", ""]
            }
            lines.append(fields.map(csvField).joined(separator: ","))
        }

        let csv = "\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n"
        return TransactionExport(csv: csv, operationCount: sorted.count)
    }

    static func categoryPath(for transaction: Transaction, categories: [UUID: Category]) -> (parent: String, child: String) {
        guard let id = transaction.effectiveCategoryId else { return ("", "") }
        guard let leaf = categories[id] else { return ("Missing category (\(id))", "") }
        if let parentId = leaf.parentId {
            return (categories[parentId]?.name ?? "Missing parent (\(parentId))", leaf.name)
        }
        return (leaf.name, "")
    }

    static func categoryCatalogCSV(categories: [Category], transactions: [Transaction]) -> String {
        let byId = Dictionary(categories.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let counts = Dictionary(grouping: transactions, by: \.effectiveCategoryId).mapValues(\.count)
        var lines = [["Category ID", "Name", "Parent ID", "Parent category", "Type", "Workspace ID", "Direct operations", "Icon"]]
        for category in categories.sorted(by: { ($0.name, $0.id.uuidString) < ($1.name, $1.id.uuidString) }) {
            lines.append([
                category.id.uuidString, category.name, category.parentId?.uuidString ?? "",
                category.parentId.flatMap { byId[$0]?.name } ?? "",
                category.kind == .expense ? "expense" : category.kind == .income ? "income" : "both",
                category.workspaceId?.uuidString ?? "", String(counts[category.id] ?? 0), category.icon,
            ])
        }
        return "\u{FEFF}" + lines.map { $0.map { csvField(spreadsheetSafeText($0)) }.joined(separator: ",") }
            .joined(separator: "\r\n") + "\r\n"
    }

    static func amountString(_ money: Money) -> String {
        let exponent = max(0, money.currency.minorUnitExponent)
        let digits = String(money.amountMinor.magnitude)
        let sign = money.amountMinor < 0 ? "-" : ""
        guard exponent > 0 else { return sign + digits }

        if digits.count <= exponent {
            return sign + "0." + String(repeating: "0", count: exponent - digits.count) + digits
        }
        let split = digits.index(digits.endIndex, offsetBy: -exponent)
        return sign + digits[..<split] + "." + digits[split...]
    }

    // Quoting every separator a reader might guess, not just the comma, keeps a comment full of
    // semicolons from tipping delimiter detection on the way back in.
    private static func csvField(_ value: String) -> String {
        guard value.contains(where: { ",;\t|\"\n\r".contains($0) }) else { return value }
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    /// Spreadsheet applications may evaluate text cells beginning with one of
    /// these characters as a formula. Prefixing an apostrophe is the portable
    /// CSV convention for keeping user-controlled names/comments as text.
    private static func spreadsheetSafeText(_ value: String) -> String {
        let trimmed = value.drop(while: \.isWhitespace)
        guard let first = trimmed.first, "=+-@".contains(first) else { return value }
        return "'" + value
    }
}

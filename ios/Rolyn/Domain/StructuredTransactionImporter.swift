import Foundation

/// Readers for named transaction objects and bank interchange files. They all
/// produce the same preview/apply plan as CSV, without changing money scales.
enum StructuredTransactionImporter {
    enum Format: String, Sendable {
        case json, ofx, qif
    }

    enum ImportError: Error, LocalizedError, Equatable {
        case malformed(format: String, detail: String)
        case unsupported(format: String, detail: String)

        var errorDescription: String? {
            switch self {
            case .malformed(let format, let detail):
                return "The \(format) file is damaged or invalid. \(detail)"
            case .unsupported(let format, let detail):
                return "This \(format) file cannot be imported. \(detail)"
            }
        }
    }

    static func parse(
        data: Data,
        format: Format,
        defaults: ImportDefaults = ImportDefaults(),
        limits: TransactionImporter.Limits = .default
    ) throws -> ImportPlan {
        guard data.count <= limits.maxFileBytes else {
            throw ImportResourceError.fileTooLarge(
                kind: format.rawValue.uppercased(), maximumBytes: limits.maxFileBytes
            )
        }
        guard !data.isEmpty else { throw TransactionImporter.ImportError.emptyFile }
        switch format {
        case .json:
            return try parseJSON(data, defaults: defaults, limits: limits)
        case .ofx:
            return try parseOFX(
                decodeOFX(data), defaults: defaults, limits: limits
            )
        case .qif:
            return try parseQIF(
                CSVTextDecoder.decode(data), defaults: defaults, limits: limits
            )
        }
    }

    // MARK: JSON

    /// Decode decimal tokens as Decimal, never through Double/NSNumber. Integer
    /// amounts above 2^53 and decimal amounts must retain their original value.
    private indirect enum JSONValue: Decodable {
        case object([String: JSONValue])
        case array([JSONValue])
        case string(String)
        case number(Decimal)
        case bool(Bool)
        case null

        private struct Key: CodingKey {
            var stringValue: String
            var intValue: Int? { nil }
            init?(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { return nil }
        }

        init(from decoder: Decoder) throws {
            guard decoder.codingPath.count <= 64 else {
                throw ImportResourceError.limitExceeded("The JSON nesting is too deep.")
            }
            if let object = try? decoder.container(keyedBy: Key.self) {
                var fields: [String: JSONValue] = [:]
                for key in object.allKeys { fields[key.stringValue] = try object.decode(JSONValue.self, forKey: key) }
                self = .object(fields)
                return
            }
            if var array = try? decoder.unkeyedContainer() {
                var values: [JSONValue] = []
                while !array.isAtEnd { values.append(try array.decode(JSONValue.self)) }
                self = .array(values)
                return
            }
            let value = try decoder.singleValueContainer()
            if value.decodeNil() { self = .null }
            else if let text = try? value.decode(String.self) { self = .string(text) }
            else if let bool = try? value.decode(Bool.self) { self = .bool(bool) }
            else { self = .number(try value.decode(Decimal.self)) }
        }

        var scalar: String? {
            switch self {
            case .string(let value): return value
            case .number(let value): return NSDecimalNumber(decimal: value).stringValue
            case .bool(let value): return value ? "true" : "false"
            case .null: return ""
            default: return nil
            }
        }
    }

    private struct JSONMoney {
        var currency: Currency
        var signedAmount: Decimal
    }

    private static func parseJSON(
        _ data: Data, defaults: ImportDefaults, limits: TransactionImporter.Limits
    ) throws -> ImportPlan {
        let value: JSONValue
        do {
            value = try JSONDecoder().decode(JSONValue.self, from: data)
        } catch let error as ImportResourceError {
            throw error
        } catch {
            let detail: String
            if case DecodingError.dataCorrupted(let context) = error {
                detail = context.debugDescription
            } else {
                detail = "Expected valid JSON with a transaction array."
            }
            throw ImportError.malformed(format: "JSON", detail: detail)
        }

        let records: [JSONValue]
        switch value {
        case .array(let array): records = array
        case .object(let object):
            let containers = object.filter {
                ["transactions", "operations", "rows"].contains(normalized($0.key))
            }
            guard containers.count == 1, case .array(let array) = containers.first?.value else {
                throw ImportError.unsupported(
                    format: "JSON",
                    detail: "Expected one transactions, operations or rows array."
                )
            }
            records = array
        default:
            throw ImportError.unsupported(format: "JSON", detail: "Expected a transaction array.")
        }
        guard !records.isEmpty else { throw TransactionImporter.ImportError.emptyFile }
        try checkRowCount(records.count, format: "JSON", limits: limits)

        var dictionaries: [[String: String]] = []
        var moneyOverrides: [Int: JSONMoney] = [:]
        var externalIDs: [Int: String] = [:]
        var sourceWallets: [Int: String] = [:]
        var headers: [String] = []
        var seenHeaders = Set<String>()
        var cellCount = 0

        for (offset, record) in records.enumerated() {
            let recordNumber = offset + 1
            guard case .object(let object) = record else {
                throw invalid("JSON", "Record \(recordNumber) must be an object with named columns.")
            }
            guard object.count <= limits.maxColumns else {
                throw ImportResourceError.limitExceeded("A JSON record has too many columns.")
            }
            var dictionary: [String: String] = [:]
            var tokens = Set<String>()
            var moneyObject: [String: JSONValue]?
            var currencyObject: [String: JSONValue]?
            for key in object.keys.sorted() {
                let token = normalized(key)
                guard !token.isEmpty, tokens.insert(token).inserted else {
                    throw invalid("JSON", "Record \(recordNumber) has repeated or empty column names.")
                }
                let field = object[key]!
                if token == "money", case .object(let fields) = field {
                    moneyObject = fields
                } else if token == "currency", case .object(let fields) = field {
                    currencyObject = fields
                } else if let scalar = field.scalar {
                    dictionary[key] = scalar
                } else {
                    throw invalid("JSON", "Record \(recordNumber), column “\(key)” must contain a scalar value.")
                }
            }
            if let moneyObject {
                for (key, field) in moneyObject {
                    if normalized(key) == "currency", case .object(let fields) = field {
                        guard currencyObject == nil,
                              fieldValue("currency", in: dictionary) == nil else {
                            throw invalid("JSON", "Record \(recordNumber) defines currency more than once.")
                        }
                        currencyObject = fields
                    } else {
                        guard fieldValue(normalized(key), in: dictionary) == nil,
                              let scalar = field.scalar else {
                            throw invalid("JSON", "Record \(recordNumber) has an invalid or repeated money field “\(key)”.")
                        }
                        dictionary[key] = scalar
                    }
                }
            }
            if let currencyObject {
                guard let code = jsonScalar("code", in: currencyObject),
                      !code.isEmpty, fieldValue("currency", in: dictionary) == nil else {
                    throw invalid("JSON", "Record \(recordNumber) has an invalid currency object.")
                }
                dictionary["Currency"] = code
                if let exponent = jsonScalar("minorunitexponent", in: currencyObject) {
                    guard fieldValue("minorunitexponent", in: dictionary) == nil else {
                        throw invalid("JSON", "Record \(recordNumber) defines minorUnitExponent more than once.")
                    }
                    dictionary["minorUnitExponent"] = exponent
                }
            }

            let map = TransactionImporter.columnMap(for: Array(dictionary.keys).sorted())
            sourceWallets[offset] = map.wallet.flatMap { dictionary[$0] } ?? ""
            let currencyText = map.currency.flatMap { dictionary[$0] }.flatMap(nonEmpty)
            let currencyCode: String
            if let currencyText {
                guard let code = TransactionImporter.currencyCode(for: currencyText) else {
                    throw invalid("JSON", "Record \(recordNumber) has unrecognized currency “\(currencyText)”.")
                }
                currencyCode = code
            } else { currencyCode = defaults.currency.code }
            var currency = CurrencyCatalog.currency(code: currencyCode)
            let explicitExponent = fieldValue("minorunitexponent", in: dictionary)
                ?? fieldValue("currencyexponent", in: dictionary)
            if let explicitExponent {
                guard let exponent = Int(explicitExponent), (0...3).contains(exponent),
                      CurrencyCatalog.entry(for: currencyCode).map({ $0.minorUnitExponent == exponent }) ?? true else {
                    throw invalid("JSON", "Record \(recordNumber) has an invalid minor-unit exponent for \(currencyCode).")
                }
                currency = Currency(code: currencyCode, minorUnitExponent: exponent)
            }

            if let minorText = fieldValue("amountminor", in: dictionary) {
                guard !map.hasAmount else {
                    throw invalid("JSON", "Record \(recordNumber) defines both amount and amountMinor.")
                }
                guard CurrencyCatalog.entry(for: currencyCode) != nil || explicitExponent != nil
                        || defaults.currency.code == currencyCode else {
                    throw invalid("JSON", "Record \(recordNumber) needs minorUnitExponent for \(currencyCode).")
                }
                guard let minor = exactDecimal(minorText), let integer = exactInteger(minor),
                      integer != Int.min else {
                    throw invalid("JSON", "Record \(recordNumber), amountMinor must be an integer in the supported range.")
                }
                let amount = Decimal(integer) / powerOfTen(currency.minorUnitExponent)
                dictionary["Amount"] = NSDecimalNumber(decimal: amount).stringValue
                moneyOverrides[offset] = JSONMoney(currency: currency, signedAmount: amount)
            } else if let amountColumn = map.amount, let rawAmount = dictionary[amountColumn] {
                guard let amount = exactDecimal(rawAmount) ?? TransactionImporter.parseDecimal(rawAmount) else {
                    throw invalid("JSON", "Record \(recordNumber) has unrecognized amount “\(rawAmount)”.")
                }
                _ = try exactMoney(amount, currency: currency, format: "JSON", context: "Record \(recordNumber)")
                moneyOverrides[offset] = JSONMoney(currency: currency, signedAmount: amount)
            } else if map.debit != nil || map.credit != nil {
                var amounts: [Decimal] = []
                for (column, sign) in [(map.debit, Decimal(-1)), (map.credit, Decimal(1))] {
                    guard let column, let raw = dictionary[column].flatMap(nonEmpty) else { continue }
                    guard let amount = exactDecimal(raw) ?? TransactionImporter.parseDecimal(raw) else {
                        throw invalid("JSON", "Record \(recordNumber) has invalid \(column) “\(raw)”.")
                    }
                    _ = try exactMoney(amount, currency: currency, format: "JSON", context: "Record \(recordNumber)")
                    if amount != 0 { amounts.append(abs(amount) * sign) }
                }
                guard amounts.count == 1, let amount = amounts.first else {
                    throw invalid("JSON", "Record \(recordNumber) must contain exactly one nonzero debit or credit.")
                }
                dictionary["Amount"] = NSDecimalNumber(decimal: amount).stringValue
                moneyOverrides[offset] = JSONMoney(currency: currency, signedAmount: amount)
            }
            if let id = fieldValue("id", in: dictionary)
                ?? fieldValue("fitid", in: dictionary)
                ?? fieldValue("transactionid", in: dictionary)
                ?? fieldValue("operationid", in: dictionary), !id.isEmpty {
                if let uuid = UUID(uuidString: id), map.sourceId == nil {
                    dictionary["Transaction ID"] = uuid.uuidString
                } else if UUID(uuidString: id) == nil { externalIDs[offset] = id }
            }
            // Different objects may use different aliases (memo/payee, account/
            // wallet). Resolve each object's columns before building one table.
            let resolved = TransactionImporter.columnMap(for: Array(dictionary.keys).sorted())
            let fields: [(TransactionImporter.ColumnField, String)] = [
                (.sourceId, "Transaction ID"), (.date, "Date"), (.type, "Type"),
                (.amount, "Amount"), (.debit, "Debit"), (.credit, "Credit"),
                (.currency, "Currency"), (.wallet, "Wallet"), (.destination, "Destination"),
                (.category, "Category"), (.parentCategory, "Parent Category"), (.subcategory, "Subcategory"),
                (.comment, "Comment"), (.merchant, "Merchant"), (.operationDescription, "Operation Description"),
                (.needsReview, "Needs Review"), (.createdAt, "Created At"),
            ]
            var canonical: [String: String] = [:]
            for (field, name) in fields {
                if let key = resolved.value(for: field), let value = dictionary[key] { canonical[name] = value }
            }
            canonical["Wallet"] = canonical["Wallet"].flatMap(nonEmpty) ?? defaults.walletName
            canonical["Currency"] = currency.code
            var commentParts: [String] = []
            for token in ["payee", "comment", "description", "memo", "note", "notes", "details"] {
                if let value = fieldValue(token, in: dictionary).flatMap(nonEmpty), !commentParts.contains(value) {
                    commentParts.append(value)
                }
            }
            if !commentParts.isEmpty { canonical["Comment"] = commentParts.joined(separator: "\n") }
            if canonical["Merchant"] == nil, let payee = fieldValue("payee", in: dictionary).flatMap(nonEmpty) {
                canonical["Merchant"] = payee
            }
            dictionary = canonical
            for key in dictionary.keys.sorted() where seenHeaders.insert(key).inserted {
                headers.append(key)
            }
            guard headers.count <= limits.maxColumns else {
                throw ImportResourceError.limitExceeded("The JSON has too many columns.")
            }
            cellCount += dictionary.count
            guard cellCount <= limits.maxCells,
                  dictionary.allSatisfy({ $0.key.count <= limits.maxCellCharacters && $0.value.count <= limits.maxCellCharacters }) else {
                throw ImportResourceError.limitExceeded("The JSON has too many or oversized cells.")
            }
            dictionaries.append(dictionary)
        }
        var plan = try strictTablePlan(
            dictionaries.map { dictionary in headers.map { dictionary[$0] ?? "" } },
            headers: headers, format: "JSON", defaults: defaults, limits: limits
        )
        for index in plan.rows.indices {
            if let override = moneyOverrides[index] {
                plan.rows[index].money = try exactMoney(
                    override.signedAmount, currency: override.currency,
                    format: "JSON", context: "Record \(index + 1)"
                )
            }
            if let id = externalIDs[index] {
                plan.rows[index].importKey = identityKey("json", [sourceWallets[index] ?? "", id])
            }
            plan.rows[index].deduplicationIgnoresWallet = (sourceWallets[index] ?? "").isEmpty
        }
        return plan
    }

    private static func jsonScalar(_ token: String, in object: [String: JSONValue]) -> String? {
        object.first { normalized($0.key) == token }?.value.scalar
    }

    private static func fieldValue(_ token: String, in dictionary: [String: String]) -> String? {
        dictionary.first { normalized($0.key) == token }?.value
    }

    // MARK: OFX / QFX

    // Source: OFX 2.0.2, sections 3.2.3, 3.2.8, 5.2 and 11.4.3.
    // https://www1.scotiaconnect.scotiabank.com/help/secured/en_US/Official_OFX_File_Specification_v202.pdf
    // FITID is scoped to FI/account, TRNAMT's sign wins over TRNTYPE,
    // and ORIGCURRENCY does not override an already converted TRNAMT.
    private final class OFXNode {
        let name: String
        var text = ""
        var children: [OFXNode] = []
        var implicitLeaf = false

        init(_ name: String) { self.name = name }

        func child(_ name: String) throws -> OFXNode? {
            let matches = children.filter { $0.name == name }
            guard matches.count <= 1 else {
                throw invalid("OFX", "The \(self.name) element repeats \(name).")
            }
            return matches.first
        }

        func value(_ name: String, required: Bool = false) throws -> String {
            let node = try child(name)
            let value = node?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard node?.children.isEmpty ?? true else {
                throw invalid("OFX", "The \(name) field contains unexpected nested elements.")
            }
            guard !required || !value.isEmpty else {
                throw invalid("OFX", "The \(self.name) element is missing \(name).")
            }
            return value
        }

        func descendants(named names: Set<String>) -> [OFXNode] {
            var result: [OFXNode] = []
            var pending = [self]
            while let node = pending.popLast() {
                if names.contains(node.name) { result.append(node) }
                pending.append(contentsOf: node.children.reversed())
            }
            return result
        }
    }

    private static func parseOFX(
        _ text: String, defaults: ImportDefaults, limits: TransactionImporter.Limits
    ) throws -> ImportPlan {
        let root = try ofxTree(text, limits: limits)
        let statements = root.descendants(named: ["STMTRS", "CCSTMTRS"])
        guard !statements.isEmpty else {
            throw ImportError.unsupported(format: "OFX", detail: "Expected a bank or credit-card statement.")
        }
        for status in root.descendants(named: ["STATUS"]) {
            let code = try status.value("CODE", required: true)
            guard code == "0" else {
                throw invalid("OFX", "The bank returned status \(code). \(try status.value("MESSAGE"))")
            }
        }
        let institution = root.descendants(named: ["FI"]).first
        let organization = try institution?.value("ORG") ?? ""
        let institutionID = try institution?.value("FID") ?? ""
        let headers = ["Date", "Amount", "Currency", "Wallet", "Comment", "Merchant"]
        var table: [[String]] = []
        var dates: [Date] = []
        var keys: [String] = []
        for statement in statements {
            let currencyCode = try statement.value("CURDEF", required: true)
            let defaultCurrency = try ofxCurrency(currencyCode)
            guard let account = try statement.child(statement.name == "STMTRS" ? "BANKACCTFROM" : "CCACCTFROM"),
                  let transactions = try statement.child("BANKTRANLIST") else {
                throw invalid("OFX", "A statement must include its source account and BANKTRANLIST.")
            }
            let accountID = try account.value("ACCTID", required: true)
            let bankID = try account.value("BANKID")
            let branchID = try account.value("BRANCHID")
            for transaction in transactions.children where transaction.name == "STMTTRN" {
                let number = table.count + 1
                try checkRowCount(number, format: "OFX", limits: limits)
                guard try transaction.child("CORRECTFITID") == nil,
                      try transaction.child("CORRECTACTION") == nil else {
                    throw ImportError.unsupported(
                        format: "OFX", detail: "Transaction \(number) corrects an earlier bank transaction; automatic replacements are not supported."
                    )
                }
                let rawDate = try transaction.value("DTPOSTED", required: true)
                guard let date = ofxDate(rawDate) else {
                    throw invalid("OFX", "Transaction \(number) has invalid DTPOSTED “\(rawDate)”.")
                }
                let fitID = try transaction.value("FITID", required: true)
                let rawAmount = try transaction.value("TRNAMT", required: true)
                guard let amount = exactDecimal(rawAmount.replacingOccurrences(of: ",", with: ".")) else {
                    throw invalid("OFX", "Transaction \(number) has invalid TRNAMT “\(rawAmount)”.")
                }
                let currency: Currency
                if let override = try transaction.child("CURRENCY") {
                    currency = try ofxCurrency(override.value("CURSYM", required: true))
                } else { currency = defaultCurrency }
                _ = try exactMoney(amount, currency: currency, format: "OFX", context: "Transaction \(number)")
                let payee = try transaction.value("NAME")
                let fullPayee = try transaction.child("PAYEE")?.value("NAME") ?? ""
                let name = payee.isEmpty ? fullPayee : payee
                let memo = try transaction.value("MEMO")
                let comment = [name, memo].filter { !$0.isEmpty }.joined(separator: "\n")
                table.append([
                    isoDate(date), NSDecimalNumber(decimal: amount).stringValue,
                    currency.code, accountID, comment, name,
                ])
                dates.append(date)
                keys.append(identityKey("ofx", [organization, institutionID, bankID, branchID, accountID, fitID]))
            }
        }
        guard table.count == root.descendants(named: ["STMTTRN"]).count else {
            throw ImportError.unsupported(format: "OFX", detail: "The file contains transactions outside a bank or credit-card statement.")
        }
        guard !table.isEmpty else { throw TransactionImporter.ImportError.emptyFile }
        var plan = try strictTablePlan(table, headers: headers, format: "OFX", defaults: defaults, limits: limits)
        for index in plan.rows.indices {
            plan.rows[index].date = dates[index]
            plan.rows[index].importKey = keys[index]
        }
        return plan
    }

    private static func ofxCurrency(_ value: String) throws -> Currency {
        let code = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard code.count == 3, code.allSatisfy({ $0.isASCII && $0.isLetter }) else {
            throw invalid("OFX", "Invalid ISO currency “\(value)”.")
        }
        return CurrencyCatalog.currency(code: code)
    }

    private static func decodeOFX(_ data: Data) throws -> String {
        // An upstream reader may already have decoded legacy text into UTF-8.
        // Do not reinterpret those bytes using the original file's header.
        if String(data: data, encoding: .utf8) != nil { return try CSVTextDecoder.decode(data) }
        let header = String(data: data.prefix(8_192), encoding: .isoLatin1) ?? ""
        let pattern = "(?im)^(?:CHARSET|ENCODING):\\s*([^\\s]+)|encoding\\s*=\\s*[\"']([^\"']+)[\"']"
        let expression = try NSRegularExpression(pattern: pattern)
        let matches = expression.matches(in: header, range: NSRange(header.startIndex..., in: header))
        for match in matches.reversed() {
            let range = match.range(at: match.range(at: 1).location == NSNotFound ? 2 : 1)
            guard let swiftRange = Range(range, in: header) else { continue }
            let token = header[swiftRange].lowercased().replacingOccurrences(of: "-", with: "")
            let encoding: CSVTextDecoder.Encoding?
            switch token {
            case "1250", "windows1250", "cp1250": encoding = .windowsCP1250
            case "1251", "windows1251", "cp1251": encoding = .windowsCP1251
            case "1252", "windows1252", "cp1252": encoding = .windowsCP1252
            case "iso88591", "latin1": encoding = .isoLatin1
            default: encoding = nil
            }
            if let encoding { return try CSVTextDecoder.decode(data, encoding: encoding) }
        }
        return try CSVTextDecoder.decode(data)
    }

    private static func ofxTree(_ text: String, limits: TransactionImporter.Limits) throws -> OFXNode {
        guard let rootRange = text.range(of: "<OFX>", options: .caseInsensitive) else {
            throw invalid("OFX", "The OFX root element is missing.")
        }
        let prefix = String(text[..<rootRange.lowerBound]).uppercased()
        guard !prefix.contains("<!DOCTYPE"), !prefix.contains("<!ENTITY") else {
            throw invalid("OFX", "External document declarations are not allowed.")
        }
        let xml = prefix.contains("<?XML") || prefix.contains("OFXHEADER=\"200\"")
            || prefix.contains("DATA:OFXXML") || prefix.contains("VERSION:2")
        let knownLeaves: Set<String> = [
            "CURDEF", "ACCTID", "BANKID", "BRANCHID", "ACCTTYPE", "DTSTART", "DTEND",
            "DTPOSTED", "DTUSER", "DTAVAIL", "TRNAMT", "TRNTYPE", "FITID", "NAME", "MEMO",
            "ORG", "FID", "CODE", "SEVERITY", "MESSAGE", "DTSERVER", "LANGUAGE", "INTU.BID",
            "BALAMT", "DTASOF", "CURSYM", "CURRATE", "CORRECTFITID", "CORRECTACTION",
            "CHECKNUM", "REFNUM", "SRVRTID", "PAYEEID", "SIC", "TRNUID", "USERKEY",
            "TSKEYEXPIRE", "ADDR1", "ADDR2", "ADDR3", "CITY", "STATE", "POSTALCODE", "COUNTRY", "PHONE",
        ]
        let document = OFXNode("DOCUMENT")
        var stack = [document]
        var position = rootRange.lowerBound
        var nodes = 0
        var transactionCount = 0
        while position < text.endIndex {
            guard let opening = text[position...].firstIndex(of: "<") else {
                let trailing = String(text[position...]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard trailing.isEmpty else { throw invalid("OFX", "Unexpected text after the final element.") }
                break
            }
            let rawText = String(text[position..<opening])
            if !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                guard stack.count > 1 else { throw invalid("OFX", "Unexpected text outside the OFX root.") }
                stack[stack.count - 1].text += try decodedEntities(rawText, format: "OFX")
                guard stack.last!.text.count <= limits.maxCellCharacters else {
                    throw ImportResourceError.limitExceeded("An OFX field is too long.")
                }
            }
            if text[opening...].hasPrefix("<!--") {
                guard let end = text.range(of: "-->", range: opening..<text.endIndex) else {
                    throw invalid("OFX", "An XML comment is not closed.")
                }
                position = end.upperBound
                continue
            }
            if text[opening...].hasPrefix("<![CDATA[") {
                guard stack.count > 1,
                      let end = text.range(of: "]]>", range: opening..<text.endIndex) else {
                    throw invalid("OFX", "A CDATA field is not closed.")
                }
                let start = text.index(opening, offsetBy: 9)
                stack.last!.text += String(text[start..<end.lowerBound])
                guard stack.last!.text.count <= limits.maxCellCharacters else {
                    throw ImportResourceError.limitExceeded("An OFX field is too long.")
                }
                position = end.upperBound
                continue
            }
            guard let closing = text[opening...].firstIndex(of: ">") else {
                throw invalid("OFX", "An element tag is not closed.")
            }
            var tag = String(text[text.index(after: opening)..<closing]).trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            position = text.index(after: closing)
            guard !tag.hasPrefix("!") else {
                throw invalid("OFX", "Unsupported document declaration.")
            }
            if tag.hasPrefix("?") { continue }
            let isClosing = tag.hasPrefix("/")
            let selfClosing = tag.hasSuffix("/")
            if isClosing { tag.removeFirst() }
            if selfClosing { tag.removeLast(); tag = tag.trimmingCharacters(in: .whitespaces) }
            guard !tag.isEmpty, tag.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) }) else {
                throw invalid("OFX", "Invalid element tag “\(tag)”.")
            }
            if !xml, stack.last?.implicitLeaf == true, !(isClosing && stack.last?.name == tag) {
                stack.removeLast()
            }
            if isClosing {
                guard stack.count > 1, stack.last?.name == tag else {
                    throw invalid("OFX", "Unexpected closing element \(tag).")
                }
                stack.removeLast()
            } else {
                guard stack.last!.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw invalid("OFX", "The \(stack.last!.name) element mixes text with nested fields.")
                }
                guard stack.count <= 64 else {
                    throw ImportResourceError.limitExceeded("The OFX nesting is too deep.")
                }
                nodes += 1
                guard nodes <= limits.maxCells else {
                    throw ImportResourceError.limitExceeded("The OFX has too many elements.")
                }
                if tag == "STMTTRN" {
                    transactionCount += 1
                    try checkRowCount(transactionCount, format: "OFX", limits: limits)
                }
                let node = OFXNode(tag)
                node.implicitLeaf = !xml && knownLeaves.contains(tag)
                stack.last!.children.append(node)
                if !selfClosing { stack.append(node) }
            }
        }
        guard stack.count == 1, document.children.count == 1,
              let root = document.children.first, root.name == "OFX" else {
            throw invalid("OFX", "The file ends before all statement elements are closed.")
        }
        return root
    }

    private static func ofxDate(_ value: String) -> Date? {
        let pattern = "^([0-9]{8})([0-9]{2})?([0-9]{2})?([0-9]{2})?(?:\\.([0-9]{1,9}))?\\s*(?:\\[([+-]?[0-9]{1,2}(?:\\.[0-9]+)?)(?::[^\\]]+)?\\])?$"
        guard let expression = try? NSRegularExpression(pattern: pattern),
              let match = expression.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) else { return nil }
        func group(_ number: Int) -> String? {
            Range(match.range(at: number), in: value).map { String(value[$0]) }
        }
        guard let day = group(1) else { return nil }
        let digits = Array(day)
        let year = Int(String(digits[0..<4]))!
        let month = Int(String(digits[4..<6]))!
        let date = Int(String(digits[6..<8]))!
        let hour = group(2).flatMap(Int.init) ?? 0
        let minute = group(3).flatMap(Int.init) ?? 0
        let second = group(4).flatMap(Int.init) ?? 0
        guard (1...9999).contains(year), (1...12).contains(month), (1...31).contains(date),
              (0...23).contains(hour), (0...59).contains(minute), (0...60).contains(second) else { return nil }
        let offset = group(6).flatMap(Double.init) ?? 0
        guard (-12...14).contains(offset), let timezone = TimeZone(secondsFromGMT: Int(offset * 3_600)) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timezone
        var components = DateComponents()
        components.year = year; components.month = month; components.day = date
        components.hour = hour; components.minute = minute; components.second = min(second, 59)
        guard let result = calendar.date(from: components),
              calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: result) == components else { return nil }
        let fraction = group(5).flatMap { Double("0." + $0) } ?? 0
        return result.addingTimeInterval(fraction + (second == 60 ? 1 : 0))
    }

    // MARK: QIF

    // Original Intuit specification, preserved by W3C:
    // https://www.w3.org/2000/10/swap/pim/qif-doc/QIF-doc.htm
    // N is a check/reference number, not a globally unique transaction ID.
    private struct QIFRecord {
        var fields: [Character: String] = [:]
        var splits: [(category: String, memo: String, amount: String)] = []
        var wallet: String
        var line: Int
    }

    private static func parseQIF(
        _ source: String, defaults: ImportDefaults, limits: TransactionImporter.Limits
    ) throws -> ImportPlan {
        let text = source.replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var mode = ""
        var wallet = defaults.walletName
        var current = QIFRecord(wallet: wallet, line: 0)
        var records: [QIFRecord] = []
        var physicalLineCount = 0
        var recordCharacters = 0
        for (offset, rawLine) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let lineNumber = offset + 1
            physicalLineCount += 1
            guard physicalLineCount <= limits.maxCells, rawLine.count <= limits.maxPhysicalLineCharacters else {
                throw ImportResourceError.limitExceeded("The QIF has too many lines or an oversized line.")
            }
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if line.hasPrefix("!") {
                guard current.fields.isEmpty, current.splits.isEmpty else {
                    throw invalid("QIF", "Transaction at line \(current.line) is missing its ^ terminator.")
                }
                if line.caseInsensitiveCompare("!Account") == .orderedSame { mode = "account" }
                else if line.lowercased().hasPrefix("!type:") {
                    let type = String(line.dropFirst(6)).lowercased()
                    guard ["bank", "cash", "ccard"].contains(type) else {
                        throw ImportError.unsupported(format: "QIF", detail: "Account type “\(type)” is not supported.")
                    }
                    mode = type
                } else if ["!option:allxfr", "!option:autoswitch", "!clear:autoswitch"].contains(line.lowercased()) {
                    continue
                } else {
                    throw ImportError.unsupported(format: "QIF", detail: "Unsupported header at line \(lineNumber): \(line).")
                }
                current.wallet = wallet
                continue
            }
            guard !mode.isEmpty else { throw invalid("QIF", "Line \(lineNumber) appears before an account type header.") }
            if line == "^" {
                guard !current.fields.isEmpty else { throw invalid("QIF", "An empty entry ends at line \(lineNumber).") }
                if mode == "account" {
                    guard let name = current.fields["N"].flatMap(nonEmpty) else {
                        throw invalid("QIF", "Account at line \(current.line) has no name.")
                    }
                    wallet = name
                } else {
                    try checkRowCount(records.count + 1, format: "QIF", limits: limits)
                    records.append(current)
                }
                current = QIFRecord(wallet: wallet, line: 0)
                recordCharacters = 0
                continue
            }
            if current.line == 0 { current.line = lineNumber }
            recordCharacters += line.count
            guard recordCharacters <= limits.maxLogicalRowCharacters,
                  line.count <= limits.maxCellCharacters else {
                throw ImportResourceError.limitExceeded("A QIF transaction or field is too long.")
            }
            let indicator = line.first!
            let value = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
            if mode != "account", indicator == "S" {
                current.splits.append((value, "", ""))
            } else if mode != "account", indicator == "E" || indicator == "$" {
                guard let index = current.splits.indices.last else {
                    throw invalid("QIF", "Split field at line \(lineNumber) has no S category.")
                }
                if indicator == "E" { current.splits[index].memo = value }
                else {
                    guard current.splits[index].amount.isEmpty else {
                        throw invalid("QIF", "A split repeats its amount at line \(lineNumber).")
                    }
                    current.splits[index].amount = value
                }
            } else {
                let permitted = mode == "account" ? "NTDL/$" : "DTCNPMALU"
                guard permitted.contains(indicator) else {
                    throw invalid("QIF", "Unknown field “\(indicator)” at line \(lineNumber).")
                }
                if let previous = current.fields[indicator] {
                    guard indicator == "A" || indicator == "M" else {
                        throw invalid("QIF", "Field “\(indicator)” repeats at line \(lineNumber).")
                    }
                    current.fields[indicator] = previous + "\n" + value
                } else { current.fields[indicator] = value }
            }
        }
        guard current.fields.isEmpty, current.splits.isEmpty else {
            throw invalid("QIF", "Transaction at line \(current.line) is missing its ^ terminator.")
        }
        guard !records.isEmpty else { throw TransactionImporter.ImportError.emptyFile }
        let dates = records.map { qifDateText($0.fields["D"] ?? "") }
        let dayFirst = TransactionImporter.slashDatesReadDayFirst(dates, fallback: defaults.dayFirstWhenAmbiguous)
        let headers = ["Date", "Amount", "Currency", "Wallet", "Destination", "Category", "Parent Category", "Subcategory", "Comment", "Merchant"]
        var table: [[String]] = []
        var lines: [Int] = []
        for (index, record) in records.enumerated() {
            guard TransactionImporter.parseDate(dates[index], dayFirst: dayFirst) != nil else {
                throw invalid("QIF", "Transaction at line \(record.line) has unrecognized date “\(record.fields["D"] ?? "")”.")
            }
            let rawAmount = record.fields["T"] ?? record.fields["U"] ?? ""
            guard let amount = TransactionImporter.parseDecimal(rawAmount) else {
                throw invalid("QIF", "Transaction at line \(record.line) has invalid amount “\(rawAmount)”.")
            }
            _ = try exactMoney(amount, currency: defaults.currency, format: "QIF", context: "Line \(record.line)")
            if let alternate = record.fields["U"], let total = record.fields["T"] {
                guard TransactionImporter.parseDecimal(alternate) == TransactionImporter.parseDecimal(total) else {
                    throw invalid("QIF", "Transaction at line \(record.line) has conflicting T and U amounts.")
                }
            }
            var parts = record.splits
            if parts.isEmpty { parts = [(record.fields["L"] ?? "", "", rawAmount)] }
            var splitTotal = Decimal(0)
            for part in parts {
                guard let splitAmount = TransactionImporter.parseDecimal(part.amount) else {
                    throw invalid("QIF", "Transaction at line \(record.line) has a split without a valid amount.")
                }
                splitTotal += splitAmount
                _ = try exactMoney(splitAmount, currency: defaults.currency, format: "QIF", context: "Line \(record.line)")
                let classification = part.category.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
                let rawCategory = classification.first.map(String.init) ?? ""
                if rawCategory.hasPrefix("[") || rawCategory.hasSuffix("]") {
                    guard rawCategory.hasPrefix("["), rawCategory.hasSuffix("]"),
                          nonEmpty(String(rawCategory.dropFirst().dropLast())) != nil else {
                        throw invalid("QIF", "Transaction at line \(record.line) has an invalid transfer account.")
                    }
                }
                let destination = rawCategory.hasPrefix("[") && rawCategory.hasSuffix("]")
                    ? String(rawCategory.dropFirst().dropLast()) : ""
                let categories = destination.isEmpty
                    ? rawCategory.split(separator: ":", maxSplits: 1).map(String.init) : []
                let category = categories.last ?? ""
                let parent = categories.count == 2 ? categories[0] : ""
                var comments = [record.fields["P"] ?? "", record.fields["M"] ?? "", part.memo].filter { !$0.isEmpty }
                if let reference = record.fields["N"], !reference.isEmpty { comments.append("Reference: " + reference) }
                if classification.count == 2 { comments.append("Class: " + classification[1]) }
                var from = record.wallet
                var to = destination
                if !destination.isEmpty, splitAmount > 0 {
                    from = destination
                    to = record.wallet
                }
                guard destination.isEmpty || (!destination.isEmpty && from != to) else {
                    throw invalid("QIF", "Transaction at line \(record.line) transfers to the same account.")
                }
                try checkRowCount(table.count + 1, format: "QIF", limits: limits)
                table.append([
                    dates[index], NSDecimalNumber(decimal: splitAmount).stringValue,
                    defaults.currency.code, from, to, category, parent,
                    parent.isEmpty ? "" : category, comments.joined(separator: "\n"), record.fields["P"] ?? "",
                ])
                lines.append(record.line)
            }
            guard splitTotal == amount else {
                throw invalid("QIF", "Split amounts at line \(record.line) do not add up to the transaction total.")
            }
        }
        var plan = try strictTablePlan(table, headers: headers, format: "QIF", defaults: defaults, limits: limits)
        for index in plan.rows.indices { plan.rows[index].line = lines[index] }
        return plan
    }

    private static func qifDateText(_ source: String) -> String {
        let value = source.trimmingCharacters(in: .whitespaces)
        let pattern = "^([0-9]{1,2})\\s*([/.-])\\s*([0-9]{1,2})\\s*([/'’.-])\\s*([0-9]{1,4})$"
        guard let expression = try? NSRegularExpression(pattern: pattern),
              let match = expression.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) else { return value }
        func group(_ number: Int) -> String {
            Range(match.range(at: number), in: value).map { String(value[$0]) } ?? ""
        }
        guard let rawYear = Int(group(5)) else { return value }
        let year: Int
        if group(5).count == 4 { year = rawYear }
        else if ["'", "’"].contains(group(4)) { year = 2000 + rawYear }
        else { year = rawYear < 70 ? 2000 + rawYear : 1900 + rawYear }
        return "\(group(1))\(group(2))\(group(3))\(group(2))\(year)"
    }

    // MARK: Shared validation

    private static func strictTablePlan(
        _ rows: [[String]], headers: [String], format: String,
        defaults: ImportDefaults, limits: TransactionImporter.Limits
    ) throws -> ImportPlan {
        let plan = try TransactionImporter.parse(tableRows: [headers] + rows, defaults: defaults, limits: limits)
        if let problem = plan.problems.first {
            throw invalid(format, "Record \(max(1, problem.line - 1)): \(problem.reason).")
        }
        guard plan.rows.count == rows.count else {
            let importedLines = Set(plan.rows.map(\.line))
            let missing = rows.indices.first { !importedLines.contains($0 + 2) } ?? 0
            throw invalid(format, "Record \(missing + 1) has no valid date or amount.")
        }
        return plan
    }

    private static func exactMoney(
        _ amount: Decimal, currency: Currency, format: String, context: String
    ) throws -> Money {
        guard let money = Money(validating: abs(amount), currency: currency),
              money.amountMinor != Int.min else {
            throw invalid(format, "\(context) has an amount outside the supported range.")
        }
        guard money.decimalValue == abs(amount) else {
            throw invalid(format, "\(context) has more fractional digits than \(currency.code) supports.")
        }
        return money
    }

    private static func exactDecimal(_ text: String) -> Decimal? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.range(of: "^[+-]?[0-9]+(?:\\.[0-9]+)?(?:[eE][+-]?[0-9]+)?$", options: .regularExpression) != nil else { return nil }
        return Decimal(string: value, locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func exactInteger(_ value: Decimal) -> Int? {
        guard !value.isNaN else { return nil }
        var input = value
        var rounded = Decimal()
        NSDecimalRound(&rounded, &input, 0, .plain)
        let number = NSDecimalNumber(decimal: value)
        guard rounded == value,
              number.compare(NSDecimalNumber(value: Int64.min)) != .orderedAscending,
              number.compare(NSDecimalNumber(value: Int64.max)) != .orderedDescending else { return nil }
        return number.intValue
    }

    private static func powerOfTen(_ exponent: Int) -> Decimal {
        (0..<exponent).reduce(Decimal(1)) { value, _ in value * 10 }
    }

    private static func decodedEntities(_ source: String, format: String) throws -> String {
        var output = ""
        var position = source.startIndex
        while let ampersand = source[position...].firstIndex(of: "&") {
            output += source[position..<ampersand]
            guard let semicolon = source[ampersand...].firstIndex(of: ";"),
                  source.distance(from: ampersand, to: semicolon) <= 16 else {
                throw invalid(format, "An entity reference is invalid or unclosed.")
            }
            let name = String(source[source.index(after: ampersand)..<semicolon])
            let character: String?
            switch name {
            case "amp": character = "&"
            case "lt": character = "<"
            case "gt": character = ">"
            case "quot": character = "\""
            case "apos": character = "'"
            default:
                let number: UInt32?
                if name.hasPrefix("#x") { number = UInt32(name.dropFirst(2), radix: 16) }
                else if name.hasPrefix("#") { number = UInt32(name.dropFirst()) }
                else { number = nil }
                character = number.flatMap(UnicodeScalar.init).map(String.init)
            }
            guard let character else { throw invalid(format, "Unrecognized entity &\(name);.") }
            output += character
            position = source.index(after: semicolon)
        }
        output += source[position...]
        return output
    }

    private static func checkRowCount(_ count: Int, format: String, limits: TransactionImporter.Limits) throws {
        guard count < limits.maxRows else {
            throw ImportResourceError.limitExceeded("The \(format) has too many transactions.")
        }
    }

    private static func identityKey(_ format: String, _ parts: [String]) -> String {
        // Length prefixes avoid collisions when bank identifiers contain |.
        format + ":" + parts.map { "\($0.utf8.count):\($0)" }.joined()
    }

    private static func isoDate(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    private static func normalized(_ value: String) -> String {
        TransactionImporter.normalizeHeader(value)
    }

    private static func nonEmpty(_ value: String) -> String? {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    private static func invalid(_ format: String, _ detail: String) -> ImportError {
        .malformed(format: format, detail: detail)
    }
}

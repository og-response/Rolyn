import Foundation

enum ApplePayCaptureSource: String, Codable, Sendable, CaseIterable {
    case transaction, walletNotification, bank, bankMessage

    var isBank: Bool { self == .bank || self == .bankMessage }
}

struct ApplePayCaptureLedger {
    static let pairingWindow: TimeInterval = 15 * 60
    static let duplicateWindow: TimeInterval = 60
    private static let key = "applepay.recentCaptures.v1"
    private static let capacity = 50

    private struct SourceReport: Codable {
        let source: ApplePayCaptureSource
        let date: Date
        let merchant: String
        let currencyCode: String?
        let card: String?
    }

    private struct Entry: Codable {
        let id: UUID
        let fingerprint: String
        var sources: [ApplePayCaptureSource]
        let date: Date
        var currencyCode: String?
        var card: String?
        var reports: [SourceReport]?

        enum CodingKeys: String, CodingKey {
            case id, fingerprint, sources, date, currencyCode, card, reports
        }

        private enum LegacyKeys: String, CodingKey {
            case source
        }

        init(id: UUID, fingerprint: String, sources: [ApplePayCaptureSource], date: Date, currencyCode: String?, card: String?,
             reports: [SourceReport]? = nil) {
            self.id = id
            self.fingerprint = fingerprint
            self.sources = sources
            self.date = date
            self.currencyCode = currencyCode
            self.card = card
            self.reports = reports
        }

        var sourceReports: [SourceReport] {
            if let reports { return reports }
            return sources.prefix(1).map {
                SourceReport(source: $0, date: date, merchant: ApplePayCaptureLedger.split(fingerprint).merchant,
                             currencyCode: currencyCode, card: card)
            }
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(UUID.self, forKey: .id)
            fingerprint = try container.decode(String.self, forKey: .fingerprint)
            if let sources = try container.decodeIfPresent([ApplePayCaptureSource].self, forKey: .sources) {
                self.sources = sources
            } else {
                let legacy = try decoder.container(keyedBy: LegacyKeys.self)
                sources = [try legacy.decode(ApplePayCaptureSource.self, forKey: .source)]
            }
            date = try container.decode(Date.self, forKey: .date)
            currencyCode = try container.decodeIfPresent(String.self, forKey: .currencyCode)
            card = try container.decodeIfPresent(String.self, forKey: .card)
            reports = try container.decodeIfPresent([SourceReport].self, forKey: .reports)
        }
    }

    private struct Report {
        let amount: String
        let merchant: String
        let source: ApplePayCaptureSource
        let currencyCode: String?
        let card: String?

        var fingerprint: String { "\(amount)|\(merchant)" }
    }

    var defaults: UserDefaults = AppGroup.defaults

    func claim(
        amount: Decimal, merchant: String, source: ApplePayCaptureSource,
        currencyCode: String? = nil, card: String? = nil, at date: Date = Date(),
        message: BankCapture.Message? = nil
    ) -> UUID? {
        let report = Report(
            amount: "\(amount)",
            merchant: MerchantNormalizer().normalize(merchant),
            source: source,
            currencyCode: Self.normalizedCurrency(currencyCode),
            card: ApplePayCardIdentity.normalized(card)
        )
        var entries = load().filter { abs(date.timeIntervalSince($0.date)) < Self.pairingWindow }
        if let repeated = entries.first(where: { message?.entries.contains($0.id) != true && Self.repeats($0, report, at: date) }) {
            message?.entries.insert(repeated.id)
            return nil
        }
        let arrival = SourceReport(source: source, date: date, merchant: report.merchant,
                                   currencyCode: report.currencyCode, card: report.card)
        if let index = entries.firstIndex(where: { Self.pairs($0, with: report) }) {
            entries[index].reports = entries[index].sourceReports + [arrival]
            entries[index].sources.append(source)
            if !source.isBank { entries[index].card = report.card }
            if entries[index].currencyCode == nil { entries[index].currencyCode = report.currencyCode }
            message?.entries.insert(entries[index].id)
            save(entries)
            return nil
        }
        let entry = Entry(id: UUID(), fingerprint: report.fingerprint, sources: [source], date: date,
                          currencyCode: report.currencyCode, card: source.isBank ? nil : report.card,
                          reports: [arrival])
        message?.entries.insert(entry.id)
        save(Array((entries + [entry]).suffix(Self.capacity)))
        return entry.id
    }

    func erase() {
        defaults.removeObject(forKey: Self.key)
    }

    func release(_ id: UUID) {
        save(load().filter { $0.id != id })
    }

    private static func repeats(_ entry: Entry, _ report: Report, at date: Date) -> Bool {
        guard split(entry.fingerprint).amount == report.amount else { return false }
        return entry.sourceReports.contains { stored in
            stored.source == report.source
                && abs(date.timeIntervalSince(stored.date)) <= duplicateWindow
                && sameMerchantAndCard(stored, report)
        }
    }

    private static func sameMerchantAndCard(_ stored: SourceReport, _ report: Report) -> Bool {
        guard stored.currencyCode == report.currencyCode else { return false }
        if report.source.isBank {
            return stored.merchant == report.merchant
                || !MerchantWords.significant(in: stored.merchant).isDisjoint(with: MerchantWords.significant(in: report.merchant))
        }
        return stored.merchant == report.merchant && stored.card == report.card
    }

    private static func pairs(_ entry: Entry, with report: Report) -> Bool {
        guard !entry.sources.contains(report.source) else { return false }
        let entryHasApple = entry.sources.contains { !$0.isBank }
        let bankInvolved = report.source.isBank || entry.sources.contains(where: \.isBank)
        let bankAgainstApple = bankInvolved && (!report.source.isBank || entryHasApple)
        guard currenciesAgree(entry.currencyCode, report.currencyCode, bankAgainstApple: bankAgainstApple) else { return false }
        if !report.source.isBank, entryHasApple, entry.card != report.card { return false }
        guard bankInvolved else { return entry.fingerprint == report.fingerprint }
        let (entryAmount, entryMerchant) = split(entry.fingerprint)
        return entryAmount == report.amount && !MerchantWords.significant(in: entryMerchant).isDisjoint(with: MerchantWords.significant(in: report.merchant))
    }

    private static func currenciesAgree(_ entry: String?, _ report: String?, bankAgainstApple: Bool) -> Bool {
        entry == report || (bankAgainstApple && (entry == nil || report == nil))
    }

    private static func split(_ fingerprint: String) -> (amount: String, merchant: String) {
        let parts = fingerprint.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
        return (String(parts.first ?? ""), parts.count > 1 ? String(parts[1]) : "")
    }

    private static func normalizedCurrency(_ rawValue: String?) -> String? {
        let value = rawValue?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? ""
        return value.isEmpty ? nil : value
    }

    private func load() -> [Entry] {
        (try? SecureStorage.getEncryptedThrowing([Entry].self, forKey: Self.key, defaults: defaults)) ?? []
    }

    private func save(_ entries: [Entry]) {
        guard !entries.isEmpty else { defaults.removeObject(forKey: Self.key); return }
        try? SecureStorage.setEncryptedThrowing(entries, forKey: Self.key, defaults: defaults)
    }
}

@MainActor
struct BankCapture {
    struct Duplicate: Error, CustomStringConvertible {
        var description: String { "already saved" }
    }

    struct Queued: Error, CustomStringConvertible {
        var description: String { "received, will be saved when Rolyn opens" }
    }

    typealias Enqueue = @MainActor (OlynRequest.Expense, Date) throws -> Void

    final class Message {
        var entries: Set<UUID> = []
    }

    static let unnamedTitle = "Bank"

    let ledger: ApplePayCaptureLedger
    let source: ApplePayCaptureSource
    let message: Message?
    let enqueue: Enqueue?

    init(ledger: ApplePayCaptureLedger = .init(), source: ApplePayCaptureSource = .bank, message: Message? = nil, enqueue: Enqueue? = nil) {
        self.ledger = ledger
        self.source = source
        self.message = message
        self.enqueue = enqueue
    }

    static func live(source: ApplePayCaptureSource, settings: AppSettings, message: Message? = nil) -> Self {
        Self(source: source, message: message, enqueue: { expense, date in
            try PendingApplePayQueue.append(
                amount: expense.money.decimalValue,
                currencyCode: expense.currencyGiven ? expense.money.currency.code : "",
                merchant: expense.title == unnamedTitle ? "" : expense.title,
                card: "",
                date: date,
                routing: ApplePayRoutingSnapshot(
                    preferences: ApplePayRoutingPreferences(
                        workspaceId: settings.selectedWorkspaceId,
                        selectedAccountId: settings.selectedAccountId,
                        walletDestination: try WalletRoutingStore.loadThrowing()
                    ),
                    cardRule: nil
                ),
                source: source
            )
        })
    }

    func save(
        _ expense: OlynRequest.Expense,
        using save: (OlynRequest.Expense) async throws -> OlynExpenseReceipt
    ) async throws -> OlynExpenseReceipt {
        guard !expense.isIncome else { return try await save(expense) }
        let merchant = expense.title == Self.unnamedTitle ? "" : expense.title
        let arrived = Date()
        return try await CaptureGate.run {
            guard let claim = ledger.claim(
                amount: expense.money.decimalValue, merchant: merchant, source: source,
                currencyCode: expense.currencyGiven ? expense.money.currency.code : nil, at: arrived, message: message
            ) else { throw Duplicate() }
            let received = Date()
            do {
                return try await save(expense)
            } catch {
                guard let enqueue, !(error is OlynExpenseError) else {
                    ledger.release(claim)
                    throw error
                }
                do {
                    try enqueue(expense, Calendar.current.date(byAdding: .day, value: -expense.daysAgo, to: received) ?? received)
                } catch {
                    ledger.release(claim)
                    throw error
                }
                throw Queued()
            }
        }
    }
}

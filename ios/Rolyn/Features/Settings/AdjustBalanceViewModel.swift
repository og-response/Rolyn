import Foundation
import Observation
import os

@MainActor
@Observable
final class AdjustBalanceViewModel {
    let account: Account
    let editing: Transaction?
    var engine: CalculatorEngine { didSet { hasTypedAmount = true } }
    var isNegative = false { didSet { hasTypedAmount = true } }
    var note: String
    var day: Date {
        didSet {
            guard !calendar.isDate(day, inSameDayAs: oldValue) else { return }
            recordedMinor = nil
        }
    }
    private(set) var recordedMinor: Int?
    private(set) var errorMessage: String?
    private(set) var isSaving = false

    private var hasTypedAmount = false
    private let deps: AppDependencies
    private let calendar: Calendar
    private static let log = Logger(subsystem: "com.ostinos.rolyn", category: "AdjustBalance")

    init(deps: AppDependencies, account: Account, editing: Transaction? = nil, calendar: Calendar = .current) {
        self.deps = deps
        self.account = account
        self.editing = editing
        self.calendar = calendar
        self.note = editing?.comment ?? ""
        self.day = editing?.date ?? deps.clock.now
        self.engine = CalculatorEngine()
    }

    var latestDay: Date { deps.clock.now }
    var decimalSeparator: String { CalculatorEngine.decimalSeparator(for: account.currency) }
    var currencySymbol: String { CurrencyCatalog.symbol(for: account.currency) }
    var amountText: String { engine.displayText(decimal: decimalSeparator) }

    var recordedText: String {
        recordedMinor.map { Formatters.money(minor: $0, currency: account.currency) } ?? "—"
    }

    var actualMinor: Int? {
        guard let money = Money(validating: engine.committedValue, currency: account.currency),
              money.amountMinor >= 0 else { return nil }
        return isNegative ? -money.amountMinor : money.amountMinor
    }

    var differenceMinor: Int? {
        guard let recordedMinor, let actualMinor else { return nil }
        let (difference, overflow) = actualMinor.subtractingReportingOverflow(recordedMinor)
        return overflow ? nil : difference
    }

    var differenceText: String? {
        guard let differenceMinor, differenceMinor != 0 else { return nil }
        return Formatters.money(minor: differenceMinor, currency: account.currency, forceSign: true)
    }

    var canSave: Bool {
        guard !isSaving, let differenceMinor else { return false }
        return differenceMinor != 0
    }

    func load() async {
        do {
            try await deps.bootstrap()
            let dayEnd = calendar.dateInterval(of: .day, for: day)?.end ?? day
            async let balances = deps.transactions.balancesByAccount(accountIds: [account.id])
            async let later = deps.transactions.inRange(dayEnd...Date.distantFuture, accountIds: [account.id])
            let requestedDay = day
            let (current, laterTransactions) = try await (balances, later)
            guard requestedDay == day, !Task.isCancelled else { return }
            var affecting = laterTransactions
            if let editing, !affecting.contains(where: { $0.id == editing.id }) { affecting.append(editing) }
            let recorded = BalanceAdjustment.recordedBalance(
                currentMinor: current[account.id] ?? account.initialBalance.amountMinor,
                transactions: affecting,
                accountId: account.id,
                through: day,
                excluding: editing?.id,
                calendar: calendar
            )
            recordedMinor = recorded
            errorMessage = nil
            if !hasTypedAmount { showStartingAmount(recorded: recorded) }
        } catch {
            Self.log.error("adjust balance load failed: \(String(describing: error))")
            errorMessage = "Couldn't read this account's balance."
        }
    }

    func save() async -> Transaction? {
        guard canSave, let differenceMinor else { return nil }
        isSaving = true
        defer { isSaving = false }
        let entry = BalanceAdjustment.entry(
            id: editing?.id ?? UUID(),
            account: account,
            differenceMinor: differenceMinor,
            date: BalanceAdjustment.entryDate(
                for: day, now: deps.clock.now, original: editing?.date, calendar: calendar
            ),
            note: note
        )
        do {
            try await deps.edits.save([entry])
            return entry
        } catch {
            Self.log.error("adjust balance save failed: \(String(describing: error))")
            errorMessage = "Couldn't save the adjustment. Please try again."
            return nil
        }
    }

    private func showStartingAmount(recorded: Int) {
        let shown = Money.saturatedAdd(recorded, editing?.money.amountMinor ?? 0)
        engine = CalculatorEngine(magnitudeOf: Money(amountMinor: shown, currency: account.currency))
        isNegative = shown < 0
        hasTypedAmount = false
    }
}

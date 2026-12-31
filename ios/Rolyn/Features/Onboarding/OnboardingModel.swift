import Foundation
import Observation

@MainActor
@Observable
final class OnboardingModel {
    enum Step: String, CaseIterable {
        case welcome, balance, payday, bills, ready

        static let questions: [Step] = [.balance, .payday, .bills]
    }

    private(set) var step: Step
    private(set) var movesForward = true
    private(set) var isSaving = false
    private(set) var hasRecords = false
    var saveFailed = false
    var draft: OnboardingDraft { didSet { draft.store(in: defaults) } }

    let settings: AppSettings
    let deps: AppDependencies
    private let defaults: UserDefaults
    private let calendar: Calendar

    init(
        deps: AppDependencies? = nil,
        settings: AppSettings? = nil,
        defaults: UserDefaults = .standard,
        calendar: Calendar = .current
    ) {
        self.deps = deps ?? .shared
        self.settings = settings ?? .shared
        self.defaults = defaults
        self.calendar = calendar
        step = Step(rawValue: defaults.string(forKey: OnboardingGate.stepKey) ?? "") ?? .welcome
        draft = OnboardingDraft.load(from: defaults)
    }

    var now: Date { deps.clock.now }

    var preview: OnboardingPreview? {
        OnboardingPreview(
            draft: draft, currency: settings.mainCurrency, periodSettings: settings.periodSettings,
            now: now, calendar: calendar
        )
    }

    var canContinue: Bool {
        switch step {
        case .welcome, .bills, .ready: true
        case .balance: draft.balance > 0
        case .payday: draft.paydayDay != nil
        }
    }

    func checkRecords() async {
        guard step == .welcome, let scope = try? await deps.activeScope(),
              let hasPlaceholder = try? await placeholder(in: scope) != nil else { return }
        hasRecords = !hasPlaceholder
    }

    func next() async {
        switch step {
        case .welcome: go(to: .balance)
        case .balance: go(to: .payday)
        case .payday: go(to: .bills)
        case .bills: await save()
        case .ready: break
        }
    }

    func skip() async {
        switch step {
        case .welcome, .balance:
            draft.balance = 0
            draft.paydayDay = nil
            draft.bills = []
            await save()
        case .payday:
            draft.paydayDay = nil
            go(to: .bills)
        case .bills:
            draft.bills = []
            await save()
        case .ready: break
        }
    }

    func back() {
        switch step {
        case .welcome, .ready: break
        case .balance: go(to: .welcome, forward: false)
        case .payday: go(to: .balance, forward: false)
        case .bills: go(to: .payday, forward: false)
        }
    }

    func editBalance() { go(to: .balance, forward: false) }

    func leaveUnsaved() {
        draft = OnboardingDraft()
        go(to: .ready)
    }

    func setReminders(_ isOn: Bool) async -> Bool {
        settings.paymentReminders = isOn ? await PaymentReminderScheduler.requestAuthorization() : false
        return settings.paymentReminders == isOn
    }

    func finish() { OnboardingGate.markCompleted(defaults: defaults) }

    private func go(to next: Step, forward: Bool = true) {
        movesForward = forward
        step = next
        defaults.set(next.rawValue, forKey: OnboardingGate.stepKey)
    }

    func save() async {
        guard !isSaving else { return }
        isSaving = true
        defer { isSaving = false }
        do {
            try await saveDraft()
            go(to: .ready)
        } catch {
            saveFailed = true
        }
    }

    private func saveDraft() async throws {
        let scope = try await deps.activeScope()
        if let payday = draft.paydayDay { settings.startDayOfMonth = payday }
        guard let placeholder = try await placeholder(in: scope) else { return }
        guard let account = draft.account(replacing: placeholder, currency: settings.mainCurrency) else {
            throw CocoaError(.formatting)
        }
        for bill in draft.subscriptions(currency: settings.mainCurrency, now: now, calendar: calendar) {
            try await deps.subscriptions.saveSubscription(bill, workspaceId: scope.workspace.id)
        }
        try await deps.accounts.save(account)
        draft.isSaved = draft.balance > 0
        deps.noteDataChanged()
        await PaymentReminderScheduler.refresh(deps: deps)
    }

    private func placeholder(in scope: AppDependencies.WorkspaceScope) async throws -> Account? {
        guard scope.accounts.count == 1, let account = scope.accounts.first, account.isUntouchedPlaceholder,
              try await deps.accounts.transactionCount(accountId: account.id) == 0
        else { return nil }
        return account
    }
}

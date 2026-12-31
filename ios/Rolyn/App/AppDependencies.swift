import Foundation
import Observation
import SwiftData
import CoreData
import WidgetKit

enum UITestMode {
    static var isEnabled: Bool {
        #if DEBUG && targetEnvironment(simulator)
        ProcessInfo.processInfo.arguments.contains("--ui-testing") || DemoData.isEnabled
        #else
        false
        #endif
    }
}

@MainActor
@Observable
final class AppDependencies {
    static let shared = AppDependencies()
    struct TransactionEntryData {
        let accounts: [Account]
        let categories: [Category]
    }

    private var store: RolynStore?
    private var router: WorkspaceStoreRouter?
    private(set) var sharing: WorkspaceSharingService?
    var sharingError: String?
    @ObservationIgnored private var bootstrapTask: Task<RolynStore, Error>?
    @ObservationIgnored private var transactionEntryCache: (
        workspaceId: UUID,
        revision: UInt64,
        data: TransactionEntryData
    )?
    @ObservationIgnored private var transactionEntryRevision: UInt64 = 0
    let clock: Clock = SystemClock()

    private let inMemory: Bool

    init(inMemory: Bool = false) {
        self.inMemory = inMemory
    }

    @ObservationIgnored private(set) lazy var edits = TransactionEdits(deps: self)

    func logoProvider(settings injectedSettings: AppSettings? = nil) -> any LogoProvider {
        let settings = injectedSettings ?? .shared
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return DisabledLogoProvider()
        }
        return settings.brandLogoLookup ? remoteLogos : DisabledLogoProvider()
    }
    private let remoteLogos = RemoteLogoProvider()

    func iconSuggester() -> any IconSuggesting { localIcons }
    private let localIcons = LocalIconSuggester()

    func warmBrandLogosIfEnabled(settings injectedSettings: AppSettings? = nil) async {
        let settings = injectedSettings ?? .shared
        guard settings.brandLogoLookup,
              ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
        else { return }
        let brands = BrandCatalog.groups.flatMap(\.brands)
        await remoteLogos.warmKnownBrands(brands)
    }

    var transactions: any TransactionStore { requireStore() }
    var workspaces: any WorkspaceStore { requireStore() }
    var accounts: any AccountStore { requireStore() }
    var categories: any CategoryStore { requireStore() }
    var recurringRules: any RecurringRuleStore { requireStore() }
    var budgets: any BudgetStore { requireStore() }
    var merchants: any MerchantStore { requireStore() }
    var subscriptions: any SubscriptionStore { requireStore() }
    var goals: any GoalStore { requireStore() }
    var quickTemplates: any QuickTemplateStore { requireStore() }
    var imports: any ImportStore { requireStore() }
    var isStoreReady: Bool { store != nil }

    struct WorkspaceScope: Sendable {
        let workspace: Workspace
        let allWorkspaces: [Workspace]
        let accounts: [Account]
        let selectedAccountId: UUID?

        var accountIds: [UUID] { selectedAccountId.map { [$0] } ?? accounts.map(\.id) }
        var selectedAccount: Account? { accounts.first { $0.id == selectedAccountId } }
        var anchorAccount: Account? {
            selectedAccount ?? accounts.first(where: \.isMain) ?? accounts.first
        }
    }

    func activeScope(settings injectedSettings: AppSettings? = nil) async throws -> WorkspaceScope {
        let settings = injectedSettings ?? .shared
        try await bootstrap()
        async let workspacesRequest = workspaces.all()
        async let accountsRequest = accounts.all(workspaceId: nil)
        let (allWorkspaces, allAccounts) = try await (workspacesRequest, accountsRequest)

        guard let workspace = allWorkspaces.first(where: { $0.id == settings.selectedWorkspaceId })
            ?? allWorkspaces.first
        else { throw StoreError.notReady }
        if settings.selectedWorkspaceId != workspace.id {
            settings.selectedWorkspaceId = workspace.id
        }

        let accounts = allAccounts.filter { $0.workspaceId == workspace.id }
        let selectedId: UUID? = settings.homeShowsAllAccounts
            ? nil
            : settings.selectedAccountId.flatMap { saved in
                accounts.contains { $0.id == saved } ? saved : nil
            } ?? accounts.first(where: \.isMain)?.id ?? accounts.first?.id
        if !settings.homeShowsAllAccounts, settings.selectedAccountId != selectedId {
            settings.selectedAccountId = selectedId
        }

        return WorkspaceScope(
            workspace: workspace,
            allWorkspaces: allWorkspaces,
            accounts: accounts,
            selectedAccountId: selectedId
        )
    }

    func primeTransactionEntryData(
        workspaceId: UUID,
        accounts: [Account],
        categories: [Category]
    ) {
        transactionEntryCache = (
            workspaceId,
            transactionEntryRevision,
            TransactionEntryData(accounts: accounts, categories: categories)
        )
    }

    func cachedTransactionEntryData(workspaceId: UUID?) -> TransactionEntryData? {
        guard let cache = transactionEntryCache, cache.revision == transactionEntryRevision,
              cache.workspaceId == workspaceId else { return nil }
        return cache.data
    }

    func transactionEntryData(
        settings injectedSettings: AppSettings? = nil
    ) async throws -> TransactionEntryData {
        let settings = injectedSettings ?? .shared
        let scope = try await activeScope(settings: settings)
        if let cache = transactionEntryCache,
           cache.workspaceId == scope.workspace.id,
           cache.revision == transactionEntryRevision {
            return cache.data
        }
        let result = try await TransactionEntryData(
            accounts: scope.accounts,
            categories: categories.all(workspaceId: scope.workspace.id)
        )
        transactionEntryCache = (scope.workspace.id, transactionEntryRevision, result)
        return result
    }

    func invalidateTransactionEntryData() {
        transactionEntryRevision &+= 1
        transactionEntryCache = nil
    }

    @discardableResult
    func bootstrap() async throws -> RolynStore {
        if let store { return store }
        if let bootstrapTask { return try await bootstrapTask.value }

        let inMemory = inMemory || UITestMode.isEnabled || NSClassFromString("XCTestCase") != nil
            || Bundle.allBundles.contains { $0.bundleURL.pathExtension == "xctest" }
            || ProcessInfo.processInfo.environment.keys.contains { $0.hasPrefix("XCTest") }
        let now = clock.now
        let storeTask = Task<RolynStore, Error> { [self] in
            let (container, cloudKit) = try await Task.detached(priority: .userInitiated) {
                if inMemory || !DataStack.cloudServicesEnabled {
                    return (try DataStack.makeContainer(inMemory: inMemory, cloudKit: false), false)
                }
                do {
                    return (try DataStack.makeContainer(inMemory: false, cloudKit: true), true)
                } catch {
                    return (try DataStack.makeContainer(inMemory: false, cloudKit: false), false)
                }
            }.value
            LaunchMetrics.mark("container ready")
            let newStore = RolynStore(modelContainer: container)
            isCloudSyncEnabled = cloudKit
            if cloudKit {
                startCloudKitObserver()
                if !(try await newStore.hasAnyAccounts()) {
                    await waitForInitialCloudImport()
                }
            }
            try await newStore.seedIfNeeded()
            #if DEBUG
            if inMemory, DemoData.isEnabled { try await DemoData.fill(newStore, now: now) }
            #endif
            LaunchMetrics.mark("seed done")
            if cloudKit, didReceiveCloudImport {
                try await newStore.reconcileAfterRemoteChange()
            }
            try await newStore.runRecurring(asOf: now)
            LaunchMetrics.mark("recurring done")
            if !inMemory, !UserDefaults.standard.bool(forKey: "subscriptions.workspaceMigration.v1") {
                try await newStore.migrateLegacySubscriptions(SubscriptionsViewModel.loadPersisted())
                UserDefaults.standard.set(true, forKey: "subscriptions.workspaceMigration.v1")
            }
            let router = WorkspaceStoreRouter(personal: newStore)
            self.router = router
            if !inMemory && DataStack.cloudServicesEnabled {
                let sharing = WorkspaceSharingService(personal: newStore, router: router)
                self.sharing = sharing
                sharing.didChange = { [weak self] in self?.noteSharedChange() }
                do { try await sharing.restore() }
                catch { sharingError = error.localizedDescription }
                connectSharing(service: sharing)
                Task { await sharing.refresh() }
            }
            store = newStore
            return newStore
        }
        bootstrapTask = storeTask
        do {
            let result = try await storeTask.value
            bootstrapTask = nil
            return result
        } catch {
            bootstrapTask = nil
            throw error
        }
    }

    @ObservationIgnored private var isDrainingApplePay = false
    @ObservationIgnored private(set) var isErasing = false
    @ObservationIgnored private var quickImports = 0
    @ObservationIgnored private var sharingInbox: SharingInvitationInbox?

    func connectSharing(service: WorkspaceSharingService, inbox injectedInbox: SharingInvitationInbox? = nil,
                        settings injectedSettings: AppSettings? = nil) {
        let inbox = injectedInbox ?? .shared
        let settings = injectedSettings ?? .shared
        sharing = service
        sharingInbox = inbox
        service.didChange = { [weak self] in self?.noteSharedChange() }
        inbox.receive = { [weak self] invitation in
            guard let self else { throw WorkspaceSharingError.unavailable }
            guard self.beginQuickImport() else {
                throw NSError(domain: "RolynSharing", code: 2, userInfo: [NSLocalizedDescriptionKey:
                    "Data is being deleted. Retry the invitation when deletion finishes."])
            }
            defer { self.endQuickImport() }
            let workspaceID: UUID
            if let metadata = invitation.metadata { workspaceID = try await service.accept(metadata) }
            else if let url = invitation.url { workspaceID = try await service.accept(url: url) }
            else { throw WorkspaceSharingError.invalidData }
            let spaces = try await self.workspaces.all()
            guard spaces.contains(where: { $0.id == workspaceID }) else { throw WorkspaceSharingError.sharedDataPending }
            settings.selectedWorkspaceId = workspaceID
            settings.selectedAccountId = nil
            self.sharingError = nil
            self.noteDataChanged()
        }
    }

    func beginQuickImport() -> Bool {
        guard !isErasing else { return false }
        quickImports += 1
        return true
    }

    func endQuickImport() { quickImports -= 1 }
    @ObservationIgnored private var remoteReconcileTask: Task<Void, Never>?
    @ObservationIgnored private var cloudImportWaiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var didReceiveCloudImport = false
    @ObservationIgnored private var cloudKitObserver: NSObjectProtocol?

    private(set) var isCloudSyncEnabled = false
    private(set) var dataRevision: UInt64 = 0
    private(set) var exchangeRates = ExchangeRateTable.empty
    @ObservationIgnored private lazy var rateStore = ExchangeRateStore()

    func totalRates(settings injectedSettings: AppSettings? = nil) -> ExchangeRateTable {
        (injectedSettings ?? .shared).convertsCurrencies ? exchangeRates : .empty
    }

    func useExchangeRates(_ table: ExchangeRateTable) {
        guard exchangeRates != table else { return }
        exchangeRates = table
        dataRevision &+= 1
    }

    func refreshExchangeRates(for accounts: [Account], including extra: Set<String> = []) async {
        let codes = Set(accounts.map(\.currency.code)).union(extra)
        guard codes.count > 1, isStoreReady else { return }
        #if DEBUG
        if UITestMode.isEnabled {
            useExchangeRates(.sample(now: clock.now))
            return
        }
        #endif
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        useExchangeRates(await rateStore.table)
        let bounds = try? await transactions.dateBounds(accountIds: accounts.map(\.id))
        if await rateStore.update(codes: codes, since: bounds?.lowerBound, now: clock.now) {
            useExchangeRates(await rateStore.table)
        }
    }

    func drainPendingApplePayEntries(
        settings injectedSettings: AppSettings? = nil,
        queueDefaults: UserDefaults = AppGroup.defaults,
        guesser: MerchantCategoryGuesser = .onDevice
    ) async {
        let settings = injectedSettings ?? .shared
        guard !isDrainingApplePay, !isErasing else { return }
        isDrainingApplePay = true
        defer { isDrainingApplePay = false }

        do {
            var pending = try PendingApplePayQueue.load(defaults: queueDefaults)
            guard !pending.isEmpty else { return }
            for index in pending.indices where pending[index].id == nil { pending[index].id = UUID() }
            try PendingApplePayQueue.save(pending, defaults: queueDefaults)
            try await bootstrap()
            let pool: [Account] = try await accounts.all(workspaceId: nil)
            guard !pool.isEmpty else { return }
            let spaces: [Workspace] = try await workspaces.all()
            let fallbackWorkspace = spaces.first(where: { $0.id == settings.selectedWorkspaceId })?.id
                ?? spaces.first?.id

            var acknowledged = Set<UUID>()
            for entry in pending {
                guard let entryId = entry.id else { continue }
                guard let amount = Decimal(string: entry.amount) else {
                    acknowledged.insert(entryId)
                    continue
                }
                guard let routing = try? pendingApplePayRouting(
                    entry, accounts: pool, fallbackWorkspace: fallbackWorkspace,
                    fallbackAccount: settings.selectedAccountId, defaults: queueDefaults
                ) else { continue }
                guard let (account, cardRule) = ApplePayLogger.resolveAccount(
                    currencyCode: entry.currencyCode, accounts: pool, routing: routing
                ) else {
                    continue
                }
                guard let categoryList = try? await categories.all(workspaceId: account.workspaceId) else { continue }
                let rules = (try? await merchants.allMerchantCategoryRules(workspaceId: account.workspaceId)) ?? []
                let history = await ApplePayLogger.history(from: transactions, accounts: pool, workspaceId: account.workspaceId)
                guard let draft = await ApplePayLogger.draft(
                    amount: amount,
                    merchant: entry.merchant,
                    date: entry.date,
                    account: account,
                    cardRule: cardRule,
                    categories: categoryList,
                    rules: rules,
                    history: history,
                    guesser: guesser
                ) else {
                    acknowledged.insert(entryId)
                    continue
                } // unparseable/zero — drop rather than retry forever
                do {
                    try await transactions.save(draft.transaction.withIdentity(entryId))
                    if draft.transaction.needsReview { ApplePayReviewQueue.shared.enqueue(entryId) }
                    ApplePayAutomationStatus.record(.saved, source: entry.source, defaults: queueDefaults)
                    acknowledged.insert(entryId)
                }
                catch { continue } // transient — keep for next launch
            }

            try PendingApplePayQueue.acknowledge(ids: acknowledged, defaults: queueDefaults)
            if !acknowledged.isEmpty { noteDataChanged() }
        } catch {
        }
    }

    private func pendingApplePayRouting(
        _ entry: PendingApplePayEntry, accounts: [Account],
        fallbackWorkspace: UUID?, fallbackAccount: UUID?, defaults: UserDefaults
    ) throws -> ApplePayRoutingSnapshot {
        var routing: ApplePayRoutingSnapshot
        if let captured = entry.routing {
            routing = captured
        } else {
            routing = ApplePayRoutingSnapshot(
                preferences: ApplePayRoutingPreferences(
                    workspaceId: entry.workspaceId ?? fallbackWorkspace,
                    selectedAccountId: entry.accountId ?? fallbackAccount
                ), cardRule: try CardRuleStore.ruleThrowing(for: entry.card, defaults: defaults)
            )
        }
        if routing.preferences.walletDestinationLookupPending == true {
            routing.preferences.walletDestination = try WalletRoutingStore.loadThrowing(defaults: defaults)
            routing.preferences.walletDestinationLookupPending = nil
        }
        if routing.cardRuleLookupPending == true {
            routing.cardRule = try CardRuleStore.ruleThrowing(for: entry.card, defaults: defaults)
            routing.cardRuleLookupPending = nil
        }
        return migratedApplePayRouting(routing, accounts: accounts)
    }

    func migratedApplePayRouting(_ routing: ApplePayRoutingSnapshot, accounts: [Account]) -> ApplePayRoutingSnapshot {
        ApplePayLogger.migratedRouting(routing, accounts: accounts, migrations: sharing?.descriptors ?? [])
    }

    func retryPendingApplePayEntries(
        settings injectedSettings: AppSettings? = nil,
        queueDefaults: UserDefaults = AppGroup.defaults,
        guesser: MerchantCategoryGuesser = .onDevice
    ) async {
        guard !isDrainingApplePay, !isErasing else { return }
        let settings = injectedSettings ?? .shared
        do {
            try await bootstrap()
            let pool: [Account] = try await accounts.all(workspaceId: nil)
            guard !isDrainingApplePay, !isErasing else { return }
            var pending = try PendingApplePayQueue.load(defaults: queueDefaults)
            if pending.contains(where: { $0.id == nil }) {
                for index in pending.indices where pending[index].id == nil { pending[index].id = UUID() }
                try PendingApplePayQueue.save(pending, defaults: queueDefaults)
            }
            var updates: [UUID: ApplePayRoutingSnapshot] = [:]
            for entry in pending {
                guard let id = entry.id else { continue }
                if let captured = try? pendingApplePayRouting(
                    entry, accounts: pool, fallbackWorkspace: settings.selectedWorkspaceId,
                    fallbackAccount: settings.selectedAccountId, defaults: queueDefaults
                ), ApplePayLogger.resolveAccount(currencyCode: entry.currencyCode, accounts: pool, routing: captured) != nil {
                    continue
                }
                do {
                    let destination = try WalletRoutingStore.loadThrowing(defaults: queueDefaults)
                    let cardRule = try CardRuleStore.ruleThrowing(for: entry.card, defaults: queueDefaults)
                    updates[id] = ApplePayRoutingSnapshot(
                        preferences: ApplePayRoutingPreferences(
                            workspaceId: settings.selectedWorkspaceId,
                            selectedAccountId: settings.selectedAccountId,
                            walletDestination: destination
                        ), cardRule: cardRule
                    )
                } catch { continue }
            }
            try PendingApplePayQueue.updateRouting(updates, defaults: queueDefaults)
        } catch { return }
        await drainPendingApplePayEntries(settings: settings, queueDefaults: queueDefaults, guesser: guesser)
    }

    func eraseAllData(settings injectedSettings: AppSettings? = nil) async throws {
        let settings = injectedSettings ?? .shared
        let store = try await bootstrap()
        if sharing?.descriptors.contains(where: { !$0.revoked }) == true { throw WorkspaceSharingError.sharedSpacesExist }
        isErasing = true
        let sharingInbox = self.sharingInbox
        sharingInbox?.beginErasing()
        defer { isErasing = false; sharingInbox?.endErasing() }
        while isDrainingApplePay || quickImports > 0 { try await Task.sleep(for: .milliseconds(50)) }
        if sharing?.descriptors.contains(where: { !$0.revoked }) == true { throw WorkspaceSharingError.sharedSpacesExist }
        let erasePersonalData: @MainActor () async throws -> Void = {
            guard QuickExpenseQueue.clear() else { throw CocoaError(.fileWriteUnknown) }
            try PendingApplePayQueue.save([])
            try sharingInbox?.erase()
            try await store.eraseAllData(includeSharedArchives: true)
        }
        if let sharing { try await sharing.eraseRecoveryData(erasingPersonalData: erasePersonalData) }
        else { try await erasePersonalData() }
        invalidateTransactionEntryData()
        settings.selectedAccountId = nil
        settings.loan = nil
        HomeSnapshotCache.clear()
        QuickDraftStore.clear()
        QuickTemplateTap.clear()
        ApplePayReviewQueue.shared.ids.forEach(ApplePayReviewQueue.shared.finish)
        CardRuleStore.erase()
        WalletRoutingStore.erase()
        ApplePayCaptureLedger().erase()
        ApplePayAutomationStatus.erase()
        LastWalletNotification.erase()
        UserDefaults.standard.removeObject(forKey: "voiceAIConsentGiven")
        OlynConnectionStore.current.remove()
        edits.forget()
        exchangeRates = .empty
        await rateStore.erase()
        await GoalReminderScheduler.refresh(deps: self)
        noteDataChanged()
    }

    func makeBackupArchive() async throws -> BackupArchive {
        try await bootstrap().makeBackupArchive(createdAt: clock.now)
    }

    func restoreBackup(_ archive: BackupArchive, settings injectedSettings: AppSettings? = nil) async throws {
        let settings = injectedSettings ?? .shared
        let store = try await bootstrap()
        if sharing?.descriptors.contains(where: { !$0.revoked }) == true { throw WorkspaceSharingError.sharedSpacesExist }
        try await store.restore(from: archive)
        try await finishRestoringBackup(settings: settings, store: store)
    }

    private func finishRestoringBackup(settings: AppSettings, store: RolynStore) async throws {
        let restoredWorkspaces: [Workspace] = try await store.all()
        if !restoredWorkspaces.contains(where: { $0.id == settings.selectedWorkspaceId }) {
            settings.selectedWorkspaceId = restoredWorkspaces.first(where: { $0.id == Workspace.defaultId })?.id
                ?? restoredWorkspaces.first?.id
        }
        settings.selectedAccountId = nil
        edits.forget()
        noteDataChanged()
    }

    func restoreBackupSafely(_ archive: BackupArchive, library: BackupLibrary? = nil) async throws {
        let store = try await bootstrap()
        if sharing?.descriptors.contains(where: { !$0.revoked }) == true { throw WorkspaceSharingError.sharedSpacesExist }
        try await store.restoreSafely(from: archive, createdAt: clock.now) { current in
            let destination: BackupLibrary
            if let library {
                destination = library
            } else {
                guard let directory = BackupLocation.device.directory() else {
                    throw CocoaError(.fileWriteUnknown)
                }
                destination = BackupLibrary(directory: directory)
            }
            try destination.save(try current.encoded(), createdAt: current.createdAt, automatic: false)
        }
        try await finishRestoringBackup(settings: .shared, store: store)
    }

    func noteDataChanged() {
        invalidateTransactionEntryData()
        HomeSnapshotCache.clear()
        dataRevision &+= 1
        WidgetCenter.shared.reloadAllTimelines()
    }

    func activeBudgets() throws -> any BudgetStore {
        try activeRouter()
    }

    func monthlyBudgets(
        workspaceId: UUID, offset: Int = 0, now: Date, settings: AppSettings
    ) async throws -> [Budget] {
        let saved = try await budgets.budgets(workspaceId: workspaceId)
        let period = settings.periodSettings
        let earliest = saved.compactMap(\.rollover?.since).min().flatMap {
            BudgetEngine.rolloverMonths(since: $0, before: offset, now: now, settings: period).first?.lowerBound
        }
        guard saved.contains(where: { $0.rollover != nil }) else { return saved }
        let categories = try await categories.all(workspaceId: workspaceId)
        let shown = StatsPeriod.thisMonth.range(offset: offset, now: now, settings: period)
        var history: [Transaction] = []
        if let earliest, earliest < shown.lowerBound {
            let accountIds = try await accounts.all(workspaceId: workspaceId).map(\.id)
            history = try await transactions.inRange(earliest...shown.lowerBound, accountIds: accountIds)
        }
        let rates = totalRates(settings: settings)
        return await Task.detached(priority: .userInitiated) { [history] in
            saved.map { budget in
                var copy = budget
                copy.carriedMinor = BudgetEngine.carriedMinor(
                    into: offset, budget: budget, transactions: history, categories: categories,
                    now: now, settings: period, rates: rates
                )
                return copy
            }
        }.value
    }

    func spendingHistory(currency: Currency, settings: AppSettings? = nil) async throws -> SpendingHistory {
        let settings = settings ?? .shared
        let scope = try await activeScope(settings: settings)
        let period = settings.periodSettings
        let now = clock.now
        let ranges = (1 - SpendingHistory.monthCount...0).map {
            StatsPeriod.thisMonth.range(offset: $0, now: now, settings: period)
        }
        guard let first = ranges.first, let last = ranges.last else { return SpendingHistory() }
        async let categoriesRequest = categories.all(workspaceId: scope.workspace.id)
        async let transactionsRequest = transactions.inRange(
            first.lowerBound...last.upperBound, accountIds: scope.accounts.map(\.id)
        )
        let (categories, transactions) = try await (categoriesRequest, transactionsRequest)
        let rates = totalRates(settings: settings)
        return await Task.detached(priority: .userInitiated) {
            SpendingHistory(
                ranges: ranges, transactions: transactions, categories: categories,
                currency: currency, calendar: period.calendar(), rates: rates
            )
        }.value
    }

    func saveBudget(
        id: UUID?, workspaceId: UUID, categoryId: UUID, limit: Money, rollsOver: Bool, settings: AppSettings
    ) async throws {
        let now = clock.now
        let current = try await monthlyBudgets(workspaceId: workspaceId, now: now, settings: settings)
            .first { $0.id == id }
        let budget = (current ?? Budget(id: id ?? UUID(), workspaceId: workspaceId, categoryId: categoryId, limit: limit))
            .edited(
                categoryId: categoryId, limit: limit, rollsOver: rollsOver,
                monthStart: StatsPeriod.thisMonth.range(now: now, settings: settings.periodSettings).lowerBound
            )
        try await activeBudgets().saveBudget(budget)
    }

    func activeImports() throws -> any ImportStore {
        try activeRouter()
    }

    private func activeRouter() throws -> WorkspaceStoreRouter {
        guard let router else { throw StoreError.notReady }
        return router
    }

    private func noteSharedChange() {
        let settings = AppSettings.shared
        if let selected = settings.selectedWorkspaceId,
           let migration = sharing?.descriptors.first(where: { $0.sourceID == selected && $0.ready && !$0.revoked }) {
            settings.selectedWorkspaceId = migration.id
            if let account = settings.selectedAccountId {
                settings.selectedAccountId = SharedIdentity.uuid("\(migration.id):\(account)")
            }
        }
        noteDataChanged()
    }

    func refreshSharing() async { await sharing?.refresh() }

    private func startCloudKitObserver() {
        guard cloudKitObserver == nil else { return }
        cloudKitObserver = NotificationCenter.default.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let event = notification.userInfo?[
                NSPersistentCloudKitContainer.eventNotificationUserInfoKey
            ] as? NSPersistentCloudKitContainer.Event else { return }
            guard event.endDate != nil, event.succeeded else { return }
            guard event.type == .import || event.type == .setup else { return }
            Task { @MainActor in
                self?.noteCloudImport()
            }
        }
    }

    private func noteCloudImport() {
        didReceiveCloudImport = true
        resumeCloudImportWaiters()
        scheduleRemoteReconcile()
    }

    private func resumeCloudImportWaiters() {
        let waiters = cloudImportWaiters
        cloudImportWaiters.removeAll()
        waiters.forEach { $0.resume() }
    }

    private func waitForInitialCloudImport() async {
        if didReceiveCloudImport { return }
        await withCheckedContinuation { continuation in
            cloudImportWaiters.append(continuation)
            Task {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                resumeCloudImportWaiters()
            }
        }
    }

    private func scheduleRemoteReconcile() {
        remoteReconcileTask?.cancel()
        remoteReconcileTask = Task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            await handleRemoteImport()
        }
    }

    private func handleRemoteImport() async {
        guard let store else { return }
        do {
            try await store.reconcileAfterRemoteChange()
            await sharing?.refresh()
            noteDataChanged()
        } catch {}
    }

    private func requireStore() -> WorkspaceStoreRouter {
        guard let router else {
            fatalError("AppDependencies: bootstrap() must complete before store access")
        }
        return router
    }
}

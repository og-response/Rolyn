import SwiftUI
import Observation

struct MainTabView: View {
    @State private var deps = AppDependencies.shared
    @State private var settings = AppSettings.shared
    @State private var route: HomeViewModel.Route?
    @State private var lock = AppLock()
    @State private var lockWindow = LockWindow()
    @State private var isPrivacyCoverVisible = false
    @State private var showsPaywall = false
    @State private var isEditingAccount = false
    @State private var applePayReviews = ApplePayReviewQueue.shared
    @State private var sharingInvitations = SharingInvitationInbox.shared
    @State private var applePayReview: ApplePayReviewRequest?
    @Namespace private var entryZoom
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack(alignment: .bottom) {
            app
            if lock.isLocked || isPrivacyCoverVisible {
                AppPrivacyCover()
                    .zIndex(20)
                    .transaction { $0.disablesAnimations = true }
            }
        }
        .sheet(item: $applePayReview, onDismiss: presentApplePayReview) { request in
            ApplePayCategoryReviewView(deps: deps, transactionId: request.id) {
                applePayReviews.finish(request.id)
                applePayReview = nil
            }
            .interactiveDismissDisabled()
        }
        .task {
            await deps.drainPendingApplePayEntries()
            applePayReviews.reload()
            presentApplePayReview()
            await AutomaticBackups.runIfDue(deps: deps)
        }
        .onChange(of: applePayReviews.ids) { _, _ in presentApplePayReview() }
        .onChange(of: lock.isLocked, initial: true) { _, locked in
            updateLockWindow()
            if locked { applePayReview = nil } else { presentApplePayReview() }
        }
        .onChange(of: route) { _, _ in presentApplePayReview() }
        .alert("Shared access", isPresented: Binding(
            get: { deps.sharingError != nil || sharingInvitations.errorMessage != nil },
            set: { if !$0 { deps.sharingError = nil; sharingInvitations.errorMessage = nil } }
        )) {
            if !sharingInvitations.pending.isEmpty {
                Button("Retry invitation") { sharingInvitations.retry() }
            }
            if sharingInvitations.canDismissFailedInvitation {
                Button("Dismiss invitation", role: .destructive) { sharingInvitations.discardFirst() }
            }
            Button("OK", role: .cancel) { deps.sharingError = nil; sharingInvitations.errorMessage = nil }
        } message: { Text(sharingInvitations.errorMessage ?? deps.sharingError ?? "") }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            AvatarImageCache.removeAll()
            BrandLogoInspector.removeAll()
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .inactive:
                applePayReview = nil
                lock.didLeave()
                isPrivacyCoverVisible = settings.appLockEnabled
                updateLockWindow()
            case .background:
                lock.didLeave()
                AvatarImageCache.removeAll()
                BrandLogoInspector.removeAll()
            case .active:
                lock.didBecomeActive()
                isPrivacyCoverVisible = false
                updateLockWindow()
                Task(priority: .utility) {
                    await deps.drainPendingApplePayEntries()
                    applePayReviews.reload()
                    presentApplePayReview()
                    sharingInvitations.retry()
                    await deps.refreshSharing()
                }
                Task(priority: .utility) {
                    await PaymentReminderScheduler.refresh(deps: deps)
                    await GoalReminderScheduler.refresh(deps: deps)
                }
                Task(priority: .background) { await AutomaticBackups.runIfDue(deps: deps) }
            @unknown default: break
            }
        }
        .environment(\.dsTheme, settings.theme)
    }

    private func updateLockWindow() {
        lockWindow.update(lock: lock, showsCover: isPrivacyCoverVisible, settings: settings)
    }

    private struct ApplePayReviewRequest: Identifiable { let id: UUID }

    private func presentApplePayReview() {
        guard scenePhase == .active, !lock.isLocked, !isPrivacyCoverVisible,
              route == nil, applePayReview == nil,
              let id = applePayReviews.ids.first else { return }
        applePayReview = ApplePayReviewRequest(id: id)
    }

    private var fabAlignment: Alignment {
        switch settings.actionButtonAlignment {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }

    private var app: some View {
        ZStack(alignment: .bottom) {
            content
            FloatingBarScrim()
            AddTransactionFloatingButton(
                showsScan: settings.showsReceiptScanButton,
                showsVoice: settings.voiceEntry,
                zoom: entryZoom,
                onScan: {
                    guard FreeTier.isUnlimited(.scan) || FreeTier.canUse(.scan) else { showsPaywall = true; return }
                    PerformanceKit.prepareForTransactionEntry()
                    route = .scanReceipt
                },
                onVoice: { route = .askVoice },
                onAdd: {
                    PerformanceKit.prepareForTransactionEntry()
                    route = .addTransaction
                }
            )
            .frame(maxWidth: .infinity, alignment: fabAlignment)
            .padding(.horizontal, DS.Spacing.margin)
            .padding(.bottom, DS.Spacing.s)
        }
        .sheet(isPresented: $showsPaywall) { ProPaywallView() }
        .safeAreaInset(edge: .top) {
            if sharingInvitations.isProcessing {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Opening shared workspace…")
                        .font(DS.Font.system(size: 14, weight: .medium))
                }
                .foregroundStyle(DS.Colors.textPrimary)
                .padding(14)
                .frame(maxWidth: .infinity)
                .dsSurfaceCard(cornerRadius: DS.Radius.pill)
                .padding(.horizontal, DS.Spacing.margin)
            }
        }
        .task {
            settings.applyAppearanceToWindows()
            if ProcessInfo.processInfo.arguments.contains("--show-paywall") { showsPaywall = true }
        }
        .onOpenURL(perform: open)
        .onChange(of: LaunchRoute.shared.url, initial: true) { _, url in
            guard let url else { return }
            LaunchRoute.shared.url = nil
            open(url)
        }
        .onChange(of: settings.appearance) { _, _ in
            settings.applyAppearanceToWindows()
        }
        .onChange(of: settings.theme) { _, _ in
            settings.applyAppearanceToWindows()
        }
        .onChange(of: settings.font) { _, _ in
            NavigationBarFonts.apply()
        }
    }

    private var hasOpenForm: Bool {
        if route?.isEditor == true || isEditingAccount { return true }
        let windows = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }
        return windows.contains { $0.rootViewController?.presentedViewController?.presentedViewController != nil }
    }

    private func open(_ url: URL) {
        guard url.scheme == WidgetLink.scheme, !hasOpenForm else { return }
        switch url.host {
        case "add":
            PerformanceKit.prepareForTransactionEntry()
            route = .addTransaction
        case "olyn":
            route = url.path == "/voice" ? .askVoice : .ask
        case "goals":
            route = .goals
        case "quick-expenses":
            route = .quickExpenses
        case "operations":
            route = .allOperations
        case "statistics":
            route = .statistics
        case "budgets":
            route = .budgets
        case "subscriptions":
            route = .subscriptions
        case "plan":
            route = .plan
        case "settings":
            route = .settings
        default:
            break
        }
    }

    private var content: some View {
        HomeView(
            deps: deps,
            route: $route,
            isEditingAccount: $isEditingAccount,
            entryZoom: entryZoom
        )
    }
}

private struct FloatingBarScrim: View {
    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            LinearGradient(
                colors: [DS.Colors.background.opacity(0), DS.Colors.background],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 150)
        }
        .ignoresSafeArea(edges: .bottom)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct AddTransactionFloatingButton: View {
    var showsScan: Bool
    var showsVoice: Bool
    var zoom: Namespace.ID
    var onScan: () -> Void
    var onVoice: () -> Void
    var onAdd: () -> Void

    var body: some View {
        HStack(spacing: DS.Spacing.s) {
            if showsScan {
                action(
                    systemName: "text.viewfinder",
                    label: "Scan receipt",
                    identifier: "home.scan",
                    zoomID: HomeViewModel.Route.scanReceipt.id,
                    perform: onScan
                )
            }
            if showsVoice {
                action(
                    systemName: "mic",
                    label: "Voice entry",
                    identifier: "home.voice",
                    isPrimary: true,
                    perform: onVoice
                )
            }
            action(
                systemName: "plus",
                label: "Add transaction",
                identifier: "home.add",
                zoomID: HomeViewModel.Route.addTransaction.id,
                isPrimary: !showsVoice,
                perform: onAdd
            )
        }
        .padding(DS.Spacing.s)
        .dsFloatingGlass(in: Capsule())
    }

    private func action(
        systemName: String,
        label: String,
        identifier: String,
        zoomID: String? = nil,
        isPrimary: Bool = false,
        perform: @escaping () -> Void
    ) -> some View {
        let side = isPrimary ? DS.Size.floatingVoice : DS.Size.floatingAction
        return Button {
            HapticsEngine.shared.action()
            perform()
        } label: {
            Image(systemName: systemName)
                .font(DS.Font.system(size: isPrimary ? 26 : 23, weight: .medium))
                .foregroundStyle(isPrimary ? DS.Colors.onForest : DS.Colors.textPrimary)
                .frame(width: side, height: side)
                .background(isPrimary ? DS.Colors.forest : .clear, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.dsPressable)
        .matchedTransitionSource(id: zoomID ?? identifier, in: zoom) { source in
            source
                .background(isPrimary ? DS.Colors.forest : .clear)
                .clipShape(RoundedRectangle(cornerRadius: side / 2, style: .continuous))
        }
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }
}

struct ApplePayCategoryReviewView: View {
    @State private var model: ApplePayCategoryReviewModel

    init(deps: AppDependencies, transactionId: UUID, onFinish: @escaping () -> Void) {
        _model = State(initialValue: ApplePayCategoryReviewModel(
            transactionId: transactionId,
            stores: {
                try await deps.bootstrap()
                return (deps.transactions, deps.accounts, deps.categories)
            },
            onSave: {
                deps.invalidateTransactionEntryData()
                HomeSnapshotCache.clear()
                HapticsEngine.shared.keyTap()
            },
            onFinish: onFinish
        ))
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AuraBackground()
                if let transaction = model.transaction {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(Formatters.money(minor: transaction.money.amountMinor, currency: transaction.money.currency))
                                    .font(DS.Font.system(size: 36, weight: .semibold))
                                    .foregroundStyle(DS.Colors.textPrimary)
                                Text(transaction.originalMerchantName ?? transaction.comment)
                                    .font(DS.Font.system(size: 17, weight: .medium))
                                    .foregroundStyle(DS.Colors.textSecondary)
                                Text("Payment saved. Choose its category.")
                                    .font(DS.Font.system(size: 13))
                                    .foregroundStyle(DS.Colors.textSecondary)
                            }
                            ForEach(model.groups) { group in
                                VStack(spacing: 0) {
                                    categoryButton(group.root, rootId: group.id)
                                    ForEach(group.children) { child in
                                        categoryButton(child, rootId: group.id)
                                            .padding(.leading, 24)
                                    }
                                }
                                .dsSurfaceCard(cornerRadius: DS.Radius.field)
                            }
                        }
                        .padding(DS.Spacing.margin)
                    }
                    .disabled(model.isBusy)
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("Apple Pay category")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Later", action: model.finish).disabled(model.isBusy)
                }
            }
            .alert("Could not update purchase", isPresented: Binding(
                get: { model.errorText != nil }, set: { if !$0 { model.errorText = nil } }
            )) {
                Button("Retry") { Task { await model.retry() } }
                Button("Later", role: .cancel, action: model.finish)
            } message: { Text(model.errorText ?? "") }
            .task { await model.load() }
        }
    }

    private func categoryButton(_ category: Category, rootId: UUID) -> some View {
        Button {
            Task { await model.save(categoryId: rootId, subcategoryId: category.id == rootId ? nil : category.id) }
        } label: {
            HStack(spacing: 12) {
                CategoryAvatar(imageData: category.imageData, icon: category.icon,
                               colorHex: category.colorHex, size: 32)
                Text(category.name)
                Spacer(minLength: 8)
                if model.selectedCategoryId == category.id {
                    Image(systemName: "checkmark")
                }
            }
            .font(DS.Font.system(size: 16, weight: .medium))
            .foregroundStyle(DS.Colors.textPrimary)
            .padding(16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

@MainActor
@Observable
final class ApplePayCategoryReviewModel {
    struct Group: Identifiable {
        var id: UUID { root.id }
        let root: Category
        let children: [Category]
    }

    typealias Stores = (transactions: any TransactionStore, accounts: any AccountStore, categories: any CategoryStore)

    private struct Selection {
        let categoryId: UUID
        let subcategoryId: UUID?
    }

    private(set) var transaction: Transaction?
    private(set) var groups: [Group] = []
    private(set) var isBusy = false
    var errorText: String?

    var selectedCategoryId: UUID? {
        selection.map { $0.subcategoryId ?? $0.categoryId } ?? transaction?.effectiveCategoryId
    }

    private let transactionId: UUID
    private let stores: () async throws -> Stores
    private let onSave: () -> Void
    private let onFinish: () -> Void
    private var selection: Selection?
    private var isFinished = false

    init(transactionId: UUID, stores: @escaping () async throws -> Stores,
         onSave: @escaping () -> Void = {}, onFinish: @escaping () -> Void) {
        self.transactionId = transactionId
        self.stores = stores
        self.onSave = onSave
        self.onFinish = onFinish
    }

    func load() async {
        guard !isBusy, !isFinished else { return }
        isBusy = true
        errorText = nil
        defer { isBusy = false }
        do {
            _ = try await readCurrent()
        } catch { errorText = "Open Rolyn again to retry. The saved purchase is still waiting for review." }
    }

    func retry() async {
        if let selection {
            await save(categoryId: selection.categoryId, subcategoryId: selection.subcategoryId)
        } else {
            await load()
        }
    }

    func save(categoryId: UUID, subcategoryId: UUID?) async {
        guard !isBusy, !isFinished else { return }
        isBusy = true
        errorText = nil
        selection = Selection(categoryId: categoryId, subcategoryId: subcategoryId)
        defer { isBusy = false }
        do {
            guard let current = try await readCurrent() else { return }
            guard let updated = ApplePayEntry.categorized(current.transaction, categoryId: categoryId,
                                                         subcategoryId: subcategoryId, categories: current.categories) else {
                throw CocoaError(.validationMissingMandatoryProperty)
            }
            try await current.transactions.save(updated)
            transaction = updated
            onSave()
            complete()
        } catch { errorText = "The category was not saved. Your payment is still recorded; please try again." }
    }

    func finish() {
        guard !isBusy else { return }
        complete()
    }

    private func readCurrent() async throws -> (transaction: Transaction, categories: [Category], transactions: any TransactionStore)? {
        let ports = try await stores()
        guard let item = try await ports.transactions.reviewTransactions(accountIds: nil).first(where: { $0.id == transactionId }) else {
            complete()
            return nil
        }
        guard let account = try await ports.accounts.all(workspaceId: nil).first(where: { $0.id == item.accountId }) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let categories = try await ports.categories.all(workspaceId: account.workspaceId)
        transaction = item
        groups = categories
            .filter { $0.parentId == nil && ($0.isSystem || $0.kind == .expense || $0.kind == .both) }
            .sorted { ($0.sortOrder, $0.name) < ($1.sortOrder, $1.name) }
            .map { root in
                Group(root: root, children: categories.filter {
                    $0.parentId == root.id && ($0.kind == .expense || $0.kind == .both)
                })
            }
        return (item, categories, ports.transactions)
    }

    private func complete() {
        guard !isFinished else { return }
        isFinished = true
        onFinish()
    }
}

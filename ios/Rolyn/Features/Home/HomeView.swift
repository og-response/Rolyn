import SwiftUI

struct HomeView: View {
    let deps: AppDependencies
    @Binding var route: HomeViewModel.Route?
    @Binding var isEditingAccount: Bool
    let entryZoom: Namespace.ID

    @State private var viewModel: HomeViewModel?
    @State private var showWorkspaces = false
    @State private var sharingWorkspace: Workspace?
    @State private var showNewAccount = false
    @State private var showsPaywall = false
    @State private var editAccount: Account?
    @State private var adjustAccount: Account?
    @State private var openSwipeRow: UUID?
    @State private var undoPrompt: UndoPrompt?
    @State private var budgetRoute: BudgetRoute?
    @State private var settings = AppSettings.shared

    var body: some View {
        ZStack(alignment: .top) {
            HomeBackdrop(viewModel: viewModel, showsForecast: settings.showsHomeForecast)

            if let viewModel {
                scrollContent(viewModel)
            }
        }
        .undoToast($undoPrompt, bottomPadding: 104)
        .task {
            if viewModel == nil {
                let model = HomeViewModel(deps: deps)
                viewModel = model
                await model.start()
            }
        }
        .onAppear {
            LaunchMetrics.markFirstFrame()
            Task(priority: .utility) { PerformanceKit.warmUpAfterFirstFrame() }
        }
        .fullScreenCover(isPresented: Binding(
            get: { viewModel?.showSettings ?? false },
            set: { viewModel?.showSettings = $0 }
        ), onDismiss: {
            Task { await viewModel?.refresh() }
        }) {
            SettingsView(deps: deps)
        }
        .sheet(isPresented: $showWorkspaces, onDismiss: {
            Task { await viewModel?.refresh() }
        }) {
            NavigationStack {
                WorkspacesView(deps: deps, showsDoneButton: true)
            }
        }
        .sheet(item: $editAccount) { account in
            if let viewModel {
                AccountFormView(
                    account: account,
                    currentBalanceMinor: viewModel.balance.accountBalances[account.id],
                    draft: account,
                    logos: viewModel.logos
                ) { updated in
                    Task { await viewModel.updateAccount(updated) }
                }
            }
        }
        .sheet(item: $adjustAccount) { account in
            AdjustBalanceView(deps: deps, account: account) { _ in
                Task { await viewModel?.refresh() }
            }
        }
        .sheet(isPresented: $showsPaywall) { ProPaywallView() }
        .sheet(isPresented: $showNewAccount) {
            if let viewModel {
                AccountFormView(
                    account: nil,
                    currentBalanceMinor: nil,
                    draft: viewModel.accountDraft(),
                    logos: viewModel.logos
                ) { account in
                    Task { await viewModel.createAccount(account) }
                }
            }
        }
        .sheet(item: $budgetRoute, onDismiss: {
            Task { await viewModel?.refresh() }
        }) { route in
            NavigationStack {
                switch route {
                case .list:
                    BudgetsView(deps: deps).sheetCloseButton()
                case .detail(let id):
                    BudgetDetailView(budgetId: id, deps: deps).sheetCloseButton()
                }
            }
        }
        .onChange(of: editAccount != nil || adjustAccount != nil || showNewAccount) { _, isEditing in
            isEditingAccount = isEditing
        }
        .onChange(of: route) { _, route in
            guard route != nil else { return }
            viewModel?.showSettings = false
            budgetRoute = nil
            showWorkspaces = false
        }
        .fullScreenCover(item: $route, onDismiss: {
            Task { await viewModel?.refresh() }
        }) { destination($0) }
        .onChange(of: deps.dataRevision) { _, _ in
            Task { await viewModel?.refresh() }
        }
    }

    private enum BudgetRoute: Identifiable, Hashable {
        case list
        case detail(UUID)

        var id: String {
            switch self {
            case .list: "budgets"
            case .detail(let id): "budget-\(id)"
            }
        }
    }

    private func scrollContent(_ viewModel: HomeViewModel) -> some View {
        ScrollView {
            VStack(spacing: DS.Spacing.l) {
                if let errorText = viewModel.loadErrorText {
                    loadErrorBanner(errorText, viewModel: viewModel)
                        .padding(.horizontal, DS.Spacing.margin)
                }

                hero(viewModel)

                if !viewModel.balance.accountCards.isEmpty {
                    AccountTilesRow(
                        accounts: viewModel.balance.accountCards,
                        focusedId: viewModel.focusedCardId,
                        onSelect: { card in Task { await toggleFocus(card, in: viewModel) } },
                        onEdit: { card in editAccount = viewModel.accounts.first { $0.id == card.accountId } },
                        onAdjust: { card in adjustAccount = viewModel.accounts.first { $0.id == card.accountId } },
                        onAdd: addAccount
                    )
                }

                if viewModel.reviewCount > 0 {
                    reviewBanner(viewModel)
                        .padding(.horizontal, DS.Spacing.margin)
                }

                if !viewModel.budgetRings.isEmpty {
                    BudgetRingsRow(
                        rings: viewModel.budgetRings,
                        onSelect: { budgetRoute = .detail($0.id) },
                        onAdd: { budgetRoute = .list }
                    )
                }

                if let payment = viewModel.nextPayment {
                    NextPaymentCard(payment: payment) { route = .subscriptions }
                }

                activitySection(viewModel)
            }
            .padding(.top, DS.Spacing.l)
            .padding(.bottom, DS.Size.floatingBarSpace)
            .animation(DS.Motion.spring, value: viewModel.focusedCardId)
        }
        .scrollIndicators(.hidden)
        .scrollEdgeEffectStyle(.soft, for: .top)
        .safeAreaBar(edge: .top, spacing: 0) {
            header(viewModel)
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.bottom, DS.Spacing.s)
        }
        .sheet(item: $sharingWorkspace) { workspace in
            if let service = deps.sharing {
                NavigationStack {
                    WorkspaceSharingView(service: service, workspaceID: workspace.id, workspaceName: workspace.name)
                        .sheetCloseButton()
                }
            }
        }
    }

    @ViewBuilder
    private func hero(_ viewModel: HomeViewModel) -> some View {
        if settings.showsHomeForecast, viewModel.showsAllAccounts, let card = viewModel.freeToSpend {
            FreeToSpendHero(card: card, note: viewModel.balance.totalNote) { route = .insights }
                .contextMenu {
                    Button("Show balance instead", systemImage: "banknote") {
                        withAnimation(DS.Motion.snappy) { settings.showsHomeForecast = false }
                    }
                }
        } else if let card = viewModel.balance.focusedCard(viewModel.focusedCardId) {
            AccountBalanceHero(
                card: card,
                adjustableAccounts: viewModel.adjustableAccounts,
                onAdjust: { adjustAccount = $0 },
                onEdit: { editAccount = viewModel.editableAccount },
                onShowAll: { Task { await viewModel.showAllAccounts() } }
            )
            .contextMenu {
                if card.accountId == nil, viewModel.freeToSpend != nil {
                    Button("Show free to spend", systemImage: "chart.line.downtrend.xyaxis") {
                        withAnimation(DS.Motion.snappy) { settings.showsHomeForecast = true }
                    }
                }
            }
        }
    }

    private func toggleFocus(
        _ card: HomeBalanceModel.BalanceCardModel,
        in viewModel: HomeViewModel
    ) async {
        if card.id == viewModel.focusedCardId {
            await viewModel.showAllAccounts()
        } else {
            await viewModel.focusCard(card)
        }
    }

    private func addAccount() {
        if FreeTier.isPro() || (viewModel?.accounts.count ?? 0) < FreeTier.accounts {
            showNewAccount = true
        } else {
            showsPaywall = true
        }
    }

    private func header(_ viewModel: HomeViewModel) -> some View {
        GlassEffectContainer(spacing: DS.Spacing.s) {
            HStack(spacing: DS.Spacing.s) {
                workspaceMenu(viewModel)

                Spacer(minLength: 0)

                HStack(spacing: 0) {
                    ForEach(settings.homeShortcuts) { shortcut in
                        headerButton(systemName: shortcut.icon, label: shortcut.title) { trigger(shortcut) }
                    }
                    headerButton(systemName: "slider.horizontal.3", label: "Settings") {
                        viewModel.showSettings = true
                    }
                }
                .padding(.horizontal, DS.Spacing.xs)
                .frame(height: DS.Size.iconButton)
                .dsControlGlass(in: Capsule())
            }
        }
    }

    private func trigger(_ shortcut: HomeShortcut) {
        switch shortcut {
        case .insights: route = .insights
        case .statistics: route = .statistics
        case .budgets: budgetRoute = .list
        case .subscriptions: route = .subscriptions
        case .ask: route = .ask
        case .goals: route = .goals
        case .plan: route = .plan
        }
    }

    private var headerButtonWidth: CGFloat {
        settings.homeShortcuts.count < HomeShortcut.maxSelected ? DS.Size.iconButton : DS.Size.crowdedIconButton
    }

    private func headerButton(
        systemName: String,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            HapticsEngine.shared.action()
            action()
        } label: {
            Image(systemName: systemName)
                .font(DS.Font.system(size: DS.Size.iconGlyph, weight: .semibold))
                .foregroundStyle(DS.Colors.textPrimary)
                .frame(width: headerButtonWidth, height: DS.Size.iconButton)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func workspaceMenu(_ viewModel: HomeViewModel) -> some View {
        Menu {
            ForEach(viewModel.workspaces) { workspace in
                Button {
                    Task { await viewModel.selectWorkspace(workspace.id) }
                } label: {
                    if workspace.id == viewModel.workspace?.id {
                        Label(workspace.name, systemImage: "checkmark")
                    } else {
                        Text(workspace.name)
                    }
                }
            }

            Divider()

            if deps.sharing != nil, let workspace = viewModel.workspace {
                Button {
                    sharingWorkspace = workspace
                    HapticsEngine.shared.action()
                } label: {
                    Label("Share budget", systemImage: "person.2")
                }
                .accessibilityIdentifier("home.share")
            }

            Button {
                showWorkspaces = true
            } label: {
                Label("Manage workspaces", systemImage: "square.stack.3d.up")
            }
        } label: {
            HStack(spacing: DS.Spacing.xs) {
                Text(viewModel.workspaceName)
                    .foregroundStyle(DS.Colors.textPrimary)
                    .lineLimit(1)

                Image(systemName: "chevron.down")
                    .imageScale(.small)
                    .foregroundStyle(DS.Colors.textSecondary)
            }
            .font(DS.Font.role(.label))
            .padding(.horizontal, DS.Spacing.m)
            .frame(height: DS.Size.iconButton)
            .contentShape(Capsule())
            .dsControlGlass(in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Current workspace: \(viewModel.workspaceName)")
    }

    private func reviewBanner(_ viewModel: HomeViewModel) -> some View {
        Button {
            HapticsEngine.shared.action()
            route = .reviewOperations
        } label: {
            HStack(spacing: DS.Spacing.m) {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(DS.Font.role(.title))
                    .foregroundStyle(DS.Colors.spent)
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(viewModel.reviewCount) operations need review")
                        .font(DS.Font.role(.label))
                        .foregroundStyle(DS.Colors.textPrimary)
                    Text("\(viewModel.reviewTotalText) in total")
                        .font(DS.Font.role(.caption))
                        .foregroundStyle(DS.Colors.textSecondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(DS.Font.role(.caption))
                    .foregroundStyle(DS.Colors.textSecondary)
            }
            .padding(DS.Spacing.m)
            .background(DS.Colors.spentTint, in: RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
        }
        .buttonStyle(.dsPressable)
    }

    @ViewBuilder
    private func activitySection(_ viewModel: HomeViewModel) -> some View {
        Group {
            if viewModel.operationDays.isEmpty {
                activityEmpty(isLoaded: viewModel.isLoaded)
            } else {
                ForEach(viewModel.operationDays) { day in
                    VStack(spacing: DS.Spacing.s) {
                        HomeSectionHeader(title: day.title, detail: day.totalText)
                        switch settings.activityListStyle {
                        case .bars: activityBars(day, in: viewModel)
                        case .grouped: activityGrouped(day, in: viewModel)
                        }
                    }
                }
                .animation(DS.Motion.spring, value: viewModel.operationDays)
                viewAllButton
            }
        }
        .padding(.horizontal, DS.Spacing.margin)
        .animation(DS.Motion.appear, value: viewModel.isLoaded)
    }

    private var viewAllButton: some View {
        Button {
            HapticsEngine.shared.action()
            route = .allOperations
        } label: {
            Text("View all")
                .font(DS.Font.role(.label))
                .foregroundStyle(DS.Colors.textPrimary)
                .frame(maxWidth: .infinity)
                .frame(height: DS.Size.secondaryButton)
                .background(DS.Colors.tray, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.dsPressable)
    }

    private func loadErrorBanner(_ text: String, viewModel: HomeViewModel) -> some View {
        HStack(spacing: DS.Spacing.m) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(DS.Colors.spent)
            Text(text)
                .font(DS.Font.role(.caption))
                .foregroundStyle(DS.Colors.textPrimary)
            Spacer(minLength: DS.Spacing.s)
            Button("Retry") {
                Task { await viewModel.start() }
            }
            .font(DS.Font.role(.label))
            .buttonStyle(.plain)
            .foregroundStyle(DS.Colors.accent)
        }
        .padding(DS.Spacing.m)
        .dsSurfaceCard(cornerRadius: DS.Radius.field)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func activityEmpty(isLoaded: Bool) -> some View {
        if isLoaded {
            GlassSection {
                VStack(spacing: DS.Spacing.xs) {
                    Text("No operations yet")
                        .font(DS.Font.role(.headline))
                        .foregroundStyle(DS.Colors.textPrimary)
                    Text("Tap + to add your first one")
                        .font(DS.Font.role(.caption))
                        .foregroundStyle(DS.Colors.textTertiary)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 110)
            }
            .transition(.opacity)
        } else {
            Color.clear.frame(height: 110)
        }
    }

    private func activityBars(_ day: HomeViewModel.OperationDay, in viewModel: HomeViewModel) -> some View {
        VStack(spacing: DS.Spacing.s) {
            ForEach(day.rows) { row in
                activitySwipe(row, in: viewModel, lifts: false) {
                    ActivityRow(row: row)
                        .dsSurfaceCard()
                }
                .transition(Self.rowArrival)
            }
        }
    }

    private func activityGrouped(_ day: HomeViewModel.OperationDay, in viewModel: HomeViewModel) -> some View {
        VStack(spacing: 0) {
            ForEach(day.rows) { row in
                activitySwipe(row, in: viewModel, lifts: true) {
                    ActivityRow(row: row)
                }
                .transition(Self.rowArrival)
            }
        }
        .padding(.vertical, DS.Spacing.xs)
        .dsSurfaceCard()
        .transition(.opacity.combined(with: .offset(y: 12)))
    }

    private static let rowArrival: AnyTransition = .asymmetric(
        insertion: .opacity.combined(with: .offset(y: -10)),
        removal: .opacity
    )

    private func activitySwipe<Content: View>(
        _ row: HomeViewModel.OperationRow,
        in viewModel: HomeViewModel,
        lifts: Bool,
        @ViewBuilder content: () -> Content
    ) -> some View {
        SwipeToDeleteRow(
            rowID: row.id,
            openRow: $openSwipeRow,
            lifts: lifts,
            onDelete: { await delete(row.id, in: viewModel) }
        ) {
            content()
                .contentShape(Rectangle())
                .onTapGesture {
                    if let transaction = viewModel.transaction(id: row.id) {
                        route = .editTransaction(transaction)
                    }
                }
                .accessibilityAddTraits(.isButton)
                .contextMenu {
                    Button("Edit") {
                        if let transaction = viewModel.transaction(id: row.id) {
                            route = .editTransaction(transaction)
                        }
                    }
                    Button("Delete", role: .destructive) {
                        Task { _ = await delete(row.id, in: viewModel) }
                    }
                }
        }
    }

    private func delete(_ id: UUID, in viewModel: HomeViewModel) async -> Bool {
        let snapshot = viewModel.transaction(id: id)
        let deleted = await viewModel.deleteTransaction(id: id)
        if deleted, let snapshot {
            undoPrompt = UndoPrompt(title: "Operation deleted") {
                await viewModel.restore(snapshot)
            }
        }
        return deleted
    }

    private func deleteFromEditor(_ id: UUID) {
        Task {
            guard let viewModel else { return }
            _ = await delete(id, in: viewModel)
        }
    }

    @ViewBuilder
    private func destination(_ route: HomeViewModel.Route) -> some View {
        switch route {
        case .addTransaction:
            AddTransactionView(deps: deps) { transactions in
                try await deps.edits.save(transactions)
            }
            .id("add")
            .navigationTransition(.zoom(sourceID: route.id, in: entryZoom))
        case .scanReceipt:
            AddTransactionView(deps: deps, startWithScanner: true) { transactions in
                try await deps.edits.save(transactions)
            }
            .id("scan")
            .navigationTransition(.zoom(sourceID: route.id, in: entryZoom))
        case .voiceReview(let parsed):
            AddTransactionView(deps: deps, voicePrefill: parsed) { transactions in
                try await deps.edits.save(transactions)
            }
            .id("voice-review")
        case .voiceMulti(let items):
            VoiceMultiConfirmView(deps: deps, items: items) {}
            .id("voice-multi")
        case .editTransaction(let transaction):
            if transaction.kind == .adjustment,
               let account = viewModel?.accounts.first(where: { $0.id == transaction.accountId }) {
                AdjustBalanceView(deps: deps, account: account, editing: transaction) { _ in
                    Task { await viewModel?.refresh() }
                } onDelete: { deleteFromEditor($0) }
            } else {
                AddTransactionView(deps: deps, editing: transaction) { updated in
                    try await deps.edits.save(updated)
                } onDelete: { deleteFromEditor($0) }
            }
        case .statistics:
            StatisticsView(deps: deps)
        case .insights:
            if let viewModel {
                PredictInsightView(viewModel: viewModel, deps: deps) { self.route = nil }
            }
        case .allOperations:
            OperationsListView(deps: deps) {
                Task { await viewModel?.refresh() }
            }
        case .reviewOperations:
            OperationsListView(deps: deps, reviewOnly: true) {
                Task { await viewModel?.refresh() }
            }
        case .subscriptions:
            SubscriptionsView(deps: deps)
        case .plan:
            PlanView(deps: deps)
        case .ask:
            NavigationStack {
                AskView(deps: deps).sheetCloseButton()
            }
        case .settings:
            SettingsView(deps: deps)
        case .budgets:
            NavigationStack {
                BudgetsView(deps: deps).sheetCloseButton()
            }
        case .goals:
            NavigationStack {
                GoalsView(deps: deps).sheetCloseButton()
            }
        case .quickExpenses:
            NavigationStack {
                QuickTemplatesView(deps: deps).sheetCloseButton()
            }
        case .askVoice:
            NavigationStack {
                AskView(deps: deps, listenOnOpen: true).sheetCloseButton()
            }
        }
    }
}

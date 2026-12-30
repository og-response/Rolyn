import SwiftUI

struct PlanView: View {
    let deps: AppDependencies

    @Environment(\.dismiss) private var dismiss
    @State private var budgets: BudgetsViewModel
    @State private var payments: SubscriptionsViewModel
    @State private var settings = AppSettings.shared
    @State private var loan: LoanGlance?
    @State private var path: [Destination] = []
    @State private var showsPaymentForm = false
    @State private var showsPaywall = false
    @State private var didFail = false

    enum Destination: Hashable {
        case budgets
        case budget(UUID)
        case payments
        case loan
    }

    init(deps: AppDependencies) {
        self.deps = deps
        _budgets = State(initialValue: BudgetsViewModel(deps: deps))
        _payments = State(initialValue: SubscriptionsViewModel(deps: deps))
    }

    private var isLoaded: Bool { budgets.isLoaded && payments.isLoaded }
    private var hasNothing: Bool { budgets.rows.isEmpty && payments.month == nil && loan == nil }
    private var paymentsLead: Bool { budgets.overview == nil && payments.month?.totalText != nil }

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                AmbientLight(color: budgets.overview?.isOver == true ? DS.Colors.spent : DS.Colors.accent)
                ScrollView {
                    VStack(spacing: DS.Spacing.l) {
                        if isLoaded { blocks } else if didFail { retry }
                    }
                    .animation(DS.Motion.appear, value: isLoaded)
                    .padding(.horizontal, DS.Spacing.margin)
                    .padding(.top, DS.Spacing.l)
                    .padding(.bottom, DS.Spacing.xl)
                }
                .scrollIndicators(.hidden)
                .scrollEdgeEffectStyle(.soft, for: .top)
                .safeAreaBar(edge: .top, spacing: 0) { header }
            }
            .navigationTitle("Plan")
            .toolbarVisibility(.hidden, for: .navigationBar)
            .navigationDestination(for: Destination.self, destination: screen)
        }
        .sheet(isPresented: $budgets.showForm) { budgetForm }
        .sheet(isPresented: $showsPaymentForm) { paymentForm }
        .sheet(isPresented: $showsPaywall) { ProPaywallView() }
        .alert(
            "Something went wrong",
            isPresented: Binding(get: { errorText != nil }, set: { if !$0 { clearErrors() } })
        ) {
            Button("OK", role: .cancel) { clearErrors() }
        } message: {
            Text(errorText ?? "")
        }
        .task(id: deps.dataRevision) { await load() }
        .onChange(of: settings.loan, initial: true) { _, saved in loan = saved.flatMap(LoanGlance.init) }
    }

    private func load() async {
        _ = try? await deps.bootstrap()
        async let budgetsLoad: Void = budgets.load()
        async let paymentsLoad: Void = payments.loadRecurringCharges()
        _ = await (budgetsLoad, paymentsLoad)
        didFail = !isLoaded
        await payments.resolveBrandLogos()
    }

    private var header: some View {
        GlassEffectContainer(spacing: DS.Spacing.s) {
            HStack(spacing: DS.Spacing.s) {
                GlassIconButton(systemName: "chevron.left", label: "Back", identifier: "plan.back") { dismiss() }
                Text("Plan")
                    .font(DS.Font.role(.headline))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .frame(maxWidth: .infinity)
                    .accessibilityAddTraits(.isHeader)
                Menu {
                    Button("New budget", systemImage: "target", action: addBudget)
                    Button("New payment", systemImage: "repeat", action: addPayment)
                    if loan == nil {
                        Button("Add loan", systemImage: "house.and.flag") { path.append(.loan) }
                    }
                } label: {
                    GlassIconLabel(systemName: "plus")
                }
                .buttonStyle(.plain)
                .disabled(!isLoaded)
                .accessibilityLabel("Add to plan")
                .accessibilityIdentifier("plan.add")
            }
        }
        .padding(.horizontal, DS.Spacing.margin)
        .padding(.bottom, DS.Spacing.s)
    }

    private var retry: some View {
        Button("Try again") {
            Task { await load() }
        }
        .buttonStyle(.dsPrimaryCompact)
        .padding(.top, DS.Spacing.xl)
    }

    @ViewBuilder
    private var blocks: some View {
        if hasNothing {
            PlanEmpty(onBudget: addBudget, onPayment: addPayment) { path.append(.loan) }
        } else {
            hero
            budgetsBlock
            paymentsBlock
            loanBlock
        }
    }

    @ViewBuilder
    private var hero: some View {
        if let overview = budgets.overview {
            VStack(spacing: DS.Spacing.l) {
                PlanHero(
                    title: "Left in budgets",
                    amountText: overview.leftText,
                    amountMinor: overview.leftMinor,
                    caption: caption(overview)
                )
                PlanPace(overview: overview, pace: budgets.paceRatio)
            }
        } else if paymentsLead, let month = payments.month, let totalText = month.totalText {
            PlanHero(
                title: month.title,
                amountText: totalText,
                amountMinor: month.totalMinor,
                caption: Text([month.longCountText, month.note].compactMap(\.self).joined(separator: " · "))
            )
        }
    }

    private func caption(_ overview: BudgetsViewModel.Overview) -> Text {
        if overview.isOver, let over = overview.overText {
            return Text("\(Text(over).foregroundStyle(DS.Colors.spent)) · \(overview.daysText)")
        }
        guard let perDay = overview.perDayText else { return Text(overview.daysText) }
        return Text("\(Text(perDay).foregroundStyle(DS.Colors.textPrimary)) · \(overview.daysText)")
    }

    private var budgetsBlock: some View {
        VStack(spacing: DS.Spacing.s) {
            if budgets.rows.isEmpty {
                PlanSectionHeader(title: "Budgets")
                PlanPrompt(kind: .budget, action: addBudget)
                    .dsSurfaceCard()
            } else {
                PlanSectionHeader(title: "Budgets", identifier: "plan.budgets") { path.append(.budgets) }
                PlanBudgetsCard(rows: budgets.rows, pace: budgets.paceRatio) { path.append(.budget($0.id)) }
            }
        }
    }

    private var paymentsBlock: some View {
        VStack(spacing: DS.Spacing.s) {
            if let month = payments.month {
                PlanSectionHeader(title: "Payments", identifier: "plan.payments") { path.append(.payments) }
                PlanPaymentsCard(month: month, showsTotal: !paymentsLead) { path.append(.payments) }
            } else {
                PlanSectionHeader(title: "Payments")
                PlanPrompt(kind: .payment, action: addPayment)
                    .dsSurfaceCard()
            }
        }
    }

    @ViewBuilder
    private var loanBlock: some View {
        if let loan {
            VStack(spacing: DS.Spacing.s) {
                PlanSectionHeader(title: "Loan")
                Button {
                    HapticsEngine.shared.action()
                    path.append(.loan)
                } label: {
                    HomeRow(
                        title: loan.endText,
                        subtitle: loan.paymentText,
                        amountText: loan.balanceText,
                        amountColor: DS.Colors.textPrimary,
                        amountNote: "left to repay"
                    ) {
                        CategoryAvatar(icon: "house.fill", colorHex: LoanGlance.colorHex, size: DS.Size.rowIcon)
                    }
                    .dsSurfaceCard()
                }
                .buttonStyle(.dsPressable)
                .accessibilityIdentifier("plan.loan")
            }
        }
    }

    @ViewBuilder
    private func screen(_ destination: Destination) -> some View {
        switch destination {
        case .budgets: BudgetsView(deps: deps)
        case .budget(let id): BudgetDetailView(budgetId: id, deps: deps)
        case .payments: SubscriptionsView(deps: deps, isPushed: true).navigationBarTitleDisplayMode(.inline)
        case .loan: LoansView(deps: deps)
        }
    }

    private var budgetForm: some View {
        BudgetFormView(
            deps: deps,
            targets: budgets.availableTargets,
            currency: budgets.currency,
            editing: nil,
            onSave: { categoryId, limitMinor, rollsOver in
                Task { await budgets.save(categoryId: categoryId, limitMinor: limitMinor, rollsOver: rollsOver) }
            },
            onDelete: nil
        )
    }

    private var paymentForm: some View {
        SubscriptionFormView(
            defaultCurrency: payments.draftCurrency,
            logos: deps.logoProvider()
        ) { name, money, cadence, date, logoData in
            Task {
                await payments.add(name: name, amount: money, cadence: cadence, nextChargeDate: date, logoData: logoData)
            }
        }
    }

    private func addBudget() {
        HapticsEngine.shared.keyTap()
        budgets.startCreate()
    }

    private func addPayment() {
        HapticsEngine.shared.keyTap()
        if payments.canAddRecurring { showsPaymentForm = true } else { showsPaywall = true }
    }

    private var errorText: String? { budgets.errorMessage ?? payments.errorMessage }

    private func clearErrors() {
        budgets.errorMessage = nil
        payments.errorMessage = nil
    }
}

struct LoanGlance: Hashable {
    static let colorHex: UInt32 = 0x5A5AD6

    let balanceText: String
    let paymentText: String
    let endText: String

    @MainActor
    init?(_ loan: Loan) {
        guard let outlook = try? LoanAdvisor.outlook(for: loan) else { return nil }
        let currency = loan.balance.currency
        balanceText = Formatters.wholeMoney(minor: loan.balance.amountMinor, currency: currency)
        paymentText = "\(Formatters.wholeMoney(minor: loan.payment.amountMinor, currency: currency)) a month"
        let month = Date.FormatStyle(locale: Locale(identifier: "en_US")).month(.abbreviated).year()
        endText = outlook.isPaidOff
            ? outlook.schedule.last.map { "Until \($0.date.formatted(month))" } ?? ""
            : "Over 50 years"
    }
}

import SwiftUI

struct LoansView: View {
    let deps: AppDependencies

    @State private var settings = AppSettings.shared
    @State private var editing = false
    @State private var balanceText = ""
    @State private var rateText = ""
    @State private var paymentText = ""
    @State private var extraMonthlyText = ""
    @State private var lumpSumText = ""
    @State private var accounts: [(account: Account, balance: Int)] = []
    @State private var error: String?

    var body: some View {
        ZStack {
            AuraBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let loan = settings.loan, !editing, let base = try? LoanAdvisor.outlook(for: loan) {
                        overview(loan, base)
                        if base.isPaidOff {
                            tips(loan)
                            savings(loan)
                        }
                        whatIf(loan, base)
                        schedule(base)
                        Button("Edit loan") { startEditing(settings.loan) }
                            .buttonStyle(.dsPrimary)
                    } else {
                        form
                        if settings.loan == nil { emptyState }
                    }
                    if let error { errorBanner(error) }
                }
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
        }
        .navigationTitle("Loans")
        .navigationBarTitleDisplayMode(.inline)
        .keyboardDoneButton()
        .task { await loadAccounts() }
    }


    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "house.and.flag")
                .font(DS.Font.system(size: 30, weight: .medium))
                .foregroundStyle(DS.Colors.accent)
                .frame(width: 76, height: 76)
                .dsSurfaceCircle()
            Text("Add your loan")
                .font(DS.Font.system(size: 22, weight: .bold))
                .foregroundStyle(DS.Colors.textPrimary)
            Text("Copy three numbers from your bank app: what is left to repay, the interest rate and the monthly payment. Rolyn shows how the loan ends and what paying more would save.")
                .font(DS.Font.system(size: 14))
                .foregroundStyle(DS.Colors.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionTitle("Loan today")
            row("Left to repay", text: $balanceText, suffix: symbol); divider
            row("Interest rate", text: $rateText, suffix: "%"); divider
            row("Monthly payment", text: $paymentText, suffix: symbol)
            Button("Save loan") { save(); HapticsEngine.shared.keyTap() }
                .buttonStyle(.dsPrimary)
                .padding(.vertical, 10)
            if settings.loan != nil {
                HStack {
                    Button("Cancel") { editing = false; error = nil }
                    Spacer()
                    Button("Remove loan", role: .destructive) { settings.loan = nil; editing = false }
                }
                .font(DS.Font.system(size: 14, weight: .medium))
                .padding(.bottom, 10)
            }
        }
        .padding(.horizontal, DS.Spacing.cardPadding).padding(.vertical, 6)
        .dsSurfaceCard(cornerRadius: DS.Radius.card)
    }

    private func overview(_ loan: Loan, _ base: LoanOutlook) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Left to repay").font(DS.Font.system(size: 14)).foregroundStyle(DS.Colors.textSecondary)
                Text(money(loan.balance.amountMinor)).font(DS.Font.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundStyle(DS.Colors.textPrimary).lineLimit(1).minimumScaleFactor(0.6)
            }
            HStack(spacing: 10) {
                if base.isPaidOff {
                    metric("Paid off", payoff(base), tint: DS.Colors.textPrimary)
                    metric("Interest still to pay", money(base.totalInterest), tint: DS.Colors.spent)
                } else {
                    metric("Payoff date unavailable", "Over 50 years", tint: DS.Colors.textPrimary)
                    metric("Balance after 50 years", money(base.remainingBalance), tint: DS.Colors.spent)
                }
            }
            if !base.isPaidOff {
                caption("After 50 years, the balance is still above zero at this payment. Check your current monthly payment with your lender.")
            }
            HStack(spacing: 10) {
                metric("Monthly payment", money(loan.payment.amountMinor), tint: DS.Colors.textPrimary)
                metric("Rate", "\(loan.annualRate.formatted()) %", tint: DS.Colors.textPrimary)
            }
        }
        .padding(DS.Spacing.cardPadding).frame(maxWidth: .infinity, alignment: .leading)
        .dsSurfaceCard(cornerRadius: DS.Radius.card)
    }

    @ViewBuilder
    private func tips(_ loan: Loan) -> some View {
        if let tips = try? LoanAdvisor.tips(for: loan), !tips.isEmpty {
            card {
                sectionTitle("Ways to pay less")
                caption("Extra payments reduce the balance in this estimate. Check how your lender applies them and whether it charges a fee.")
                ForEach(tips, id: \.self) { tip in
                    tipRow(title: "+\(money(tip.amount)) a month", tip: tip)
                }
            }
        }
    }

    private func savings(_ loan: Loan) -> some View {
        let candidates = accounts.filter { $0.account.currency == loan.balance.currency }
        let chosen = candidates.first { $0.account.id == loan.savingsAccountId }
        return card {
            sectionTitle("Savings or loan")
            Menu {
                ForEach(candidates, id: \.account.id) { item in
                    Button(item.account.name) { update { $0.savingsAccountId = item.account.id } }
                }
                if chosen != nil { Button("None") { update { $0.savingsAccountId = nil } } }
            } label: {
                HStack {
                    Text("Savings account").foregroundStyle(DS.Colors.textPrimary)
                    Spacer()
                    Text(chosen?.account.name ?? "Choose").foregroundStyle(DS.Colors.accent).lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").foregroundStyle(DS.Colors.textTertiary)
                }
                .font(DS.Font.system(size: 15))
                .frame(minHeight: 44)
            }
            if let chosen {
                let free = LoanAdvisor.freeSavings(balance: chosen.balance, loan: loan)
                caption("On the account: \(money(chosen.balance)). Rolyn keeps three payments, \(money(LoanAdvisor.savingsCushion(for: loan))), as a cushion for emergencies.")
                if free > 0, let tip = try? LoanAdvisor.tips(for: loan, freeSavings: free).last, tip.kind == .lumpSum {
                    tipRow(title: "Pay \(money(tip.amount)) from savings", tip: tip)
                    caption("Worth it when the savings earn less than \(loan.annualRate.formatted()) % after tax. Check the bank's fee for early repayment first.")
                } else if free == 0 {
                    caption("Nothing above the cushion yet.")
                } else {
                    caption("Couldn't estimate this overpayment. Check the loan details.")
                }
            } else {
                caption("Choose the account that holds your savings to see what moving them to the loan would do.")
            }
        }
    }

    private func whatIf(_ loan: Loan, _ base: LoanOutlook) -> some View {
        let extra = minor(extraMonthlyText) ?? 0
        let lump = minor(lumpSumText) ?? 0
        let plan = (extra > 0 || lump > 0) ? try? LoanAdvisor.outlook(for: loan, extraMonthly: extra, lumpSum: lump) : nil
        return card {
            sectionTitle("Try an overpayment")
            Picker("After an overpayment", selection: Binding(get: { loan.effect }, set: { value in update { $0.effect = value } })) {
                Text("Shorter loan").tag(Loan.Effect.shortenTerm)
                Text("Lower payment").tag(Loan.Effect.reducePayment)
            }
            .pickerStyle(.segmented)
            caption("Pick what your bank does with an overpayment. A shorter loan saves more interest.")
            row("Extra each month", text: $extraMonthlyText, suffix: symbol); divider
            row("One-time payment", text: $lumpSumText, suffix: symbol)
            if let plan, base.isPaidOff, plan.isPaidOff {
                HStack(spacing: 10) {
                    metric("Interest saved", money(base.totalInterest - plan.totalInterest), tint: DS.Colors.Icon.teal)
                    if plan.payment != base.payment {
                        metric("New payment", money(plan.payment), tint: DS.Colors.textPrimary)
                    } else {
                        metric("Sooner by", duration(base.months - plan.months), tint: DS.Colors.textPrimary)
                    }
                }
            } else if let plan {
                if plan.isPaidOff {
                    metric("Estimated payoff with overpayment", plan.months == 0 ? "Immediately" : payoff(plan), tint: DS.Colors.textPrimary)
                } else {
                    caption("The loan would still have a balance after 50 years with these payments.")
                }
            } else if extra > 0 || lump > 0 {
                caption("A lower payment needs a known payoff date. Try shortening the loan or check your monthly payment.")
            }
        }
    }

    private func schedule(_ base: LoanOutlook) -> some View {
        card {
            sectionTitle("Next payments")
            ForEach(base.schedule.prefix(6)) { payment in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(payment.date, format: .dateTime.month(.wide).year())
                            .font(DS.Font.system(size: 14, weight: .medium)).foregroundStyle(DS.Colors.textPrimary)
                        Text("Interest \(money(payment.interest)) · Debt \(money(payment.principal))")
                            .font(DS.Font.system(size: 12)).foregroundStyle(DS.Colors.textTertiary).lineLimit(1)
                    }
                    Spacer()
                    Text(money(payment.payment)).font(DS.Font.system(size: 14, weight: .semibold)).foregroundStyle(DS.Colors.textPrimary)
                }
                .padding(.vertical, 8)
            }
            caption("An estimate at today's rate. Your lender may calculate interest by day or include fees.")
        }
    }


    private func tipRow(title: String, tip: LoanTip) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(DS.Font.system(size: 15, weight: .medium)).foregroundStyle(DS.Colors.textPrimary)
                Text(tip.newPayment.map { "Payment drops to \(money($0))" } ?? "\(duration(tip.monthsSaved)) sooner")
                    .font(DS.Font.system(size: 12)).foregroundStyle(DS.Colors.textSecondary)
            }
            Spacer()
            Text("−\(money(tip.interestSaved))").font(DS.Font.system(size: 15, weight: .semibold))
                .foregroundStyle(DS.Colors.Icon.teal).lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) { content() }
            .padding(.horizontal, DS.Spacing.cardPadding).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dsSurfaceCard(cornerRadius: DS.Radius.card)
    }

    private func metric(_ title: String, _ value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(DS.Font.system(size: 12)).foregroundStyle(DS.Colors.textSecondary).fixedSize(horizontal: false, vertical: true)
            Text(value).font(DS.Font.system(size: 15, weight: .semibold)).foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
        .background(DS.Colors.tray, in: RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous))
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title).font(DS.Font.system(size: 16, weight: .semibold)).foregroundStyle(DS.Colors.textPrimary).padding(.vertical, 6)
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(DS.Font.system(size: 12.5)).foregroundStyle(DS.Colors.textSecondary).fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ title: String, text: Binding<String>, suffix: String) -> some View {
        HStack {
            Text(title).font(DS.Font.system(size: 15)).foregroundStyle(DS.Colors.textPrimary)
            Spacer()
            TextField("", text: text).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                .accessibilityLabel(title)
                .font(DS.Font.system(size: 15, weight: .medium)).foregroundStyle(DS.Colors.textPrimary).frame(width: 120)
            Text(suffix).font(DS.Font.system(size: 13)).foregroundStyle(DS.Colors.textSecondary)
        }
        .frame(minHeight: 44)
    }

    private var divider: some View { Rectangle().fill(DS.Colors.separator).frame(height: 1).padding(.leading, 4) }

    private func errorBanner(_ text: String) -> some View {
        Text(text).font(DS.Font.system(size: 14)).foregroundStyle(DS.Colors.spent).padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DS.Colors.spent.opacity(0.12), in: RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous))
    }


    private var currency: Currency { settings.loan?.balance.currency ?? settings.mainCurrency }
    private var symbol: String { CurrencyCatalog.symbol(for: currency) }
    private func money(_ minor: Int) -> String { Formatters.money(minor: minor, currency: currency) }

    private func payoff(_ base: LoanOutlook) -> String {
        guard let last = base.schedule.last else { return "—" }
        return last.date.formatted(.dateTime.month(.abbreviated).year())
    }

    private func duration(_ months: Int) -> String {
        let years = months / 12, rest = months % 12
        switch (years, rest) {
        case (0, _): return "\(rest) mo"
        case (_, 0): return "\(years) y"
        default: return "\(years) y \(rest) mo"
        }
    }

    private func update(_ change: (inout Loan) -> Void) {
        guard var loan = settings.loan else { return }
        change(&loan)
        settings.loan = loan
    }

    private func startEditing(_ loan: Loan?) {
        guard let loan else { return }
        balanceText = decimalText(loan.balance.amountMinor)
        rateText = loan.annualRate.formatted()
        paymentText = decimalText(loan.payment.amountMinor)
        editing = true
    }

    private func save() {
        error = nil
        guard let balance = minor(balanceText), balance > 0,
              let rate = decimal(rateText), let payment = minor(paymentText), payment > 0 else {
            error = "Enter what is left to repay, the rate and the monthly payment."
            return
        }
        var loan = settings.loan ?? Loan(balance: Money(amountMinor: balance, currency: currency), annualRate: rate,
                                         payment: Money(amountMinor: payment, currency: currency))
        loan.balance = Money(amountMinor: balance, currency: currency)
        loan.annualRate = rate
        loan.payment = Money(amountMinor: payment, currency: currency)
        do {
            _ = try LoanAdvisor.outlook(for: loan)
            settings.loan = loan
            editing = false
        } catch LoanCalculatorError.paymentTooLow {
            error = "This payment does not cover the monthly interest. Check the rate and the payment."
        } catch {
            self.error = "Check the numbers: the rate must be under 100 %."
        }
    }

    private func loadAccounts() async {
        guard let scope = try? await deps.activeScope(),
              let balances = try? await deps.transactions.balancesByAccount(accountIds: scope.accounts.map(\.id)) else { return }
        accounts = scope.accounts.map { ($0, balances[$0.id] ?? $0.initialBalance.amountMinor) }
    }

    private func decimal(_ text: String) -> Decimal? {
        let normalized = text.filter { !$0.isWhitespace }.replacingOccurrences(of: ",", with: ".")
        guard !normalized.isEmpty else { return nil }
        return Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX"))
    }

    private func minor(_ text: String) -> Int? {
        decimal(text).flatMap { Money(validating: $0, currency: currency)?.amountMinor }
    }

    private func decimalText(_ minor: Int) -> String {
        let value = Decimal(minor) / pow(10, currency.minorUnitExponent)
        return NSDecimalNumber(decimal: value).stringValue
    }
}

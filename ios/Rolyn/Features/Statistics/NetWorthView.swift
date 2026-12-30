import Charts
import SwiftUI

struct NetWorthView: View {
    let deps: AppDependencies
    @State private var worth: NetWorth?
    @State private var failed = false
    @State private var selected: Date?

    var body: some View {
        NavigationStack {
            ScrollView {
                if let worth {
                    content(worth)
                } else if failed {
                    ContentUnavailableView("Net worth is unavailable", systemImage: "chart.line.uptrend.xyaxis",
                                           description: Text("Add an account to see it."))
                } else {
                    ProgressView().padding(.top, 80)
                }
            }
            .background(DS.Colors.background.ignoresSafeArea())
            .navigationTitle("Net worth")
            .navigationBarTitleDisplayMode(.inline)
        }
        .task(id: deps.dataRevision) { await load() }
    }

    private func content(_ worth: NetWorth) -> some View {
        let point = selected.flatMap { day in worth.history.min { abs($0.date.timeIntervalSince(day)) < abs($1.date.timeIntervalSince(day)) } }
        let shown = point?.netMinor ?? worth.netMinor
        return VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 4) {
                Text(point.map { Formatters.shortDate($0.date) } ?? "Today")
                    .font(.subheadline)
                    .foregroundStyle(DS.Colors.textSecondary)
                Text(Formatters.money(minor: shown, currency: worth.currency))
                    .font(.system(.largeTitle, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(shown)))
                    .accessibilityIdentifier("networth.total")
                if let note = worth.conversion?.text {
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(DS.Colors.textTertiary)
                }
            }
            chart(worth)
            VStack(spacing: 0) {
                ForEach(Array(worth.holdings.enumerated()), id: \.offset) { index, holding in
                    if index > 0 { DS.Colors.separator.frame(height: 1) }
                    HStack {
                        Image(systemName: holding.isDebt ? "building.columns" : "banknote")
                            .foregroundStyle(DS.Colors.textSecondary)
                            .frame(width: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(holding.name).foregroundStyle(DS.Colors.textPrimary)
                            if let original = holding.original {
                                Text(Formatters.money(minor: original.amountMinor, currency: original.currency))
                                    .font(.footnote)
                                    .monospacedDigit()
                                    .foregroundStyle(DS.Colors.textTertiary)
                            }
                        }
                        Spacer()
                        Text(Formatters.money(minor: holding.isDebt ? -holding.minor : holding.minor, currency: worth.currency))
                            .monospacedDigit()
                            .foregroundStyle(holding.isDebt ? DS.Colors.textSecondary : DS.Colors.textPrimary)
                    }
                    .padding(.vertical, 14)
                }
            }
            .padding(.horizontal, DS.Spacing.cardPadding)
            .background(DS.Colors.card, in: RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
        }
        .padding(DS.Spacing.margin)
    }

    private func chart(_ worth: NetWorth) -> some View {
        Chart {
            ForEach(worth.history, id: \.date) { point in
                AreaMark(x: .value("Month", point.date), y: .value("Net worth", point.netMinor))
                    .foregroundStyle(LinearGradient(colors: [DS.Colors.accent.opacity(0.25), DS.Colors.accent.opacity(0)],
                                                    startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("Month", point.date), y: .value("Net worth", point.netMinor))
                    .foregroundStyle(DS.Colors.accent)
                    .interpolationMethod(.monotone)
            }
            if let selected {
                RuleMark(x: .value("Selected", selected))
                    .foregroundStyle(DS.Colors.textTertiary)
            }
        }
        .chartYAxis(.hidden)
        .chartXAxis { AxisMarks(values: .stride(by: .month, count: 3)) { AxisValueLabel(format: .dateTime.month(.abbreviated)) } }
        .chartXSelection(value: $selected)
        .sensoryFeedback(.selection, trigger: selected)
        .frame(height: 180)
        .accessibilityLabel(summary(worth))
    }

    private func summary(_ worth: NetWorth) -> String {
        guard let first = worth.history.first else { return "Net worth" }
        let change = worth.netMinor - first.netMinor
        return "Net worth \(Formatters.money(minor: worth.netMinor, currency: worth.currency)), \(change >= 0 ? "up" : "down") \(Formatters.money(minor: abs(change), currency: worth.currency)) in \(worth.history.count) months"
    }

    private func load() async {
        do {
            let scope = try await deps.activeScope(settings: AppSettings.shared)
            guard let main = scope.accounts.first(where: \.isMain) ?? scope.accounts.first else { failed = true; return }
            let ids = scope.accounts.map(\.id)
            let balances = try await deps.transactions.balancesByAccount(accountIds: ids)
            let start = Calendar.current.date(byAdding: .month, value: -12, to: .now) ?? .now
            let operations = try await deps.transactions.inRange(start...Date.now, accountIds: ids)
            worth = NetWorth.make(accounts: scope.accounts, balances: balances, transactions: operations,
                                  loan: AppSettings.shared.loan, currency: main.currency,
                                  rates: deps.totalRates())
        } catch {
            failed = true
        }
    }
}

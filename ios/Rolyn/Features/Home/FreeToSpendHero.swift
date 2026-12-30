import SwiftUI

struct HomeBackdrop: View {
    let viewModel: HomeViewModel?
    let showsForecast: Bool

    var body: some View {
        AmbientLight(color: light)
            .animation(DS.Motion.appear, value: viewModel?.focusedCardId)
            .animation(DS.Motion.appear, value: isShort)
    }

    private var isShort: Bool {
        showsForecast && viewModel?.showsAllAccounts == true && (viewModel?.freeToSpend?.amountMinor ?? 0) < 0
    }

    private var light: Color {
        if isShort { return DS.Colors.spent }
        guard let viewModel, !viewModel.showsAllAccounts, let account = viewModel.selectedAccount,
              !TileGloss.isNeutral(account.iconColorHex)
        else { return DS.Colors.accent }
        return Color(hex: account.iconColorHex)
    }
}

struct FreeToSpendHero: View {
    let card: FreeToSpendCard
    let note: String?
    let onOpenForecast: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: DS.Spacing.l) {
            VStack(spacing: DS.Spacing.xs) {
                Text("Free to spend")
                    .font(DS.Font.role(.label))
                    .foregroundStyle(DS.Colors.textSecondary)
                HeroAmount(text: card.amountText, valueMinor: card.amountMinor)
                caption
                    .font(DS.Font.role(.label))
                    .monospacedDigit()
                    .foregroundStyle(DS.Colors.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if let note { HeroNote(text: note) }
            }
            .padding(.horizontal, DS.Spacing.margin)
            .fadesUnderHeader()
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("home.freeToSpend")

            Button {
                HapticsEngine.shared.action()
                onOpenForecast()
            } label: {
                FreeToSpendTrend(card: card)
                    .contentShape(Rectangle())
                    .accessibilityHidden(true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Balance until payday")
            .accessibilityValue(card.spokenSummary)
            .accessibilityHint("Opens the balance forecast")
        }
        .animation(reduceMotion ? nil : DS.Motion.spring, value: card)
    }

    private var caption: Text {
        if let shortfall = card.shortfallText {
            return Text("\(Text(shortfall).foregroundStyle(DS.Colors.spent)) · \(card.daysText)")
        }
        if let perDay = card.perDayText {
            return Text("\(Text(perDay).foregroundStyle(DS.Colors.textPrimary)) · \(card.daysText)")
        }
        return Text(card.daysText)
    }
}

struct AccountBalanceHero: View {
    let card: HomeBalanceModel.BalanceCardModel
    let adjustableAccounts: [Account]
    let onAdjust: (Account) -> Void
    let onEdit: () -> Void
    let onShowAll: () -> Void

    @State private var isChartHeld = false

    private var isTotal: Bool { card.accountId == nil }
    private var title: String { isTotal || card.title.isEmpty ? "Your balance" : card.title }

    var body: some View {
        VStack(spacing: DS.Spacing.l) {
            VStack(spacing: DS.Spacing.xs) {
                Menu {
                    adjustMenu
                    Button("Edit account", systemImage: "square.and.pencil") { onEdit() }
                } label: {
                    HStack(spacing: DS.Spacing.xs) {
                        Text(title)
                        Image(systemName: "chevron.down")
                            .imageScale(.small)
                    }
                    .font(DS.Font.role(.label))
                    .foregroundStyle(DS.Colors.textSecondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(title), adjust or edit account")
                .accessibilityIdentifier("home.balance.menu")

                HeroAmount(text: card.balanceWhole + card.balanceFraction, valueMinor: card.balanceMinor)

                Group {
                    if let note = card.note { HeroNote(text: note) }
                    if !isTotal { showAllButton }
                }
                .opacity(isChartHeld ? 0 : 1)
                .animation(DS.Motion.snappy, value: isChartHeld)
            }
            .padding(.horizontal, DS.Spacing.margin)
            .fadesUnderHeader()

            AccountTrend(points: card.points, tips: card.tips, isHeld: $isChartHeld)
        }
    }

    private var showAllButton: some View {
        Button {
            HapticsEngine.shared.keyTap()
            onShowAll()
        } label: {
            Text("Show all accounts")
                .font(DS.Font.role(.label))
                .foregroundStyle(DS.Colors.textPrimary)
                .padding(.horizontal, DS.Spacing.m)
                .frame(height: DS.Size.chip)
                .dsControlGlass(in: Capsule())
                .frame(minHeight: DS.Size.iconButton)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var adjustMenu: some View {
        if adjustableAccounts.count == 1, let account = adjustableAccounts.first {
            Button("Adjust balance", systemImage: "plusminus") { onAdjust(account) }
        } else if !adjustableAccounts.isEmpty {
            Menu("Adjust balance", systemImage: "plusminus") {
                ForEach(adjustableAccounts) { account in
                    Button(account.name) { onAdjust(account) }
                }
            }
        }
    }
}

private extension View {
    func fadesUnderHeader() -> some View {
        visualEffect { content, proxy in
            let hidden = -proxy.frame(in: .scrollView(axis: .vertical)).minY
            return content.opacity(1 - min(1, max(0, hidden / max(1, proxy.size.height * 0.75))))
        }
    }
}

private struct HeroAmount: View {
    let text: String
    let valueMinor: Int

    var body: some View {
        Text(text.isEmpty ? "—" : text)
            .font(DS.Font.role(.hero))
            .tracking(-1.6)
            .monospacedDigit()
            .foregroundStyle(DS.Colors.textPrimary)
            .lineLimit(1)
            .minimumScaleFactor(0.4)
            .contentTransition(.numericText(value: Double(valueMinor)))
            .frame(maxWidth: .infinity)
    }
}

private struct HeroNote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(DS.Font.role(.caption))
            .foregroundStyle(DS.Colors.textSecondary)
            .multilineTextAlignment(.center)
            .accessibilityIdentifier("home.balance.note")
    }
}

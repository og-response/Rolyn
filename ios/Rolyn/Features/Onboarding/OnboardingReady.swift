import SwiftUI

struct OnboardingReady: View {
    let model: OnboardingModel
    let onOpen: () -> Void

    @State private var showsAutomatic = false

    var body: some View {
        OnboardingPage {
            OnboardingQuestion(
                title: model.draft.isSaved ? "This is your number" : "Rolyn is ready",
                detail: detail
            )
            map
            if AutomaticPaymentsView.isAvailable { automatic }
        } actions: {
            Button(model.isReplay ? "Back to Settings" : "Open Home", action: onOpen)
                .buttonStyle(.dsPrimary)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("onboarding.open")
        }
        .sheet(isPresented: $showsAutomatic) {
            NavigationStack { AutomaticPaymentsView(deps: model.deps).sheetCloseButton() }
        }
    }

    private var detail: String {
        if model.isReplay { return "This was only a look. Nothing was saved,\nand Home is as you left it." }
        return model.draft.isSaved
            ? "It is waiting at the top of Home.\nEach expense you add lowers it."
            : "To set your balance later, hold the account on Home and tap Adjust balance."
    }

    private var map: some View {
        VStack(spacing: DS.Spacing.s) {
            HomeSectionHeader(title: "What is where on Home")
            VStack(spacing: 0) {
                place("plus", "Add an expense", "Type it, say it or scan a receipt")
                place(HomeShortcut.ask.icon, HomeShortcut.ask.title, "Ask “How much did I spend this month?”")
                place(HomeShortcut.statistics.icon, "Statistics", "Where the money went")
                place(HomeShortcut.plan.icon, "Plan", "Budgets and the payments still to come")
            }
            .padding(.vertical, DS.Spacing.xs)
            .dsSurfaceCard()
        }
    }

    private func place(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(spacing: DS.Spacing.m) {
            Image(systemName: icon)
                .font(DS.Font.role(.label))
                .foregroundStyle(DS.Colors.textPrimary)
                .frame(width: DS.Size.rowIcon, height: DS.Size.rowIcon)
                .background(DS.Colors.tray, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(DS.Font.role(.body))
                    .foregroundStyle(DS.Colors.textPrimary)
                Text(detail)
                    .font(DS.Font.role(.caption))
                    .foregroundStyle(DS.Colors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, DS.Spacing.m)
        .padding(.vertical, DS.Spacing.xs)
        .frame(minHeight: DS.Size.row)
        .accessibilityElement(children: .combine)
    }

    private var automatic: some View {
        Button {
            HapticsEngine.shared.action()
            showsAutomatic = true
        } label: {
            HStack(spacing: DS.Spacing.m) {
                CategoryAvatar(icon: "wave.3.right", colorHex: 0x2FA84C, size: DS.Size.rowIcon)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Payments without typing")
                        .font(DS.Font.role(.body))
                        .foregroundStyle(DS.Colors.textPrimary)
                    Text("Set it up once in Shortcuts")
                        .font(DS.Font.role(.caption))
                        .foregroundStyle(DS.Colors.textTertiary)
                }
                Spacer(minLength: DS.Spacing.s)
                Image(systemName: "chevron.right")
                    .font(DS.Font.role(.caption))
                    .foregroundStyle(DS.Colors.textSecondary)
            }
            .padding(.horizontal, DS.Spacing.m)
            .frame(minHeight: DS.Size.row)
            .dsSurfaceCard()
        }
        .buttonStyle(.dsPressable)
        .accessibilityIdentifier("onboarding.automatic")
    }
}

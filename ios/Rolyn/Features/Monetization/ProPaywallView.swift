import SwiftUI
import RevenueCat

struct ProPaywallView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var store = RevenueCatManager.shared
    @State private var selectedID: String?
    @State private var forFamily = false
    @State private var isPurchasing = false
    @State private var appeared = false

    var body: some View {
        Group {
            if store.hasPro {
                Color.clear
            } else {
                paywall
            }
        }
        .task {
            guard !store.hasPro else { dismiss(); return }
            await store.refresh()
            guard !Task.isCancelled else { return }
            guard !store.hasPro else { dismiss(); return }
            if selectedID == nil { selectedID = defaultPackage?.identifier }
        }
        .onAppear { withAnimation(.spring(response: 0.7, dampingFraction: 0.75).delay(0.1)) { appeared = true } }
        .onChange(of: store.hasPro) { _, active in
            if active {
                HapticsEngine.shared.action()
                dismiss()
            }
        }
        .alert("Something went wrong", isPresented: errorBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.errorMessage ?? "")
        }
    }

    private var paywall: some View {
        ZStack(alignment: .top) {
            AuraBackground()
            VStack(spacing: 0) {
                closeButton
                ScrollView {
                    VStack(spacing: 28) {
                        header
                        plansBlock
                        benefits
                    }
                    .padding(.horizontal, DS.Spacing.margin)
                    .padding(.top, 8)
                    .padding(.bottom, 32)
                }
                .scrollIndicators(.hidden)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    purchaseBar
                }
            }
        }
    }

    private enum Term: Int { case annual, monthly, lifetime }

    private func term(_ package: Package) -> Term? {
        guard let period = package.storeProduct.subscriptionPeriod else { return .lifetime }
        switch period.unit {
        case .year: return .annual
        case .month: return .monthly
        default: return nil
        }
    }

    private func isFamily(_ package: Package) -> Bool {
        package.storeProduct.productIdentifier.hasPrefix("family")
    }

    private var hasFamilyPlans: Bool {
        (store.offering?.availablePackages ?? []).contains { isFamily($0) && term($0) != nil }
    }

    private var packages: [Package] {
        (store.offering?.availablePackages ?? [])
            .filter { term($0) != nil && isFamily($0) == forFamily }
            .sorted { term($0)!.rawValue < term($1)!.rawValue }
    }

    private var defaultPackage: Package? {
        packages.first { term($0) == .annual } ?? packages.first
    }

    private var selectedPackage: Package? {
        packages.first { $0.identifier == selectedID } ?? defaultPackage
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { !store.hasPro && store.errorMessage != nil },
            set: { if !$0 { store.errorMessage = nil } }
        )
    }

    private var savingsPercent: Int? {
        guard
            let monthly = packages.first(where: { term($0) == .monthly }),
            let annual = packages.first(where: { term($0) == .annual })
        else { return nil }
        let full = NSDecimalNumber(decimal: monthly.storeProduct.price).doubleValue * 12
        let paid = NSDecimalNumber(decimal: annual.storeProduct.price).doubleValue
        guard full > 0, paid < full else { return nil }
        return Int(((1 - paid / full) * 100).rounded())
    }

    private var header: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(DS.Colors.forest.opacity(0.22))
                    .frame(width: 132, height: 132)
                    .blur(radius: 28)
                RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                    .fill(DS.Colors.forest)
                    .frame(width: 84, height: 84)
                    .overlay {
                        Image(systemName: "checkmark.seal.fill")
                            .font(DS.Font.system(size: 36, weight: .semibold))
                            .foregroundStyle(DS.Colors.onForest)
                            .symbolEffect(.bounce, value: appeared)
                    }
                    .shadow(color: DS.Colors.forest.opacity(0.4), radius: 18, y: 8)
            }
            .scaleEffect(appeared ? 1 : 0.6)
            .opacity(appeared ? 1 : 0)
            .padding(.bottom, 4)

            Text("Rolyn Pro")
                .font(DS.Font.system(size: 34, weight: .heavy))
                .foregroundStyle(DS.Colors.textPrimary)
            Text("Know where your money is heading.\nNo limits, no counting.")
                .font(DS.Font.system(size: 16, weight: .medium))
                .foregroundStyle(DS.Colors.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var closeButton: some View {
        HStack {
            Spacer()
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(DS.Font.system(size: 14, weight: .bold))
                    .foregroundStyle(DS.Colors.textSecondary)
                    .frame(width: 34, height: 34)
                    .background(DS.Colors.pill, in: Circle())
                    .frame(width: DS.Size.iconButton, height: DS.Size.iconButton)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
    }

    private var benefits: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("EVERYTHING IN PRO")
                .font(DS.Font.system(size: 12, weight: .bold))
                .tracking(1.2)
                .foregroundStyle(DS.Colors.textTertiary)
                .padding(.leading, 4)
            VStack(spacing: 0) {
                benefit("doc.text.viewfinder", "Unlimited receipt scans", "Snap any receipt, no monthly cap.")
                RowSeparator()
                if OlynClaudeConsent.isClaudeSupported {
                    benefit("waveform", "Voice answers by Claude", "In the monthly and yearly plans.")
                    RowSeparator()
                }
                benefit("chart.line.uptrend.xyaxis", "Full analytics history", "Every period, not just the last 30 days.")
                RowSeparator()
                benefit("infinity", "No limits", "Workspaces, wallets, recurring payments and rules.")
            }
            .padding(.vertical, 6)
            .dsSurfaceCard(cornerRadius: DS.Radius.card)
        }
        .opacity(appeared ? 1 : 0)
        .offset(y: appeared ? 0 : 16)
    }

    private func benefit(_ icon: String, _ title: String, _ subtitle: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(DS.Font.system(size: 16, weight: .semibold))
                .foregroundStyle(DS.Colors.accent)
                .frame(width: 40, height: 40)
                .background(DS.Colors.leafSoft, in: RoundedRectangle(cornerRadius: DS.Radius.icon, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(DS.Font.system(size: 15, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                Text(subtitle)
                    .font(DS.Font.system(size: 13))
                    .foregroundStyle(DS.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var plansBlock: some View {
        if !store.isConfigured {
            notice("Purchases are not available in this build.")
        } else if packages.isEmpty {
            VStack(spacing: 12) {
                if store.errorMessage == nil {
                    ProgressView()
                    Text("Loading plans")
                        .font(DS.Font.system(size: 14))
                        .foregroundStyle(DS.Colors.textSecondary)
                } else {
                    Button("Try again") { Task { await store.refresh() } }
                        .font(DS.Font.system(size: 15, weight: .semibold))
                        .foregroundStyle(DS.Colors.accent)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 120)
        } else {
            VStack(spacing: 12) {
                if hasFamilyPlans { audiencePicker }
                ForEach(packages, id: \.identifier) { plan($0) }
            }
        }
    }

    private var audiencePicker: some View {
        HStack(spacing: 4) {
            audienceOption("Just me", "person.fill", family: false)
            audienceOption("Family", "person.2.fill", family: true)
        }
        .padding(4)
        .background(DS.Colors.pill, in: Capsule())
        .padding(.bottom, 4)
    }

    private func audienceOption(_ title: String, _ icon: String, family: Bool) -> some View {
        let selected = forFamily == family
        return Button {
            guard !selected else { return }
            let currentTerm = selectedPackage.flatMap(term)
            withAnimation(DS.Motion.snappy) {
                forFamily = family
                selectedID = (packages.first { term($0) == currentTerm } ?? defaultPackage)?.identifier
            }
            HapticsEngine.shared.action()
        } label: {
            Label(title, systemImage: icon)
                .font(DS.Font.system(size: 14, weight: .semibold))
                .foregroundStyle(selected ? DS.Colors.onForest : DS.Colors.textSecondary)
                .frame(maxWidth: .infinity)
                .frame(height: 38)
                .background(selected ? DS.Colors.forest : .clear, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func notice(_ text: String) -> some View {
        Text(text)
            .font(DS.Font.system(size: 14, weight: .medium))
            .foregroundStyle(DS.Colors.textSecondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(20)
            .dsSurfaceCard(cornerRadius: DS.Radius.card)
    }

    private func plan(_ package: Package) -> some View {
        let selected = package.identifier == selectedPackage?.identifier
        let shape = RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
        return Button {
            withAnimation(DS.Motion.snappy) { selectedID = package.identifier }
            HapticsEngine.shared.action()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(DS.Font.system(size: 22, weight: .regular))
                    .foregroundStyle(selected ? DS.Colors.forest : DS.Colors.textDisabled)
                VStack(alignment: .leading, spacing: 3) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            planTitle(package)
                            planBadge(package)
                        }
                        .fixedSize()
                        VStack(alignment: .leading, spacing: 4) {
                            planTitle(package)
                            planBadge(package)
                        }
                    }
                    Text(detail(for: package))
                        .font(DS.Font.system(size: 13))
                        .foregroundStyle(DS.Colors.textSecondary)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(package.storeProduct.localizedPriceString)
                        .font(DS.Font.system(size: 18, weight: .heavy))
                        .foregroundStyle(DS.Colors.textPrimary)
                    Text(unit(for: package))
                        .font(DS.Font.system(size: 12))
                        .foregroundStyle(DS.Colors.textTertiary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 16)
            .background(DS.Colors.card, in: shape)
            .overlay(shape.strokeBorder(selected ? DS.Colors.forest : DS.Colors.separator, lineWidth: selected ? 2 : 1))
            .shadow(color: selected ? DS.Colors.forest.opacity(0.25) : .clear, radius: 14, y: 6)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func planTitle(_ package: Package) -> some View {
        Text(title(for: package))
            .font(DS.Font.system(size: 16, weight: .bold))
            .foregroundStyle(DS.Colors.textPrimary)
    }

    @ViewBuilder
    private func planBadge(_ package: Package) -> some View {
        if let badge = badge(for: package) {
            Text(badge)
                .font(DS.Font.system(size: 10.5, weight: .heavy))
                .tracking(0.4)
                .foregroundStyle(DS.Colors.onForest)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(DS.Colors.forest, in: Capsule())
        }
    }

    private func title(for package: Package) -> String {
        switch term(package) {
        case .annual: "Yearly"
        case .monthly: "Monthly"
        default: "Lifetime"
        }
    }

    private func trialDays(_ package: Package) -> Int? {
        guard store.trialEligibleProductIDs.contains(package.storeProduct.productIdentifier),
              let intro = package.storeProduct.introductoryDiscount,
              intro.paymentMode == .freeTrial else { return nil }
        let period = intro.subscriptionPeriod
        switch period.unit {
        case .day: return period.value
        case .week: return period.value * 7
        case .month: return period.value * 30
        case .year: return period.value * 365
        @unknown default: return nil
        }
    }

    private func badge(for package: Package) -> String? {
        if let days = trialDays(package) { return "\(days) DAYS FREE" }
        return switch term(package) {
        case .annual: savingsPercent.map { "SAVE \($0)%" } ?? "BEST VALUE"
        case .lifetime: "ONE TIME"
        default: nil
        }
    }

    private func detail(for package: Package) -> String {
        if isFamily(package) { return "You and up to 5 family members" }
        return switch term(package) {
        case .annual: package.storeProduct.localizedPricePerMonth.map { "Only \($0) a month" } ?? "Billed once a year"
        case .monthly: "Flexible, cancel anytime"
        default: "Pay once, yours forever"
        }
    }

    private func unit(for package: Package) -> String {
        switch term(package) {
        case .annual: "per year"
        case .monthly: "per month"
        default: "once"
        }
    }

    private var purchaseBar: some View {
        VStack(spacing: 12) {
            Button {
                guard let package = selectedPackage, !isPurchasing else { return }
                isPurchasing = true
                Task {
                    await store.purchase(package)
                    isPurchasing = false
                }
            } label: {
                ZStack {
                    Text(ctaTitle).opacity(isPurchasing ? 0 : 1)
                    if isPurchasing { ProgressView().tint(DS.Colors.onForest) }
                }
            }
            .buttonStyle(.dsPrimary)
            .disabled(selectedPackage == nil)
            .allowsHitTesting(!isPurchasing)

            Text(finePrint)
                .font(DS.Font.system(size: 11.5))
                .foregroundStyle(DS.Colors.textTertiary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 18) {
                Button("Restore purchases") { Task { await store.restorePurchases() } }
                    .font(DS.Font.system(size: 13, weight: .semibold))
                legalLinks
            }
            .foregroundStyle(DS.Colors.textSecondary)
        }
        .padding(.horizontal, DS.Spacing.margin)
        .padding(.top, 14)
        .padding(.bottom, 10)
        .background(alignment: .top) {
            LinearGradient(
                stops: [.init(color: DS.Colors.background.opacity(0), location: 0), .init(color: DS.Colors.background, location: 0.18)],
                startPoint: .top,
                endPoint: .bottom
            )
            .padding(.top, -24)
            .ignoresSafeArea(edges: .bottom)
        }
    }

    private var ctaTitle: String {
        guard let package = selectedPackage else { return "Continue" }
        if trialDays(package) != nil { return "Start free trial" }
        return term(package) == .lifetime ? "Get lifetime access" : "Continue"
    }

    private var finePrint: String {
        guard let package = selectedPackage else { return " " }
        let price = package.storeProduct.localizedPriceString
        if let days = trialDays(package) {
            let period = term(package) == .monthly ? "month" : "year"
            return "\(days) days free, then \(price)/\(period). Cancel anytime in Settings at least a day before the trial ends."
        }
        switch term(package) {
        case .annual: return "\(price) billed yearly. Renews automatically until you cancel in Settings."
        case .monthly: return "\(price) billed monthly. Renews automatically until you cancel in Settings."
        default: return "\(price) one-time payment. No subscription, no renewal."
        }
    }

    private var legalLinks: some View {
        HStack(spacing: 18) {
            Link("Terms", destination: URL(string: "https://rolyn.ostinos.com/terms.html")!)
            Link("Privacy", destination: URL(string: "https://rolyn.ostinos.com/privacy.html")!)
        }
        .font(DS.Font.system(size: 13, weight: .semibold))
    }
}

struct ProSettingsBanner: View {
    @State private var store = RevenueCatManager.shared
    @State private var showsPaywall = false

    var body: some View {
        Button {
            guard !store.hasPro else { return }
            showsPaywall = true
            HapticsEngine.shared.action()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "checkmark.seal.fill")
                    .font(DS.Font.system(size: 18, weight: .bold))
                    .foregroundStyle(DS.Colors.forest)
                    .frame(width: 42, height: 42)
                    .background(DS.Colors.onForest, in: RoundedRectangle(cornerRadius: DS.Radius.icon, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Get Rolyn Pro")
                        .font(DS.Font.system(size: 16, weight: .bold))
                        .foregroundStyle(DS.Colors.onForest)
                    Text("No limits on wallets, receipts and history")
                        .font(DS.Font.system(size: 13))
                        .foregroundStyle(DS.Colors.onForest.opacity(0.75))
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(DS.Font.system(size: 13, weight: .semibold))
                    .foregroundStyle(DS.Colors.onForest.opacity(0.7))
            }
            .padding(16)
            .background(DS.Colors.forest, in: RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showsPaywall) { ProPaywallView() }
    }
}

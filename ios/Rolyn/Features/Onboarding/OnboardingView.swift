import SwiftUI

enum OnboardingGate {
    static let completedKey = "onboarding.completed"
    static let startedKey = "onboarding.started"
    static let stepKey = "onboarding.step"
    static let balanceKey = "onboarding.balance"
    static let resetArgument = "--reset-onboarding"
    static let existingInstallKeys = ["settings.selectedWorkspaceId", "settings.mainCurrency"]

    static func shouldShow(
        defaults: UserDefaults = .standard,
        arguments: [String] = ProcessInfo.processInfo.arguments
    ) -> Bool {
        if arguments.contains(resetArgument) {
            defaults.removeObject(forKey: completedKey)
            defaults.set(true, forKey: startedKey)
            return true
        }
        #if DEBUG
        if DemoData.isEnabled { return false }
        #endif
        if defaults.bool(forKey: completedKey) { return false }
        if !defaults.bool(forKey: startedKey),
           existingInstallKeys.contains(where: { defaults.object(forKey: $0) != nil }) {
            markCompleted(defaults: defaults)
            return false
        }
        defaults.set(true, forKey: startedKey)
        return true
    }

    static func markCompleted(defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: completedKey)
        defaults.removeObject(forKey: stepKey)
        defaults.removeObject(forKey: balanceKey)
    }
}

struct OnboardingView: View {
    let onFinish: () -> Void

    private enum Step: String { case intro, setup, reminders, automatic }

    @State private var settings = AppSettings.shared
    @State private var store = RevenueCatManager.shared
    @State private var step = Step(rawValue: UserDefaults.standard.string(forKey: OnboardingGate.stepKey) ?? "") ?? .intro
    @State private var page = 0
    @AppStorage(OnboardingGate.balanceKey) private var balanceText = ""
    @State private var saveFailed = false
    @State private var showsCurrencyPicker = false
    @State private var showsPaywall = false
    @State private var isFinishing = false
    @FocusState private var balanceFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let storyCount = 3

    var body: some View {
        ZStack {
            AuraBackground()
            VStack(spacing: 0) {
                topBar
                ZStack {
                    switch step {
                    case .intro: intro.transition(stepTransition)
                    case .setup: setup.transition(stepTransition)
                    case .reminders: reminders.transition(stepTransition)
                    case .automatic: automatic.transition(stepTransition)
                    }
                }
                .frame(maxHeight: .infinity)
            }
        }
        .task { settings.applyAppearanceToWindows() }
        .onChange(of: settings.appearance) { _, _ in settings.applyAppearanceToWindows() }
        .sheet(isPresented: $showsCurrencyPicker) {
            NavigationStack {
                CurrencyPickerView(currency: Binding(
                    get: { settings.mainCurrency },
                    set: { settings.mainCurrency = $0 }
                ))
            }
        }
        .fullScreenCover(isPresented: $showsPaywall, onDismiss: { finish() }) { ProPaywallView() }
        .alert("Couldn't save your starting balance", isPresented: $saveFailed) {
            Button("Try again") { finish() }
            Button("Edit amount") { go(to: .setup) }
            Button("Skip", role: .cancel) { finish(savingBalance: false) }
        } message: {
            Text("Check the amount, or skip and set it later in Accounts.")
        }
    }

    private var stepTransition: AnyTransition {
        reduceMotion ? .opacity : .asymmetric(
            insertion: .move(edge: .trailing).combined(with: .opacity),
            removal: .move(edge: .leading).combined(with: .opacity)
        )
    }

    private func go(to next: Step) {
        HapticsEngine.shared.action()
        balanceFocused = false
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.5, dampingFraction: 0.86)) {
            step = next
        }
        UserDefaults.standard.set(next.rawValue, forKey: OnboardingGate.stepKey)
    }

    private var progress: Int {
        switch step {
        case .intro: page
        case .setup: 3
        case .reminders: 4
        case .automatic: 5
        }
    }

    private var topBar: some View {
        HStack(spacing: 16) {
            HStack(spacing: 5) {
                ForEach(0..<5, id: \.self) { index in
                    Capsule()
                        .fill(index <= progress ? DS.Colors.leaf : DS.Colors.textPrimary.opacity(0.12))
                        .frame(height: 3)
                }
            }
            .animation(DS.Motion.snappy, value: progress)
            .accessibilityElement()
            .accessibilityLabel("Step \(min(progress, 4) + 1) of 5")
            Button(step == .automatic ? " " : "Skip") {
                go(to: step == .intro ? .setup : step == .setup ? .reminders : .automatic)
            }
            .font(DS.Font.system(size: 15, weight: .semibold))
            .foregroundStyle(DS.Colors.textSecondary)
            .frame(minWidth: 36, minHeight: DS.Size.iconButton, alignment: .trailing)
            .disabled(step == .automatic)
        }
        .padding(.horizontal, DS.Spacing.margin)
    }

    private var intro: some View {
        VStack(spacing: 0) {
            TabView(selection: $page) {
                StoryPage(lead: "Money,", accent: "finally clear.", line: "Every wallet, every expense, one calm balance.") {
                    BalanceHero(isActive: page == 0)
                }
                .tag(0)
                StoryPage(lead: "Log it in", accent: "two taps.", line: "Type it, say it or snap the receipt.") {
                    QuickAddHero(isActive: page == 1)
                }
                .tag(1)
                StoryPage(lead: "Know what's", accent: "safe today.", line: "A daily amount that keeps the month on track.") {
                    BudgetHero(isActive: page == 2)
                }
                .tag(2)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            Button("Continue") {
                if page < Self.storyCount - 1 {
                    HapticsEngine.shared.action()
                    withAnimation(DS.Motion.spring) { page += 1 }
                } else {
                    go(to: .setup)
                }
            }
            .buttonStyle(.dsPrimary)
            .padding(.horizontal, DS.Spacing.margin)
            .padding(.bottom, 12)
        }
    }

    private var setup: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 34) {
                    Headline(lead: "Three quick", accent: "choices.")
                        .padding(.top, 20)
                    question("You earn in") {
                        Button {
                            showsCurrencyPicker = true
                        } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text(settings.mainCurrency.code)
                                    .font(DS.Font.system(size: 44, weight: .heavy, design: .rounded))
                                    .tracking(-1)
                                    .foregroundStyle(DS.Colors.leaf)
                                Text(CurrencyCatalog.entry(for: settings.mainCurrency.code)?.name ?? "")
                                    .font(DS.Font.system(size: 15, weight: .medium))
                                    .foregroundStyle(DS.Colors.textSecondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right")
                                    .font(DS.Font.system(size: 17, weight: .bold))
                                    .foregroundStyle(DS.Colors.textTertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.dsPressable)
                        .accessibilityLabel("Main currency, \(settings.mainCurrency.code)")
                    }
                    question("Look") {
                        HStack(spacing: 10) {
                            ForEach(AppSettings.Appearance.allCases) { option in
                                AppearanceOption(option: option, selected: settings.appearance == option) {
                                    guard settings.appearance != option else { return }
                                    withAnimation(DS.Motion.snappy) { settings.appearance = option }
                                    HapticsEngine.shared.action()
                                }
                            }
                        }
                    }
                    question("Starting with") {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                TextField("", text: $balanceText, prompt: Text("0").foregroundStyle(DS.Colors.textTertiary))
                                    .keyboardType(.decimalPad)
                                    .font(DS.Font.system(size: 44, weight: .heavy, design: .rounded))
                                    .tracking(-1)
                                    .foregroundStyle(DS.Colors.textPrimary)
                                    .focused($balanceFocused)
                                    .fixedSize()
                                    .accessibilityLabel("Starting balance in \(settings.mainCurrency.code)")
                                Text(settings.mainCurrency.code)
                                    .font(DS.Font.system(size: 20, weight: .bold))
                                    .foregroundStyle(DS.Colors.textTertiary)
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { balanceFocused = true }
                            Capsule()
                                .fill(balanceFocused ? DS.Colors.leaf : DS.Colors.separator)
                                .frame(height: 2)
                            Text("Optional. What's in your main wallet today.")
                                .font(DS.Font.system(size: 13.5))
                                .foregroundStyle(DS.Colors.textTertiary)
                        }
                    }
                }
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            Button("Continue") { go(to: .reminders) }
                .buttonStyle(.dsPrimary)
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.bottom, 12)
        }
    }

    private func question<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(DS.Font.system(size: 15, weight: .semibold))
                .foregroundStyle(DS.Colors.textSecondary)
            content()
        }
    }

    private var reminders: some View {
        VStack(spacing: 0) {
            StoryPage(lead: "Know before", accent: "it charges.", line: "A reminder a few days before any recurring payment, from rent to streaming.") {
                NotificationHero()
            }
            VStack(spacing: 4) {
                Button("Turn on reminders") {
                    Task {
                        let granted = await PaymentReminderScheduler.requestAuthorization()
                        settings.paymentReminders = granted
                        if granted { await PaymentReminderScheduler.refresh(deps: AppDependencies.shared) }
                        go(to: .automatic)
                    }
                }
                .buttonStyle(.dsPrimary)
                Button("Not now") { go(to: .automatic) }
                    .font(DS.Font.system(size: 15, weight: .semibold))
                    .foregroundStyle(DS.Colors.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: DS.Size.iconButton)
            }
            .padding(.horizontal, DS.Spacing.margin)
        }
    }

    private var automatic: some View {
        VStack(spacing: 0) {
            StoryPage(lead: "Log without", accent: "typing.", line: "A Shortcuts automation saves payments for you. Set it up once.") {
                AutomaticCaptureHero()
            }
            VStack(spacing: 4) {
                Button("Open Shortcuts") {
                    if let url = URL(string: "shortcuts://") { UIApplication.shared.open(url) }
                    showPaywallOrFinish()
                }
                .buttonStyle(.dsPrimary)
                .accessibilityIdentifier("onboarding.automatic.open")
                Button("Later") { showPaywallOrFinish() }
                    .font(DS.Font.system(size: 15, weight: .semibold))
                    .foregroundStyle(DS.Colors.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: DS.Size.iconButton)
            }
            .padding(.horizontal, DS.Spacing.margin)
        }
    }

    private func showPaywallOrFinish() {
        if store.hasPro { finish() } else { showsPaywall = true }
    }

    private func finish(savingBalance: Bool = true) {
        guard !isFinishing else { return }
        isFinishing = true
        Task {
            do {
                if savingBalance { try await saveStartingBalance() }
                OnboardingGate.markCompleted()
                onFinish()
            } catch {
                isFinishing = false
                saveFailed = true
            }
        }
    }

    private func saveStartingBalance() async throws {
        let deps = AppDependencies.shared
        let scope = try await deps.activeScope()
        guard scope.accounts.count == 1, var account = scope.accounts.first,
              account.isUntouchedPlaceholder,
              try await deps.accounts.transactionCount(accountId: account.id) == 0
        else { return }
        account.currency = settings.mainCurrency
        let text = balanceText.trimmingCharacters(in: .whitespaces)
        if text.isEmpty {
            account.initialBalance = .zero(account.currency)
        } else {
            guard let magnitude = MoneyStringParser.decimalMagnitude(
                      from: text, minorUnitExponent: account.currency.minorUnitExponent),
                  let money = Money(validating: magnitude, currency: account.currency)
            else { throw CocoaError(.formatting) }
            account.initialBalance = money
        }
        try await deps.accounts.save(account)
        deps.noteDataChanged()
    }
}

private enum Sample {
    static let formatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = "USD"
        formatter.locale = Locale(identifier: "en_US")
        return formatter
    }()

    static func usd(_ value: Double) -> String { formatter.string(from: value as NSNumber) ?? "" }

    static func row(_ title: String, _ subtitle: String, _ amount: String, icon: String = "cart.fill", color: UInt32 = 0x2FA84C) -> HomeViewModel.OperationRow {
        HomeViewModel.OperationRow(
            id: UUID(), title: title, subtitle: subtitle, amountText: amount,
            isIncome: false, isTransfer: false, iconSymbol: icon, iconColorHex: color,
            imageData: nil
        )
    }

    static let balanceRows = [
        row("Coffee", "Main card", "-$5.40", icon: "cup.and.saucer.fill", color: 0x8B5E3C),
        row("Groceries", "Main card", "-$38.46"),
        row("Taxi", "Main card", "-$14.72", icon: "car.fill", color: 0x1E7BE0)
    ]
    static let groceries = row("Groceries", "Food · Main card", "-$12.40")
    static let coffee = row("Coffee", "Main card", "-$5.40", icon: "cup.and.saucer.fill", color: 0x8B5E3C)
    static let curve: [Double] = [0.30, 0.34, 0.31, 0.42, 0.40, 0.47, 0.44, 0.55, 0.52, 0.60, 0.58, 0.70, 0.66, 0.78, 0.86]
}

private func heroMotion(_ reduceMotion: Bool, delay: Double = 0) -> Animation {
    reduceMotion ? .easeOut(duration: 0.25) : .spring(response: 0.6, dampingFraction: 0.82).delay(delay)
}

private struct Headline: View {
    let lead: String
    let accent: String

    var body: some View {
        VStack(alignment: .leading, spacing: -4) {
            Text(lead).foregroundStyle(DS.Colors.textPrimary)
            Text(accent).foregroundStyle(DS.Colors.leaf)
        }
        .font(DS.Font.system(size: 42, weight: .heavy))
        .tracking(-1.2)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

private struct StoryPage<Hero: View>: View {
    let lead: String
    let accent: String
    let line: String
    @ViewBuilder let hero: () -> Hero

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            hero()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            VStack(alignment: .leading, spacing: 10) {
                Headline(lead: lead, accent: accent)
                Text(line)
                    .font(DS.Font.system(size: 16, weight: .medium))
                    .foregroundStyle(DS.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, 24)
        }
        .padding(.horizontal, DS.Spacing.margin)
    }
}

private struct HeroCard<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .dsSurfaceCard(cornerRadius: DS.Radius.card, elevated: true)
    }
}

private struct CountingAmount: View, Animatable {
    var value: Double
    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        Text(Sample.usd(value))
            .font(DS.Font.system(size: 40, weight: .heavy, design: .rounded))
            .tracking(-1)
            .monospacedDigit()
            .foregroundStyle(DS.Colors.textPrimary)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }
}

private struct CurveShape: Shape {
    let points: [Double]
    var closed = false

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard points.count > 1 else { return path }
        let step = rect.width / CGFloat(points.count - 1)
        let location = { (i: Int) in CGPoint(x: CGFloat(i) * step, y: rect.maxY - CGFloat(points[i]) * rect.height) }
        path.move(to: location(0))
        for i in 1..<points.count {
            let previous = location(i - 1), current = location(i)
            let midX = (previous.x + current.x) / 2
            path.addCurve(to: current, control1: CGPoint(x: midX, y: previous.y), control2: CGPoint(x: midX, y: current.y))
        }
        if closed {
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.closeSubpath()
        }
        return path
    }
}

private struct BalanceHero: View {
    let isActive: Bool
    @State private var played = false
    @State private var amount = 0.0
    @State private var drawn: CGFloat = 0
    @State private var rows = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: -18) {
            HeroCard {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Your balance")
                        .font(DS.Font.system(size: 14, weight: .semibold))
                        .foregroundStyle(DS.Colors.textSecondary)
                    CountingAmount(value: amount)
                    ZStack {
                        CurveShape(points: Sample.curve, closed: true)
                            .fill(LinearGradient(colors: [DS.Colors.leaf.opacity(0.22), DS.Colors.leaf.opacity(0)], startPoint: .top, endPoint: .bottom))
                            .opacity(drawn)
                        CurveShape(points: Sample.curve)
                            .trim(from: 0, to: drawn)
                            .stroke(DS.Colors.leaf, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                    }
                    .frame(height: 96)
                    .padding(.top, 8)
                    .padding(.bottom, 26)
                }
                .padding(18)
            }
            VStack(spacing: 0) {
                ForEach(Array(Sample.balanceRows.enumerated()), id: \.offset) { index, row in
                    if index > 0 { RowSeparator(leadingInset: 74) }
                    ActivityRow(row: row)
                        .opacity(index < rows ? 1 : 0)
                        .offset(x: index < rows || reduceMotion ? 0 : 40)
                }
            }
            .padding(.vertical, 4)
            .dsSurfaceCard(cornerRadius: DS.Radius.card, elevated: true)
            .padding(.horizontal, 10)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Balance \(Sample.usd(4280.15)) with recent expenses")
        .onAppear { if isActive { play() } }
        .onChange(of: isActive) { _, active in if active { play() } }
    }

    private func play() {
        guard !played else { return }
        played = true
        if reduceMotion {
            withAnimation(.easeOut(duration: 0.25)) { amount = 4280.15; drawn = 1; rows = 3 }
            return
        }
        withAnimation(.easeOut(duration: 1.3)) { amount = 4280.15 }
        withAnimation(.easeInOut(duration: 1.4).delay(0.15)) { drawn = 1 }
        for index in 1...3 {
            withAnimation(heroMotion(false, delay: 0.5 + Double(index) * 0.14)) { rows = max(rows, index) }
        }
    }
}

private struct QuickAddHero: View {
    let isActive: Bool
    @State private var played = false
    @State private var typed = ""
    @State private var pressed: String?
    @State private var showsCategory = false
    @State private var showsRow = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let keys = ["1", "2", "3", "4", "5", "6", "7", "8", "9", ".", "0", "⌫"]
    private static let target = ["1", "2", ".", "4", "0"]

    var body: some View {
        VStack(spacing: 12) {
            HeroCard {
                VStack(spacing: 14) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(typed.isEmpty ? "0" : typed)
                            .font(DS.Font.system(size: 46, weight: .heavy, design: .rounded))
                            .tracking(-1)
                            .monospacedDigit()
                            .foregroundStyle(typed.isEmpty ? DS.Colors.textTertiary : DS.Colors.textPrimary)
                            .contentTransition(.numericText())
                        Text("$")
                            .font(DS.Font.system(size: 22, weight: .bold))
                            .foregroundStyle(DS.Colors.textTertiary)
                    }
                    .frame(maxWidth: .infinity)
                    HStack(spacing: 8) {
                        CategoryAvatar(icon: "fork.knife", colorHex: 0xF2B233, size: 26)
                        Text("Food")
                            .font(DS.Font.system(size: 14, weight: .semibold))
                            .foregroundStyle(DS.Colors.textPrimary)
                    }
                    .padding(.leading, 5)
                    .padding(.trailing, 12)
                    .padding(.vertical, 5)
                    .background(DS.Colors.pill, in: Capsule())
                    .scaleEffect(showsCategory || reduceMotion ? 1 : 0.5)
                    .opacity(showsCategory ? 1 : 0)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                        ForEach(Self.keys, id: \.self) { key in
                            let shape = RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous)
                            Text(key)
                                .font(DS.Font.system(size: 20, weight: .semibold))
                                .foregroundStyle(DS.Colors.textPrimary)
                                .frame(maxWidth: .infinity)
                                .frame(height: 36)
                                .background(pressed == key ? DS.Colors.leaf.opacity(0.28) : DS.Colors.keypadKey, in: shape)
                                .overlay(shape.strokeBorder(DS.Colors.hairline, lineWidth: 1))
                                .scaleEffect(pressed == key ? 0.94 : 1)
                        }
                    }
                }
                .padding(16)
            }
            VStack(spacing: 0) {
                if showsRow {
                    ActivityRow(row: Sample.groceries)
                        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                    RowSeparator(leadingInset: 74)
                }
                ActivityRow(row: Sample.coffee)
            }
            .padding(.vertical, 4)
            .dsSurfaceCard(cornerRadius: DS.Radius.card, elevated: true)
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Adding a 12.40 dollar Food expense for groceries")
        .onAppear { if isActive { play() } }
        .onChange(of: isActive) { _, active in if active { play() } }
    }

    private func play() {
        guard !played else { return }
        played = true
        if reduceMotion {
            withAnimation(.easeOut(duration: 0.25)) { typed = "12.40"; showsCategory = true; showsRow = true }
            return
        }
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            for key in Self.target {
                withAnimation(.snappy(duration: 0.12)) { pressed = key }
                withAnimation(.snappy(duration: 0.2)) { typed += key }
                try? await Task.sleep(for: .milliseconds(150))
                withAnimation(.easeOut(duration: 0.15)) { pressed = nil }
                try? await Task.sleep(for: .milliseconds(140))
            }
            withAnimation(.spring(response: 0.4, dampingFraction: 0.6)) { showsCategory = true }
            try? await Task.sleep(for: .milliseconds(500))
            withAnimation(.spring(response: 0.5, dampingFraction: 0.8)) { showsRow = true }
        }
    }
}

private struct BudgetHero: View {
    let isActive: Bool
    @State private var played = false
    @State private var filled = false
    @State private var over = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 12) {
            HeroCard {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Safe to spend today")
                        .font(DS.Font.system(size: 14, weight: .semibold))
                        .foregroundStyle(DS.Colors.textSecondary)
                    Text("$21.93")
                        .font(DS.Font.system(size: 52, weight: .heavy, design: .rounded))
                        .tracking(-1.5)
                        .foregroundStyle(DS.Colors.leaf)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text("$658.40 left · 30 days to go")
                        .font(DS.Font.system(size: 13.5))
                        .foregroundStyle(DS.Colors.textTertiary)
                }
                .padding(18)
            }
            budget(icon: "fork.knife", color: 0xF2B233, name: "Food", spent: "$321.60", limit: "$750.00",
                   ratio: filled ? 0.43 : 0, tint: DS.Colors.leaf, footer: "$428.40 left", isOver: false)
            budget(icon: "takeoutbag.and.cup.and.straw.fill", color: 0xE0483F, name: "Delivery", spent: "$66.65", limit: "$60.00",
                   ratio: filled ? 1 : 0, tint: DS.Colors.spent, footer: over ? "Over by $6.65" : "$0.00 left", isOver: over)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Safe to spend today 21 dollars 93. Food budget 321 of 750. Delivery is over by 6 dollars 65.")
        .onAppear { if isActive { play() } }
        .onChange(of: isActive) { _, active in if active { play() } }
    }

    private func budget(icon: String, color: UInt32, name: String, spent: String, limit: String, ratio: Double, tint: Color, footer: String, isOver: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                CategoryAvatar(icon: icon, colorHex: color, size: 38)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name)
                        .font(DS.Font.system(size: 16, weight: .semibold))
                        .foregroundStyle(DS.Colors.textPrimary)
                    Text("\(spent) of \(limit)")
                        .font(DS.Font.system(size: 13))
                        .foregroundStyle(DS.Colors.textSecondary)
                }
                Spacer(minLength: 8)
                if isOver {
                    Text("Over")
                        .font(DS.Font.system(size: 12, weight: .bold))
                        .foregroundStyle(DS.Colors.spent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(DS.Colors.spentTint, in: Capsule())
                        .transition(.scale.combined(with: .opacity))
                }
            }
            BudgetProgressBar(ratio: ratio, tint: tint)
            Text(footer)
                .font(DS.Font.system(size: 12.5, weight: isOver ? .semibold : .regular))
                .foregroundStyle(isOver ? DS.Colors.spent : DS.Colors.textTertiary)
                .contentTransition(.opacity)
        }
        .padding(16)
        .dsSurfaceCard(cornerRadius: DS.Radius.card, elevated: true)
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                .strokeBorder(isOver ? DS.Colors.spent.opacity(0.55) : .clear, lineWidth: 1.5)
        )
        .scaleEffect(isOver && !reduceMotion ? 1.02 : 1)
    }

    private func play() {
        guard !played else { return }
        played = true
        if reduceMotion {
            filled = true
            withAnimation(.easeOut(duration: 0.25)) { over = true }
            return
        }
        Task {
            try? await Task.sleep(for: .milliseconds(200))
            filled = true
            try? await Task.sleep(for: .milliseconds(1100))
            withAnimation(.spring(response: 0.45, dampingFraction: 0.6)) { over = true }
            HapticsEngine.shared.action()
        }
    }
}

private struct NotificationHero: View {
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 10) {
            banner(title: "Music streaming renews tomorrow", body: "$10.99 from Main card", time: "now")
                .offset(y: shown || reduceMotion ? 0 : -160)
                .opacity(shown ? 1 : 0)
            banner(title: "Rent is due in 3 days", body: "$1,250.00 from Main card", time: "9:41")
                .scaleEffect(0.94)
                .opacity(shown ? 0.55 : 0)
                .offset(y: shown || reduceMotion ? 0 : -60)
        }
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Notification: Music streaming renews tomorrow, 10 dollars 99")
        .onAppear {
            withAnimation(reduceMotion ? .easeOut(duration: 0.25) : .spring(response: 0.7, dampingFraction: 0.72).delay(0.35)) { shown = true }
        }
    }

    private func banner(title: String, body: String, time: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image("IconDaylight")
                .resizable()
                .frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text("Rolyn")
                        .font(DS.Font.system(size: 13, weight: .semibold))
                        .foregroundStyle(DS.Colors.textSecondary)
                    Spacer()
                    Text(time)
                        .font(DS.Font.system(size: 12.5))
                        .foregroundStyle(DS.Colors.textTertiary)
                }
                Text(title)
                    .font(DS.Font.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                Text(body)
                    .font(DS.Font.system(size: 14.5))
                    .foregroundStyle(DS.Colors.textSecondary)
            }
        }
        .padding(14)
        .dsSurfaceCard(cornerRadius: DS.Radius.card, elevated: true)
    }
}

private struct AppearanceOption: View {
    let option: AppSettings.Appearance
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                preview
                    .frame(height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous)
                            .strokeBorder(selected ? DS.Colors.leaf : DS.Colors.separator, lineWidth: selected ? 2.5 : 1)
                    )
                Text(option.title)
                    .font(DS.Font.system(size: 17, weight: selected ? .heavy : .semibold))
                    .foregroundStyle(selected ? DS.Colors.textPrimary : DS.Colors.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.dsPressable)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var preview: some View {
        switch option {
        case .light: mini(.light)
        case .dark: mini(.dark)
        case .system:
            HStack(spacing: 0) {
                mini(.light)
                mini(.dark)
            }
        }
    }

    private func mini(_ scheme: ColorScheme) -> some View {
        ZStack(alignment: .topLeading) {
            DS.Colors.background
            VStack(alignment: .leading, spacing: 5) {
                Capsule().fill(DS.Colors.textPrimary).frame(width: 26, height: 5)
                Capsule().fill(DS.Colors.leaf).frame(width: 18, height: 5)
                RoundedRectangle(cornerRadius: 4).fill(DS.Colors.card).frame(height: 16)
            }
            .padding(8)
        }
        .environment(\.colorScheme, scheme)
    }
}

private struct AutomaticCaptureHero: View {
    private var rows: [(String, String, String)] {
        let applePay = ("wave.3.right", "Apple Pay", "Automation: Wallet transaction → Log Apple Pay Purchase")
        let others = [
            ("message", "Bank SMS", "Automation: Message from your bank → Log Bank Message"),
            ("camera.viewfinder", "Any notification", "Screenshot it and pick it in Olyn"),
        ]
        return UIDevice.current.userInterfaceIdiom == .phone ? [applePay] + others : others
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                if index > 0 { DS.Colors.separator.frame(height: 1).padding(.leading, 52) }
                HStack(spacing: 14) {
                    Image(systemName: row.0)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(DS.Colors.accent)
                        .frame(width: 38, height: 38)
                        .background(DS.Colors.leafSoft, in: RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.1).font(.headline).foregroundStyle(DS.Colors.textPrimary)
                        Text(row.2).font(.footnote).foregroundStyle(DS.Colors.textSecondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 12)
            }
        }
        .padding(.horizontal, 16)
        .background(DS.Colors.card, in: RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
        .padding(.horizontal, DS.Spacing.margin)
        .accessibilityElement(children: .combine)
    }
}

import SwiftUI

struct SettingsView: View {
    let deps: AppDependencies
    var showsDoneButton: Bool = true
    @State private var settings = AppSettings.shared
    @State private var store = RevenueCatManager.shared
    @State private var showsWhatsNew = false
    @State private var showsCustomerCenter = false
    @State private var copiedSupportID = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                AuraBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        if !store.hasPro {
                            ProSettingsBanner()
                        }

                        groupedSection(title: "Accounts & currency") {
                            mainCurrencyRow
                            groupedDivider
                            convertCurrenciesRow
                            groupedDivider
                            catalogLink(icon: "creditcard.fill", title: "Accounts", tint: DS.Colors.Icon.blue) {
                                AccountsView(deps: deps)
                            }
                            groupedDivider
                            catalogLink(icon: "square.stack.3d.up.fill", title: "Workspaces", tint: DS.Colors.Icon.indigo) {
                                WorkspacesView(deps: deps)
                            }
                        }

                        groupedSection(title: "Planning") {
                            catalogLink(icon: "bubble.left.and.text.bubble.right", title: "Olyn AI", tint: DS.Colors.Icon.teal) {
                                AskView(deps: deps)
                            }
                            groupedDivider
                            catalogLink(icon: "house.and.flag.fill", title: "Loans", tint: DS.Colors.Icon.blue) {
                                LoansView(deps: deps)
                            }
                            groupedDivider
                            catalogLink(icon: "square.grid.2x2.fill", title: "Categories", tint: DS.Colors.Icon.purple) {
                                CategoriesView(deps: deps)
                            }
                            groupedDivider
                            catalogLink(icon: "chart.pie.fill", title: "Budgets", tint: DS.Colors.Icon.teal) {
                                BudgetsView(deps: deps)
                            }
                            groupedDivider
                            catalogLink(icon: "flag.checkered", title: "Goals", tint: DS.Colors.Icon.green) {
                                GoalsView(deps: deps)
                            }
                            groupedDivider
                            catalogLink(icon: "calendar", title: "Time Frames", tint: DS.Colors.Icon.red) {
                                TimeFramesView()
                            }
                        }

                        groupedSection(title: "Personalization") {
                            catalogLink(icon: "paintbrush.fill", title: "Appearance", tint: DS.Colors.Icon.pink) {
                                AppearanceView()
                            }
                            #if !targetEnvironment(macCatalyst)
                            groupedDivider
                            catalogLink(icon: "app.badge.fill", title: "App Icon", tint: DS.Colors.Icon.purple) {
                                AppIconView()
                            }
                            #endif
                            groupedDivider
                            catalogLink(icon: "slider.horizontal.3", title: "Home screen", tint: DS.Colors.Icon.green) {
                                homeScreenSettings
                            }
                            groupedDivider
                            catalogLink(icon: "widget.small", title: "Widgets", tint: DS.Colors.Icon.blue) {
                                widgetSettings
                            }
                        }

                        groupedSection(title: "Payments") {
                            #if targetEnvironment(macCatalyst)
                            catalogLink(icon: "menubar.rectangle", title: "Menu bar", tint: DS.Colors.Icon.indigo) {
                                menuBarSettings
                            }
                            groupedDivider
                            #else
                            if UIDevice.current.userInterfaceIdiom == .phone {
                                catalogLink(icon: "wallet.bifold.fill", title: "Wallet & Apple Pay", tint: DS.Colors.Icon.indigo) {
                                    ApplePayAutomationView(deps: deps)
                                }
                                groupedDivider
                            }
                            catalogLink(icon: "building.columns.fill", title: "Bank notifications", tint: DS.Colors.Icon.green) {
                                BankNotificationsView()
                            }
                            groupedDivider
                            #endif
                            catalogLink(icon: "bell.badge.fill", title: "Recurring payments", tint: DS.Colors.Icon.orange) {
                                reminderSettings
                            }
                        }

                        groupedSection(title: "Privacy") {
                            appLockRow
                            groupedDivider
                            brandLogosRow
                        }

                        groupedSection(title: "Data") {
                            catalogLink(icon: "square.and.arrow.down", title: "Import", tint: DS.Colors.Icon.blue) {
                                ImportView(deps: deps)
                            }
                            groupedDivider
                            catalogLink(icon: "externaldrive.fill", title: "Data management", tint: DS.Colors.Icon.teal) {
                                DataManagementView(deps: deps)
                            }
                        }

                        if store.hasPro {
                            groupedSection(title: "Purchases") {
                                Button { showsCustomerCenter = true } label: {
                                    row(icon: "creditcard.fill",
                                        title: store.hasSubscription ? "Manage subscription" : "Manage purchases",
                                        tint: DS.Colors.Icon.green)
                                }
                                .buttonStyle(.dsRow)
                            }
                        }

                        footer
                    }
                    .padding(.horizontal, DS.Spacing.margin)
                    .padding(.top, 12)
                    .padding(.bottom, 32)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showsWhatsNew) { WhatsNewView() }
            .sheet(isPresented: $showsCustomerCenter) { RolynCustomerCenterView() }
            .toolbar {
                if showsDoneButton {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { dismiss() } label: {
                            Image(systemName: "chevron.left")
                                .font(DS.Font.system(size: 16, weight: .semibold))
                                .foregroundStyle(DS.Colors.textPrimary)
                        }
                    }
                }
            }
        }
    }

    private var homeScreenSettings: some View {
        settingsPage(title: "Home screen") {
            groupedCard {
                catalogLink(icon: "slider.horizontal.3", title: "Home shortcuts", tint: DS.Colors.Icon.green) {
                    HomeShortcutsView()
                }
                groupedDivider
                catalogLink(icon: "hand.tap.fill", title: "Action buttons", tint: DS.Colors.Icon.orange) {
                    ActionButtonsView()
                }
                groupedDivider
                toggleRow(
                    icon: "chart.line.uptrend.xyaxis", tint: DS.Colors.Icon.indigo,
                    title: "Free to spend", subtitle: "Show what is left until payday on Home",
                    isOn: Binding(get: { settings.showsHomeForecast }, set: { settings.showsHomeForecast = $0 })
                )
                .accessibilityIdentifier("settings.homeForecast")
            }
        }
    }

    private var widgetSettings: some View {
        settingsPage(title: "Widgets") {
            groupedCard {
                catalogLink(icon: "bolt.fill", title: "Quick expenses", tint: DS.Colors.Icon.orange) {
                    QuickTemplatesView(deps: deps)
                }
            }
            groupedSection(title: "Quick Log categories") {
                ForEach(Array(AppSettings.QuickLogCategories.allCases.enumerated()), id: \.element.id) { index, option in
                    if index > 0 {
                        DS.Colors.separator
                            .frame(height: 1)
                            .padding(.leading, Layout.rowInset)
                    }
                    quickLogChoiceRow(option)
                }
            }
        }
    }

    private func quickLogChoiceRow(_ option: AppSettings.QuickLogCategories) -> some View {
        let isActive = settings.quickLogCategories == option
        return Button {
            settings.quickLogCategories = option
            HapticsEngine.shared.action()
        } label: {
            HStack(spacing: Layout.iconGap) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.title)
                        .font(DS.Font.system(size: 15, weight: .semibold))
                        .foregroundStyle(DS.Colors.textPrimary)
                    Text(option.subtitle)
                        .font(DS.Font.system(size: 13))
                        .foregroundStyle(DS.Colors.textTertiary)
                }
                Spacer(minLength: 8)
                if isActive {
                    Image(systemName: "checkmark.circle.fill")
                        .font(DS.Font.system(size: 18, weight: .semibold))
                        .foregroundStyle(DS.Colors.accent)
                }
            }
            .padding(.horizontal, Layout.rowInset)
            .frame(minHeight: Layout.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(DS.Motion.snappy, value: isActive)
    }

    #if targetEnvironment(macCatalyst)
    private var menuBarSettings: some View {
        settingsPage(title: "Menu bar") {
            groupedCard {
                toggleRow(
                    icon: "menubar.rectangle", tint: DS.Colors.Icon.indigo,
                    title: "Show in menu bar", subtitle: "Today's spending, a new expense and your quick expenses",
                    isOn: Binding(
                        get: { settings.showsMenuBarItem },
                        set: { settings.showsMenuBarItem = $0; MacMenuBar.shared.apply() }
                    )
                )
                groupedDivider
                toggleRow(
                    icon: "keyboard", tint: DS.Colors.Icon.orange,
                    title: "Add from any app", subtitle: "Press Control-Option-E to start a new expense",
                    isOn: Binding(
                        get: { settings.usesGlobalAddShortcut },
                        set: { settings.usesGlobalAddShortcut = $0; MacMenuBar.shared.apply() }
                    )
                )
            }
        }
    }
    #endif

    private var reminderSettings: some View {
        settingsPage(title: "Recurring payments") {
            groupedCard {
                reminderLeadRow
                groupedDivider
                paymentRemindersRow
            }
        }
    }

    private func settingsPage<Content: View>(
        title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        ZStack {
            AuraBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 24, content: content)
                    .padding(.horizontal, DS.Spacing.margin)
                    .padding(.top, 12)
                    .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private enum Layout {
        static let rowHeight: CGFloat = 56
        static let cardRadius = DS.Radius.card
        static let icon: CGFloat = 30
        static let iconGap: CGFloat = 12
        static let rowInset: CGFloat = 16
        static var separatorInset: CGFloat { rowInset + icon + iconGap }
    }

    private func groupedSection<Content: View>(
        title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(DS.Font.system(size: 13, weight: .semibold))
                .foregroundStyle(DS.Colors.textSecondary)
                .padding(.leading, 6)
                .accessibilityAddTraits(.isHeader)
            groupedCard(content: content)
        }
    }

    private func groupedCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0, content: content)
            .padding(.vertical, 6)
            .clipShape(RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous))
            .dsSurfaceCard(cornerRadius: Layout.cardRadius)
    }

    private var groupedDivider: some View {
        DS.Colors.separator
            .frame(height: 1)
            .padding(.leading, Layout.separatorInset)
    }

    private func catalogLink<Destination: View>(
        icon: String,
        title: String,
        tint: Color,
        @ViewBuilder destination: () -> Destination
    ) -> some View {
        NavigationLink {
            destination()
        } label: {
            row(icon: icon, title: title, tint: tint)
        }
        .buttonStyle(.dsRow)
    }

    private var appLockRow: some View {
        HStack(spacing: Layout.iconGap) {
            Image(systemName: AppLock.unlockSymbol)
                .font(DS.Font.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: Layout.icon, height: Layout.icon)
                .background(
                    DS.Colors.Icon.indigo,
                    in: RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous)
                )

            VStack(alignment: .leading, spacing: 2) {
                Text(AppLock.requireUnlockTitle)
                    .font(DS.Font.system(size: 15, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                if !AppLock.isAvailable {
                    Text(AppLock.unlockSetupHint)
                        .font(DS.Font.system(size: 13))
                        .foregroundStyle(DS.Colors.textTertiary)
                }
            }

            Spacer(minLength: 8)

            Toggle("", isOn: Binding(
                get: { settings.appLockEnabled },
                set: {
                    settings.appLockEnabled = $0
                    #if targetEnvironment(macCatalyst)
                    MacMenuBar.shared.refresh()
                    #endif
                }
            ))
            .labelsHidden()
            .tint(DS.Colors.Icon.green)
            .disabled(!AppLock.isAvailable)
        }
        .padding(.horizontal, Layout.rowInset)
        .padding(.vertical, 10)
        .frame(minHeight: Layout.rowHeight)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var brandLogosRow: some View {
        toggleRow(
            icon: "storefront", tint: DS.Colors.Icon.teal,
            title: "Brand logos", subtitle: "Find them automatically by name",
            isOn: Binding(get: { settings.brandLogoLookup }, set: { settings.brandLogoLookup = $0 })
        )
    }

    private func toggleRow(
        icon: String, tint: Color, title: LocalizedStringKey, subtitle: LocalizedStringKey, isOn: Binding<Bool>
    ) -> some View {
        HStack(spacing: Layout.iconGap) {
            Image(systemName: icon)
                .font(DS.Font.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: Layout.icon, height: Layout.icon)
                .background(tint, in: RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(DS.Font.system(size: 15, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                Text(subtitle)
                    .font(DS.Font.system(size: 13))
                    .foregroundStyle(DS.Colors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Toggle("", isOn: isOn)
                .labelsHidden()
                .tint(DS.Colors.Icon.green)
        }
        .padding(.horizontal, Layout.rowInset)
        .padding(.vertical, 10)
        .frame(minHeight: Layout.rowHeight)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var convertCurrenciesRow: some View {
        toggleRow(
            icon: "arrow.left.arrow.right", tint: DS.Colors.Icon.teal,
            title: "Convert currencies", subtitle: "Count accounts in other currencies in your totals",
            isOn: Binding(
                get: { settings.convertsCurrencies },
                set: { settings.convertsCurrencies = $0; deps.noteDataChanged() }
            )
        )
        .accessibilityIdentifier("settings.convertCurrencies")
    }

    private var mainCurrencyRow: some View {
        NavigationLink {
            CurrencyPickerView(currency: Binding(
                get: { settings.mainCurrency },
                set: { settings.mainCurrency = $0 }
            ))
        } label: {
            HStack(spacing: Layout.iconGap) {
                Image(systemName: "dollarsign.circle.fill")
                    .font(DS.Font.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: Layout.icon, height: Layout.icon)
                    .background(
                        DS.Colors.Icon.green,
                        in: RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous)
                    )
                Text("Main currency")
                    .font(DS.Font.system(size: 15, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                Spacer(minLength: 8)
                Text(settings.mainCurrency.code)
                    .font(DS.Font.system(size: 15))
                    .foregroundStyle(DS.Colors.textSecondary)
                Image(systemName: "chevron.right")
                    .font(DS.Font.system(size: 13, weight: .semibold))
                    .foregroundStyle(DS.Colors.textSecondary)
            }
            .padding(.horizontal, Layout.rowInset)
            .padding(.vertical, 10)
            .frame(minHeight: Layout.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var paymentRemindersRow: some View {
        HStack(spacing: Layout.iconGap) {
            Image(systemName: "bell.badge.fill")
                .font(DS.Font.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: Layout.icon, height: Layout.icon)
                .background(
                    DS.Colors.Icon.orange,
                    in: RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous)
                )

            VStack(alignment: .leading, spacing: 2) {
                Text("Payment reminders")
                    .font(DS.Font.system(size: 15, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                Text("Notify before a recurring payment charges")
                    .font(DS.Font.system(size: 13))
                    .foregroundStyle(DS.Colors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Toggle("", isOn: Binding(
                get: { settings.paymentReminders },
                set: { newValue in
                    settings.paymentReminders = newValue
                    Task {
                        if newValue {
                            let granted = await PaymentReminderScheduler.requestAuthorization()
                            if !granted { settings.paymentReminders = false; return }
                        }
                        await PaymentReminderScheduler.refresh(deps: deps)
                    }
                }
            ))
            .labelsHidden()
            .tint(DS.Colors.Icon.green)
        }
        .padding(.horizontal, Layout.rowInset)
        .padding(.vertical, 10)
        .frame(minHeight: Layout.rowHeight)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var reminderLeadRow: some View {
        HStack(spacing: Layout.iconGap) {
            Image(systemName: "calendar.badge.clock")
                .font(DS.Font.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: Layout.icon, height: Layout.icon)
                .background(
                    DS.Colors.Icon.indigo,
                    in: RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous)
                )
            Text("Show upcoming")
                .font(DS.Font.system(size: 15, weight: .semibold))
                .foregroundStyle(DS.Colors.textPrimary)
            Spacer(minLength: 8)
            Menu {
                ForEach(Self.leadOptions, id: \.value) { option in
                    Button(option.label) {
                        settings.reminderLeadDays = option.value
                        Task { await PaymentReminderScheduler.refresh(deps: deps) }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(Self.leadLabel(settings.reminderLeadDays))
                        .font(DS.Font.system(size: 15))
                        .foregroundStyle(DS.Colors.textPrimary)
                        .fixedSize()
                    Image(systemName: "chevron.up.chevron.down")
                        .font(DS.Font.system(size: 12, weight: .semibold))
                        .foregroundStyle(DS.Colors.textSecondary)
                }
            }
        }
        .padding(.horizontal, Layout.rowInset)
        .padding(.vertical, 10)
        .frame(minHeight: Layout.rowHeight)
        .contentShape(Rectangle())
    }

    private static let leadOptions: [(value: Int, label: String)] = [
        (5, "5 days"),
        (7, "1 week"),
        (14, "2 weeks"),
        (30, "1 month"),
    ]

    private static func leadLabel(_ days: Int) -> String {
        leadOptions.first { $0.value == days }?.label ?? "\(days) days"
    }

    private var footer: some View {
        VStack(spacing: 6) {
            HStack(spacing: 5) {
                Text(AppInfo.versionLine)
                    .foregroundStyle(DS.Colors.textTertiary)
                Text("·")
                    .foregroundStyle(DS.Colors.textTertiary)
                Button { showsWhatsNew = true } label: {
                    Text("What's New")
                        .font(DS.Font.system(size: 13, weight: .semibold))
                        .foregroundStyle(DS.Colors.textPrimary)
                        .padding(.horizontal, 4)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Text(AppInfo.madeWith)
                .foregroundStyle(DS.Colors.textTertiary)
            HStack(spacing: 14) {
                Link("Privacy Policy", destination: URL(string: "https://rolyn.ostinos.com/privacy.html")!)
                Link("Terms of Use", destination: URL(string: "https://rolyn.ostinos.com/terms.html")!)
            }
            .foregroundStyle(DS.Colors.textSecondary)
            if let id = store.customerID {
                Button {
                    UIPasteboard.general.string = id
                    copiedSupportID = true
                } label: {
                    Text(copiedSupportID ? "Support ID copied" : "Copy support ID")
                        .foregroundStyle(DS.Colors.textTertiary)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings.copySupportID")
            }
        }
        .font(DS.Font.system(size: 13))
        .frame(maxWidth: .infinity)
        .padding(.top, 10)
    }

    private func row(icon: String, title: String, tint: Color) -> some View {
        HStack(spacing: Layout.iconGap) {
            Image(systemName: icon)
                .font(DS.Font.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: Layout.icon, height: Layout.icon)
                .background(
                    tint,
                    in: RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous)
                )
            Text(title)
                .font(DS.Font.system(size: 15, weight: .semibold))
                .foregroundStyle(DS.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Image(systemName: "chevron.right")
                .font(DS.Font.system(size: 13, weight: .semibold))
                .foregroundStyle(DS.Colors.textSecondary)
        }
        .padding(.horizontal, Layout.rowInset)
        .padding(.vertical, 10)
        .frame(minHeight: Layout.rowHeight)
        .contentShape(Rectangle())
    }
}

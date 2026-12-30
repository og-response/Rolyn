import SwiftUI
import AppIntents
import UIKit

struct ApplePayAutomationView: View {
    private let deps: AppDependencies
    @State private var model: ApplePayAutomationViewModel
    @State private var accountPicker: AccountSelection?
    @State private var editingCard: EditingCard?
    @State private var installation: Installation?
    @State private var showsManualSetup = false
    @State private var pendingPickerError: String?
    @State private var pendingPaywall = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    init(deps: AppDependencies) {
        self.deps = deps
        _model = State(initialValue: ApplePayAutomationViewModel(deps: deps))
    }

    var body: some View {
        ZStack {
            AuraBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    statusCard
                    accountSection
                    setupSection
                    cardsSection
                    helpSection
                }
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
        }
        .navigationTitle("Wallet & Apple Pay")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: deps.dataRevision) { await model.load() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await model.load() } }
        }
        .sheet(item: $accountPicker, onDismiss: showPickerResult) { selection in accountSheet(for: selection) }
        .sheet(item: $editingCard, onDismiss: showPickerResult) { card in categorySheet(for: card.id) }
        .sheet(item: $installation) { item in
            ApplePayShortcutInstaller(url: item.url, onFailure: { message in
                installation = nil
                model.errorMessage = message
            }, onHandoff: { model.markSetupStarted(for: item.method) })
        }
        .sheet(isPresented: $model.showsPaywall) { ProPaywallView() }
        .alert("Payment setup", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { model.errorMessage = nil }
            Button("Try again") {
                model.errorMessage = nil
                Task { await model.load() }
            }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                icon("wallet.bifold.fill", tint: DS.Colors.Icon.green, size: 44)
                VStack(alignment: .leading, spacing: 5) {
                    Text(model.statusTitle)
                        .font(DS.Font.system(size: 17, weight: .semibold))
                        .foregroundStyle(DS.Colors.textPrimary)
                    Text(model.statusDetail)
                        .font(DS.Font.system(size: 13))
                        .foregroundStyle(DS.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if model.hasSavedPayment && model.issue == nil {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(DS.Colors.green)
                        .accessibilityLabel("Payment received")
                }
            }
            if let issue = model.issue {
                Label(issue, systemImage: "exclamationmark.circle.fill")
                    .font(DS.Font.system(size: 13, weight: .medium))
                    .foregroundStyle(DS.Colors.Icon.orange)
                    .fixedSize(horizontal: false, vertical: true)
                if model.canRetryPendingPayments {
                    Button("Retry pending payments") { Task { await model.retryPendingPayments() } }
                        .font(DS.Font.system(size: 14, weight: .semibold))
                        .foregroundStyle(DS.Colors.green)
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("applePay.retry")
                }
            }
        }
        .padding(DS.Spacing.cardPadding)
        .dsSurfaceCard(cornerRadius: DS.Radius.card)
        .accessibilityIdentifier("applePay.status")
    }

    private var accountSection: some View {
        section("1 · Payment account") {
            Button { accountPicker = AccountSelection(card: nil) } label: {
                HStack(spacing: 12) {
                    icon("creditcard.fill", tint: DS.Colors.Icon.blue)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.destinationName)
                            .font(DS.Font.system(size: 16, weight: .semibold))
                            .foregroundStyle(DS.Colors.textPrimary)
                        Text(model.destinationDetail)
                            .font(DS.Font.system(size: 13))
                            .foregroundStyle(DS.Colors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(DS.Font.system(size: 12, weight: .semibold))
                        .foregroundStyle(DS.Colors.textTertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!model.isLoaded)
            .accessibilityIdentifier("applePay.paymentAccount")
            Text("Apple Pay, bank notifications and bank messages stay in this workspace when you change the Home screen. Other currencies use a matching account here.")
                .font(DS.Font.system(size: 13))
                .foregroundStyle(DS.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var setupSection: some View {
        section("2 · Enable automatic logging") {
            if model.supportsWalletNotifications {
                Picker("Capture payments from", selection: Binding(
                    get: { model.method }, set: { model.selectMethod($0) }
                )) {
                    Text("Wallet notifications").tag(ApplePayAutomationViewModel.Method.walletNotification)
                    Text("Card tap").tag(ApplePayAutomationViewModel.Method.cardTap)
                }
                .pickerStyle(.menu)
                .tint(DS.Colors.green)
                .accessibilityIdentifier("applePay.captureMethod")
            }
            Text(model.method == .walletNotification
                ? "In-store and online purchases when your bank sends a payment notification to Wallet."
                : "Contactless payments made with this iPhone. Online purchases are not included.")
                .font(DS.Font.system(size: 14))
                .foregroundStyle(DS.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            Button(action: continueSetup) {
                Label(setupButtonTitle, systemImage: hasExistingSetup ? "arrow.up.forward.app" : "plus")
            }
            .buttonStyle(.dsPrimary)
            .disabled(!model.isLoaded)
            .accessibilityIdentifier("applePay.connectWallet")
            if hasExistingSetup {
                DisclosureGroup(hasPreparedShortcut ? "Can't find \(shortcutMode.resourceName)?" : "Use the prepared shortcut") {
                    VStack(alignment: .leading, spacing: 10) {
                        helpText(hasPreparedShortcut
                            ? "If you already added the shortcut, keep that copy and enable its automation. Add another copy only if the original is missing; two enabled copies can log a payment twice."
                            : "Your existing automation can keep logging payments. To switch to the prepared shortcut, turn off the old automation first so a payment isn't logged twice.")
                        Button(hasPreparedShortcut ? "Add \(shortcutMode.resourceName) again" : "Add \(shortcutMode.resourceName)", action: installPreparedShortcut)
                            .font(DS.Font.system(size: 14, weight: .semibold))
                            .foregroundStyle(DS.Colors.green)
                            .buttonStyle(.plain)
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("applePay.reinstallShortcut")
                    }
                    .padding(.top, 8)
                }
                .tint(DS.Colors.green)
            }
            if !hasExistingSetup {
                setupStep(1, title: "Add \(shortcutMode.resourceName)", detail: "Choose Shortcuts in the menu, then tap Add Shortcut. Payment fields are already connected.")
            }
            if !hasPreparedShortcut && hasExistingSetup {
                helpText("Open your existing automation in Shortcuts and make sure it runs automatically. Rolyn confirms the connection when this method saves a payment.")
            } else if model.method == .walletNotification {
                setupStep(hasPreparedShortcut ? 1 : 2, title: "Turn on the Wallet automation", detail: "Open Rolyn Wallet in Shortcuts. Tap the arrow beside Wallet in the notification trigger, then turn Automation on. The \"Automation is turned off\" warning should disappear.")
                setupStep(hasPreparedShortcut ? 2 : 3, title: "Check access while locked", detail: "Open the shortcut's Info → Privacy. Make sure Allow Running When Locked is on so a payment can be saved without opening Rolyn.")
            } else {
                setupStep(hasPreparedShortcut ? 1 : 2, title: "Choose your cards once", detail: tapTriggerInstruction)
                setupStep(hasPreparedShortcut ? 2 : 3, title: "Run the prepared shortcut", detail: tapActionInstruction)
            }
            Text("iOS requires you to enable the automation once in Shortcuts. After that, pay normally: Rolyn saves the expense, selects its category and adds the card here automatically.")
                .font(DS.Font.system(size: 13))
                .foregroundStyle(DS.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if model.supportsWalletNotifications {
                Text("When switching methods, turn off the previous automation in Shortcuts to avoid logging a purchase twice.")
                    .font(DS.Font.system(size: 13))
                    .foregroundStyle(DS.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var shortcutMode: ApplePayShortcutPackage.Mode {
        model.method == .walletNotification ? .wallet : .cardTap
    }

    private var hasPreparedShortcut: Bool { model.hasPreparedShortcut }

    private var hasExistingSetup: Bool {
        hasPreparedShortcut || model.setupStarted || model.hasReceivedEvent || model.hasSavedPayment
    }

    private var setupButtonTitle: String {
        if model.hasSavedPayment { return "Open in Shortcuts" }
        return hasExistingSetup ? "Continue setup" : "Add to Shortcuts"
    }

    private var tapTriggerInstruction: String {
        if #available(iOS 27.0, *) {
            return "Open Rolyn Apple Pay in Shortcuts → Edit → Automation → Wallet → When I tap. Select the cards you use for purchases."
        }
        if #available(iOS 26.0, *) {
            return "In Shortcuts, open Automation → + → Wallet → When I tap. Select your cards and choose Run Immediately."
        }
        return "In Shortcuts, open Automation → + → Transaction. Select your cards and choose Run Immediately."
    }

    private var tapActionInstruction: String {
        if #available(iOS 27.0, *) {
            return "Turn the automation on. In Info → Privacy, make sure Allow Running When Locked is on. The shortcut already receives and connects your payment details."
        }
        return "Tap Next and choose the existing Rolyn Apple Pay shortcut. Keep Run Immediately enabled. The prepared shortcut receives and connects the payment details for you."
    }

    private var paymentFields: some View {
        VStack(alignment: .leading, spacing: 8) {
            fieldMapping("Amount", value: "Shortcut Input → Amount → Currency Amount")
            fieldMapping("Currency", value: "Shortcut Input → Amount → Currency Code")
            fieldMapping("Merchant", value: "Shortcut Input → Merchant")
            fieldMapping("Card", value: "Shortcut Input → Card or Pass")
        }
        .padding(12)
        .background(DS.Colors.tray, in: RoundedRectangle(cornerRadius: DS.Radius.chip))
    }

    @ViewBuilder private var cardsSection: some View {
        section("Cards & accounts") {
            if model.cards.isEmpty {
                Label("Cards appear automatically after a payment", systemImage: "creditcard")
                    .font(DS.Font.system(size: 14, weight: .medium))
                    .foregroundStyle(DS.Colors.textPrimary)
                Text("New cards use your payment account. You can change each card's account here without typing card numbers.")
                    .font(DS.Font.system(size: 13))
                    .foregroundStyle(DS.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(model.cards) { card in
                    cardRow(card)
                    if card.id != model.cards.last?.id { divider }
                }
            }
        }
    }

    private func cardRow(_ card: ApplePayAutomationViewModel.CardRow) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(card.id, systemImage: "creditcard.fill")
                .font(DS.Font.system(size: 15, weight: .semibold))
                .foregroundStyle(DS.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Button { accountPicker = AccountSelection(card: card.id) } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(card.accountName)
                            .font(DS.Font.system(size: 14, weight: .semibold))
                            .foregroundStyle(card.needsAccount ? DS.Colors.Icon.orange : DS.Colors.textPrimary)
                        Text(card.accountDetail)
                            .font(DS.Font.system(size: 12))
                            .foregroundStyle(DS.Colors.textSecondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(DS.Font.system(size: 12, weight: .semibold))
                        .foregroundStyle(DS.Colors.textTertiary)
                }
                .contentShape(Rectangle())
                .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Account for \(card.id): \(card.accountName)")
            Button {
                model.prepareCategories(for: card.id)
                editingCard = EditingCard(id: card.id)
            } label: {
                Label(card.categoryName, systemImage: "tag")
                    .font(DS.Font.system(size: 13))
                    .foregroundStyle(DS.Colors.textSecondary)
                    .frame(minHeight: 44, alignment: .leading)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Category for \(card.id): \(card.categoryName)")
        }
    }

    private var helpSection: some View {
        section("Help & privacy") {
            if model.supportsWalletNotifications {
                DisclosureGroup("No Wallet payment notifications?") {
                    VStack(alignment: .leading, spacing: 12) {
                        helpText("Open Wallet, select a card and check its payment notifications. Availability depends on your bank. If payments don't appear there, use Card tap instead.")
                        Button("Use card tap") { model.selectMethod(.cardTap) }
                            .font(DS.Font.system(size: 14, weight: .semibold))
                            .foregroundStyle(DS.Colors.green)
                    }
                    .padding(.top, 8)
                }
                .tint(DS.Colors.green)
                divider
            }
            DisclosureGroup("Set up without the prepared shortcut", isExpanded: $showsManualSetup) {
                VStack(alignment: .leading, spacing: 10) {
                    if model.method == .walletNotification {
                        helpText("In Shortcuts, create a shortcut → Edit → Automation → Notification → Wallet. Add Log Wallet Payment from Rolyn and connect these fields:")
                        fieldMapping("Amount", value: "Notification → Body")
                        fieldMapping("Merchant", value: "Notification → Subtitle")
                        fieldMapping("Card", value: "Notification → Title")
                        helpText("Enable automatic running and Allow Running When Locked in the shortcut's Privacy settings.")
                    } else {
                        if #available(iOS 27.0, *) {
                            helpText("In Shortcuts, create a shortcut → Edit → Automation → Wallet → When I tap. Select your cards and turn the automation on.")
                        } else {
                            helpText(tapTriggerInstruction)
                        }
                        helpText("Add Log Apple Pay Purchase directly to the automation. Tap each field and select the matching property from Shortcut Input:")
                        paymentFields
                        helpText("If you use Run Shortcut instead, select Rolyn Apple Pay and pass the whole Shortcut Input as its input.")
                    }
                    openShortcuts
                }
                .padding(.top, 8)
            }
            .tint(DS.Colors.green)
            divider
            DisclosureGroup("What Rolyn can access") {
                helpText("Rolyn receives only the payment details sent by your automation. It doesn't read your Wallet card numbers or past payment history. Wallet refunds and declined payments are skipped.")
                    .padding(.top, 8)
            }
            .tint(DS.Colors.green)
            if !model.notificationsAuthorized {
                divider
                HStack {
                    Text("Get a notification when an expense is saved")
                        .font(DS.Font.system(size: 13))
                        .foregroundStyle(DS.Colors.textSecondary)
                    Spacer(minLength: 8)
                    Button(model.notificationsDenied ? "Open Settings" : "Allow") {
                        if model.notificationsDenied,
                           let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                            openURL(url)
                        } else {
                            Task { await model.requestNotifications() }
                        }
                    }
                        .font(DS.Font.system(size: 14, weight: .semibold))
                        .foregroundStyle(DS.Colors.green)
                }
            }
            if let notification = model.lastNotification {
                divider
                DisclosureGroup("Last Wallet event") {
                    VStack(alignment: .leading, spacing: 10) {
                        receivedField("Card", value: notification.card)
                        receivedField("Merchant", value: notification.merchant)
                        receivedField("Message", value: notification.amount)
                        helpText(notification.result)
                    }
                    .padding(.top, 8)
                    .accessibilityIdentifier("applePay.lastWalletNotification")
                }
                .tint(DS.Colors.green)
            }
        }
    }

    private func accountSheet(for selection: AccountSelection) -> some View {
        NavigationStack {
            ZStack {
                AuraBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if let card = selection.card {
                            Text(card)
                                .font(DS.Font.system(size: 14))
                                .foregroundStyle(DS.Colors.textSecondary)
                            Button {
                                model.useDefaultAccount(for: card)
                                deferPickerResult()
                                accountPicker = nil
                            } label: {
                                accountChoice("Default payment account", detail: model.destinationName)
                            }
                            .buttonStyle(.plain)
                        }
                        ForEach(model.accounts) { row in
                            Button {
                                model.selectAccount(row.id, for: selection.card)
                                deferPickerResult()
                                accountPicker = nil
                            } label: {
                                accountChoice(row.name, detail: row.detail)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("applePay.account.\(row.id)")
                        }
                        NavigationLink("Add or edit accounts") { AccountsView(deps: deps) }
                            .font(DS.Font.system(size: 14, weight: .semibold))
                            .foregroundStyle(DS.Colors.green)
                            .padding(.vertical, 12)
                    }
                    .padding(DS.Spacing.margin)
                }
            }
            .navigationTitle(selection.card == nil ? "Payment account" : "Card account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { accountPicker = nil } } }
            .task(id: deps.dataRevision) { await model.load() }
        }
    }

    private func accountChoice(_ name: String, detail: String) -> some View {
        HStack(spacing: 12) {
            icon("creditcard.fill", tint: DS.Colors.Icon.blue)
            VStack(alignment: .leading, spacing: 3) {
                Text(name)
                    .font(DS.Font.system(size: 15, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                Text(detail)
                    .font(DS.Font.system(size: 13))
                    .foregroundStyle(DS.Colors.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .padding(12)
        .dsSurfaceCard(cornerRadius: DS.Radius.card)
    }

    private func categorySheet(for card: String) -> some View {
        VStack(spacing: 0) {
            Button("Choose category automatically") {
                model.useAutomaticCategory(for: card)
                deferPickerResult()
                editingCard = nil
            }
            .font(DS.Font.system(size: 15, weight: .semibold))
            .foregroundStyle(DS.Colors.green)
            .frame(minHeight: 44)
            .padding(.top, 12)
            CategoryPickerSheet(
                categories: model.categoryChoices, kind: .expense,
                selectedCategoryId: model.selectedCategoryId,
                selectedSubcategoryId: model.selectedSubcategoryId,
                merchantName: nil, alwaysUseForMerchant: .constant(false),
                onPick: { categoryId, subcategoryId in
                    model.setCategory(categoryId, subcategoryId: subcategoryId, for: card)
                    deferPickerResult()
                    editingCard = nil
                }
            )
        }
    }

    private func continueSetup() {
        guard model.prepareSetup() else { return }
        guard hasExistingSetup else {
            installPreparedShortcut()
            return
        }
        var components = URLComponents()
        components.scheme = "shortcuts"
        if hasPreparedShortcut {
            components.host = "open-shortcut"
            components.queryItems = [URLQueryItem(name: "name", value: shortcutMode.resourceName)]
        } else {
            components.host = ""
        }
        if let url = components.url {
            openURL(url) { accepted in
                if !accepted {
                    model.errorMessage = "Shortcuts could not be opened. Install Shortcuts from the App Store, then continue setup."
                }
            }
        }
    }

    private var openShortcuts: some View {
        ShortcutsLink {
            _ = model.prepareSetup()
            RolynAppShortcuts.updateAppShortcutParameters()
        }
        .shortcutsLinkStyle(.automatic)
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier("applePay.openShortcuts")
    }

    private func installPreparedShortcut() {
        guard model.prepareSetup() else { return }
        do {
            installation = Installation(url: try ApplePayShortcutPackage.exportURL(for: shortcutMode),
                                        method: model.method)
        } catch {
            model.errorMessage = error.localizedDescription
        }
    }

    private func deferPickerResult() {
        pendingPickerError = model.errorMessage
        pendingPaywall = model.showsPaywall
        model.errorMessage = nil
        model.showsPaywall = false
    }

    private func showPickerResult() {
        model.errorMessage = pendingPickerError
        model.showsPaywall = pendingPaywall
        pendingPickerError = nil
        pendingPaywall = false
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(DS.Font.system(size: 13, weight: .semibold))
                .foregroundStyle(DS.Colors.textSecondary)
                .padding(.leading, 6)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 14, content: content)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(DS.Spacing.cardPadding)
                .dsSurfaceCard(cornerRadius: DS.Radius.card)
        }
    }

    private func icon(_ name: String, tint: Color, size: CGFloat = 32) -> some View {
        Image(systemName: name)
            .font(DS.Font.system(size: size == 44 ? 20 : 14, weight: .semibold))
            .foregroundStyle(DS.Colors.onIcon)
            .frame(width: size, height: size)
            .background(tint, in: RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous))
    }

    private var divider: some View { DS.Colors.separator.frame(height: 1) }

    private func setupStep(_ number: Int, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)")
                .font(DS.Font.system(size: 12, weight: .bold))
                .foregroundStyle(DS.Colors.green)
                .frame(width: 24, height: 24)
                .background(DS.Colors.leafSoft, in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(DS.Font.system(size: 14, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                helpText(detail)
            }
        }
    }

    private func fieldMapping(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(DS.Font.system(size: 12, weight: .semibold))
                .foregroundStyle(DS.Colors.textPrimary)
            Text(value).font(DS.Font.system(size: 13))
                .foregroundStyle(DS.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func helpText(_ text: String) -> some View {
        Text(text)
            .font(DS.Font.system(size: 13))
            .foregroundStyle(DS.Colors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func receivedField(_ title: String, value: String) -> some View {
        fieldMapping(title, value: value.isEmpty ? "—" : value).textSelection(.enabled)
    }

    private struct AccountSelection: Identifiable {
        let card: String?
        var id: String { card ?? "default" }
    }
    private struct EditingCard: Identifiable { let id: String }
    private struct Installation: Identifiable {
        let url: URL
        let method: ApplePayAutomationViewModel.Method
        var id: String { url.absoluteString }
    }
}

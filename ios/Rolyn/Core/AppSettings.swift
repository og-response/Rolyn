import Observation
import SwiftUI
import UIKit
import WidgetKit

enum HomeShortcut: String, CaseIterable, Identifiable, Sendable {
    case insights, statistics, budgets, subscriptions, ask, goals, plan

    var id: String { rawValue }

    static let maxSelected = 4
    static let `default`: [HomeShortcut] = [.ask, .statistics, .plan]

    var icon: String {
        switch self {
        case .insights: "chart.line.uptrend.xyaxis"
        case .statistics: "chart.pie"
        case .budgets: "target"
        case .subscriptions: "repeat"
        case .ask: "bubble.left.and.text.bubble.right"
        case .goals: "flag.checkered"
        case .plan: "calendar"
        }
    }

    var title: String {
        switch self {
        case .insights: "Forecast"
        case .statistics: "Statistics"
        case .budgets: "Budgets"
        case .subscriptions: "Subscriptions"
        case .ask: "Olyn AI"
        case .goals: "Goals"
        case .plan: "Plan"
        }
    }
}

@MainActor
@Observable
final class AppSettings {
    static let shared = AppSettings()
    static let brandLogoLookupDefault = true
    static let voiceEntryDefault = true

    private enum Keys {
        static let firstWeekday = "settings.firstWeekday"
        static let startDayOfMonth = "settings.startDayOfMonth"
        static let comparePeriods = "settings.comparePeriods"
        static let mainCurrency = "settings.mainCurrency"
        static let convertsCurrencies = "settings.convertsCurrencies"
        static let paymentReminders = "settings.paymentReminders"
        static let reminderLeadDays = "settings.reminderLeadDays"
        static let selectedPeriodId = "settings.selectedPeriodId"
        static let brandLogoLookup = "settings.brandLogoLookup"
        static let voiceEntry = "settings.voiceEntry"
        static let homeShortcuts = "settings.homeShortcuts"
        static let userName = "settings.userName"
        static let loan = "settings.loan"
        static let appearance = "settings.appearance"
        static let theme = "settings.theme"
        static let font = "settings.font"
        static let quickLogCategories = "settings.quickLogCategories"
        static let selectedAccountId = "settings.selectedAccountId"
        static let homeShowsAllAccounts = "settings.homeShowsAllAccounts"
        static let selectedWorkspaceId = "settings.selectedWorkspaceId"
        static let textSize = "settings.textSize"
        static let appLockEnabled = "settings.appLockEnabled"
        static let automaticDeviceBackups = "settings.backups.automaticDevice"
        static let automaticICloudBackups = "settings.backups.automaticICloud"
        static let activityListStyle = "settings.activityListStyle"
        static let budgetChart = "settings.budgetChart"
        static let showsReceiptScanButton = "settings.showsReceiptScanButton"
        static let showsMenuBarItem = "settings.showsMenuBarItem"
        static let usesGlobalAddShortcut = "settings.usesGlobalAddShortcut"
        static let showsHomeForecast = "settings.showsHomeForecast"
        static let actionButtonAlignment = "settings.actionButtonAlignment"
    }

    enum Appearance: String, CaseIterable, Identifiable {
        case system, light, dark
        var id: String { rawValue }

        var title: String {
            switch self {
            case .system: "System"
            case .light: "Light"
            case .dark: "Dark"
            }
        }

        var icon: String {
            switch self {
            case .system:
                #if targetEnvironment(macCatalyst)
                "laptopcomputer"
                #else
                "iphone"
                #endif
            case .light: "sun.max"
            case .dark: "moon.stars"
            }
        }

        var colorScheme: ColorScheme? {
            switch self {
            case .system: nil
            case .light: .light
            case .dark: .dark
            }
        }

        var interfaceStyle: UIUserInterfaceStyle {
            switch self {
            case .system: .unspecified
            case .light: .light
            case .dark: .dark
            }
        }
    }

    enum TextSize: String, CaseIterable, Identifiable {
        case small
        case standard
        case large

        var id: String { rawValue }

        var title: String {
            switch self {
            case .small: "Small"
            case .standard: "Default"
            case .large: "Large"
            }
        }

        var subtitle: String {
            switch self {
            case .small: "More content on screen"
            case .standard: "The default Rolyn size"
            case .large: "Easier to read"
            }
        }

        var scale: CGFloat {
            switch self {
            case .small: 0.90
            case .standard: 1.0
            case .large: 1.15
            }
        }

        init(stored raw: String?) {
            self = TextSize(rawValue: raw ?? "") ?? .standard
        }
    }


    enum ActivityListStyle: String, CaseIterable, Identifiable {
        case bars
        case grouped

        var id: String { rawValue }

        var title: String {
            switch self {
            case .bars: "Bars"
            case .grouped: "Grouped"
            }
        }

        var subtitle: String {
            switch self {
            case .bars: "Each operation is its own card"
            case .grouped: "One card, rows stacked inside"
            }
        }

        init(stored raw: String?) {
            self = ActivityListStyle(rawValue: raw ?? "") ?? .grouped
        }
    }

    enum BudgetChart: String, CaseIterable, Identifiable {
        case line
        case ring

        var id: String { rawValue }

        init(stored raw: String?) {
            self = BudgetChart(rawValue: raw ?? "") ?? .line
        }
    }

    enum QuickLogCategories: String, CaseIterable, Identifiable {
        case recent
        case frequent

        var id: String { rawValue }

        var title: String {
            switch self {
            case .recent: "Recent"
            case .frequent: "Most used"
            }
        }

        var subtitle: String {
            switch self {
            case .recent: "The last five categories you spent in"
            case .frequent: "Your five most frequent this month"
            }
        }

        init(stored raw: String?) {
            self = QuickLogCategories(rawValue: raw ?? "") ?? .recent
        }
    }

    enum ActionButtonAlignment: String, CaseIterable, Identifiable {
        case leading
        case center
        case trailing

        var id: String { rawValue }

        var title: String {
            switch self {
            case .leading: "Left"
            case .center: "Center"
            case .trailing: "Right"
            }
        }

        init(stored raw: String?) {
            self = ActionButtonAlignment(rawValue: raw ?? "") ?? .center
        }
    }

    func applyAppearanceToWindows() {
        let style = appearance.interfaceStyle
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                if window.overrideUserInterfaceStyle != style {
                    window.overrideUserInterfaceStyle = style
                }
                if window.traitCollection[ThemeTrait.self] != theme {
                    window.traitOverrides[ThemeTrait.self] = theme
                }
            }
        }
    }

    var firstWeekday: Int {
        didSet { UserDefaults.standard.set(firstWeekday, forKey: Keys.firstWeekday) }
    }

    var startDayOfMonth: Int {
        didSet { UserDefaults.standard.set(startDayOfMonth, forKey: Keys.startDayOfMonth) }
    }

    var comparePeriods: Bool {
        didSet { UserDefaults.standard.set(comparePeriods, forKey: Keys.comparePeriods) }
    }

    var convertsCurrencies: Bool {
        didSet { UserDefaults.standard.set(convertsCurrencies, forKey: Keys.convertsCurrencies) }
    }

    var mainCurrency: Currency {
        didSet { UserDefaults.standard.set(mainCurrency.code, forKey: Keys.mainCurrency) }
    }

    var paymentReminders: Bool {
        didSet { UserDefaults.standard.set(paymentReminders, forKey: Keys.paymentReminders) }
    }

    var reminderLeadDays: Int {
        didSet { UserDefaults.standard.set(reminderLeadDays, forKey: Keys.reminderLeadDays) }
    }

    var showsMenuBarItem: Bool {
        didSet { UserDefaults.standard.set(showsMenuBarItem, forKey: Keys.showsMenuBarItem) }
    }

    var usesGlobalAddShortcut: Bool {
        didSet { UserDefaults.standard.set(usesGlobalAddShortcut, forKey: Keys.usesGlobalAddShortcut) }
    }

    var showsReceiptScanButton: Bool {
        didSet { UserDefaults.standard.set(showsReceiptScanButton, forKey: Keys.showsReceiptScanButton) }
    }

    var showsHomeForecast: Bool {
        didSet { UserDefaults.standard.set(showsHomeForecast, forKey: Keys.showsHomeForecast) }
    }

    var actionButtonAlignment: ActionButtonAlignment {
        didSet { UserDefaults.standard.set(actionButtonAlignment.rawValue, forKey: Keys.actionButtonAlignment) }
    }

    var homeShortcuts: [HomeShortcut] {
        didSet { UserDefaults.standard.set(homeShortcuts.map(\.rawValue), forKey: Keys.homeShortcuts) }
    }

    var brandLogoLookup: Bool {
        didSet { UserDefaults.standard.set(brandLogoLookup, forKey: Keys.brandLogoLookup) }
    }

    var voiceEntry: Bool {
        didSet { UserDefaults.standard.set(voiceEntry, forKey: Keys.voiceEntry) }
    }

    var userName: String {
        didSet { SecureStorage.setString(userName, forKey: Keys.userName) }
    }

    var loan: Loan? {
        didSet {
            guard let loan, let data = try? JSONEncoder().encode(loan) else {
                SecureStorage.remove(forKey: Keys.loan)
                return
            }
            SecureStorage.setString(String(decoding: data, as: UTF8.self), forKey: Keys.loan)
        }
    }

    var appearance: Appearance {
        didSet { UserDefaults.standard.set(appearance.rawValue, forKey: Keys.appearance) }
    }

    var theme: DS.Theme {
        didSet {
            UserDefaults.standard.set(theme.rawValue, forKey: Keys.theme)
            publishWidgetStyle()
        }
    }

    var font: AppFont {
        didSet {
            UserDefaults.standard.set(font.rawValue, forKey: Keys.font)
            publishWidgetStyle()
        }
    }

    var quickLogCategories: QuickLogCategories {
        didSet { UserDefaults.standard.set(quickLogCategories.rawValue, forKey: Keys.quickLogCategories) }
    }

    var activityListStyle: ActivityListStyle {
        didSet {
            UserDefaults.standard.set(activityListStyle.rawValue, forKey: Keys.activityListStyle)
        }
    }

    var budgetChart: BudgetChart {
        didSet { UserDefaults.standard.set(budgetChart.rawValue, forKey: Keys.budgetChart) }
    }

    var selectedAccountId: UUID? {
        didSet {
            UserDefaults.standard.set(selectedAccountId?.uuidString, forKey: Keys.selectedAccountId)
        }
    }

    var homeShowsAllAccounts: Bool {
        didSet {
            UserDefaults.standard.set(homeShowsAllAccounts, forKey: Keys.homeShowsAllAccounts)
        }
    }

    var selectedWorkspaceId: UUID? {
        didSet {
            UserDefaults.standard.set(selectedWorkspaceId?.uuidString, forKey: Keys.selectedWorkspaceId)
        }
    }

    var appLockEnabled: Bool {
        didSet {
            UserDefaults.standard.set(appLockEnabled, forKey: Keys.appLockEnabled)
            WidgetPrivacyState.isAppLockEnabled = appLockEnabled
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    var textSize: TextSize {
        didSet { UserDefaults.standard.set(textSize.rawValue, forKey: Keys.textSize) }
    }

    var automaticDeviceBackups: Bool {
        didSet { UserDefaults.standard.set(automaticDeviceBackups, forKey: Keys.automaticDeviceBackups) }
    }

    var automaticICloudBackups: Bool {
        didSet { UserDefaults.standard.set(automaticICloudBackups, forKey: Keys.automaticICloudBackups) }
    }

    private init() {
        let defaults = UserDefaults.standard
        var storedLoan = SecureStorage.getString(forKey: Keys.loan)
            .flatMap { try? JSONDecoder().decode(Loan.self, from: Data($0.utf8)) }
        #if DEBUG
        if DemoData.isEnabled {
            DemoData.overrideSettings(defaults)
            storedLoan = DemoData.loan
        }
        #endif
        appearance = Appearance(rawValue: defaults.string(forKey: Keys.appearance) ?? "") ?? .system
        theme = DS.Theme(rawValue: defaults.string(forKey: Keys.theme) ?? "") ?? .sapphire
        font = AppFont(rawValue: defaults.string(forKey: Keys.font) ?? "") ?? .system
        quickLogCategories = QuickLogCategories(stored: defaults.string(forKey: Keys.quickLogCategories))
        activityListStyle = ActivityListStyle(
            stored: defaults.string(forKey: Keys.activityListStyle)
        )
        budgetChart = BudgetChart(stored: defaults.string(forKey: Keys.budgetChart))
        userName = SecureStorage.getString(forKey: Keys.userName) ?? ""
        loan = storedLoan
        firstWeekday = defaults.object(forKey: Keys.firstWeekday) as? Int ?? 2
        startDayOfMonth = defaults.object(forKey: Keys.startDayOfMonth) as? Int ?? 1
        comparePeriods = defaults.object(forKey: Keys.comparePeriods) as? Bool ?? true
        convertsCurrencies = defaults.object(forKey: Keys.convertsCurrencies) as? Bool ?? true
        let currencyCode = defaults.string(forKey: Keys.mainCurrency)
            ?? Locale.current.currency?.identifier
            ?? "PLN"
        mainCurrency = CurrencyCatalog.entry(for: currencyCode)?.currency ?? .pln
        paymentReminders = defaults.object(forKey: Keys.paymentReminders) as? Bool ?? false
        reminderLeadDays = max(5, defaults.object(forKey: Keys.reminderLeadDays) as? Int ?? 5)
        showsReceiptScanButton = defaults.object(forKey: Keys.showsReceiptScanButton) as? Bool ?? true
        showsMenuBarItem = defaults.bool(forKey: Keys.showsMenuBarItem)
        usesGlobalAddShortcut = defaults.bool(forKey: Keys.usesGlobalAddShortcut)
        showsHomeForecast = defaults.object(forKey: Keys.showsHomeForecast) as? Bool ?? true
        actionButtonAlignment = ActionButtonAlignment(stored: defaults.string(forKey: Keys.actionButtonAlignment))
        homeShortcuts = ((defaults.array(forKey: Keys.homeShortcuts) as? [String])?
            .compactMap { HomeShortcut(rawValue: $0) } ?? HomeShortcut.default)
            .reduce(into: [HomeShortcut]()) { if !$0.contains($1) { $0.append($1) } }
        brandLogoLookup = defaults.object(forKey: Keys.brandLogoLookup) as? Bool
            ?? Self.brandLogoLookupDefault
        voiceEntry = defaults.object(forKey: Keys.voiceEntry) as? Bool ?? Self.voiceEntryDefault
        selectedAccountId = defaults.string(forKey: Keys.selectedAccountId).flatMap(UUID.init(uuidString:))
        homeShowsAllAccounts = defaults.object(forKey: Keys.homeShowsAllAccounts) as? Bool ?? true
        selectedWorkspaceId = defaults.string(forKey: Keys.selectedWorkspaceId).flatMap(UUID.init(uuidString:))
        textSize = TextSize(stored: defaults.string(forKey: Keys.textSize))
        appLockEnabled = defaults.object(forKey: Keys.appLockEnabled) as? Bool ?? false
        automaticDeviceBackups = defaults.object(forKey: Keys.automaticDeviceBackups) as? Bool ?? true
        automaticICloudBackups = defaults.object(forKey: Keys.automaticICloudBackups) as? Bool ?? true
        let previousWidgetLockState = WidgetPrivacyState.isAppLockEnabled
        WidgetPrivacyState.isAppLockEnabled = appLockEnabled
        if previousWidgetLockState != appLockEnabled {
            WidgetCenter.shared.reloadAllTimelines()
        }
        publishWidgetStyle()
    }

    var periodSettings: PeriodSettings {
        PeriodSettings(firstWeekday: firstWeekday, startDayOfMonth: startDayOfMonth)
    }

    func budgetCurrency(in accounts: [Account]) -> Currency {
        let account = accounts.first(where: { $0.id == selectedAccountId })
            ?? accounts.first(where: \.isMain)
            ?? accounts.first
        return account?.currency ?? mainCurrency
    }

    private func publishWidgetStyle() {
        let style = WidgetStyle(
            light: WidgetStyle.Palette(theme.palette(dark: false)),
            dark: WidgetStyle.Palette(theme.palette(dark: true)),
            font: font.rawValue
        )
        guard WidgetStyleStore.load() != style else { return }
        WidgetStyleStore.save(style)
        WidgetCenter.shared.reloadAllTimelines()
    }
}

private extension WidgetStyle.Palette {
    init(_ palette: ThemePalette) {
        self.init(
            background: palette.background,
            card: palette.card,
            pill: palette.pill,
            keypadKey: palette.keypadKey,
            keypadOp: palette.keypadOp,
            textPrimary: palette.textPrimary,
            textSecondary: palette.textSecondary,
            textTertiary: palette.textTertiary,
            accent: palette.accent,
            forest: palette.forest,
            onForest: palette.onForest,
            leaf: palette.leaf
        )
    }
}

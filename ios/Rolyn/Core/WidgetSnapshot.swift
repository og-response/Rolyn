import Foundation

enum AppIdentity {
    static let bundleID: String = {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "APP_BUNDLE_ID") as? String, !value.isEmpty
        else { return "com.ostinos.rolyn.app" }
        return value
    }()

    static let appGroup = "group." + bundleID
    static let cloudContainer = "iCloud." + bundleID
}

/// The App Group both the app and the widget read. The store itself stays
/// in the app sandbox; this payload is the slice the home screen is allowed
/// to show without opening Rolyn.
enum AppGroup {
    static let identifier = AppIdentity.appGroup

    /// The shared app-group defaults (app + widget), falling back to `.standard`
    /// only if the suite can't be opened.
    static var defaults: UserDefaults {
        UserDefaults(suiteName: identifier) ?? .standard
    }
}

enum WidgetKind {
    static let balance = "RolynBalance"
    static let budget = "RolynBudget"
    static let today = "RolynToday"
    static let quickAdd = "RolynQuickAdd"
    static let compare = "RolynCompare"
    static let quickLog = "RolynQuickLog"
    static let olyn = "RolynOlyn"
    static let goals = "RolynGoals"
    static let quickTemplates = "RolynQuickTemplates"
    static let addExpenseControl = "RolynAddExpenseControl"
}

/// App-lock state shared with extensions. System `.privacySensitive()` redaction
/// depends on device settings; this explicit flag preserves Rolyn's own lock
/// promise even when the device would otherwise render widget values.
enum WidgetPrivacyState {
    private static let key = "widgetPrivacy.appLockEnabled.v1"

    private static var defaults: UserDefaults {
        UserDefaults(suiteName: AppGroup.identifier) ?? .standard
    }

    static var isAppLockEnabled: Bool {
        get { value(defaults: defaults) }
        set { set(newValue, defaults: defaults) }
    }

    /// Missing state is an upgrade/install race, not proof that private values
    /// are safe to reveal. The app writes the authoritative false value during
    /// AppSettings initialization.
    static func value(defaults: UserDefaults) -> Bool {
        defaults.object(forKey: key) as? Bool ?? true
    }

    static func set(_ enabled: Bool, defaults: UserDefaults) {
        defaults.set(enabled, forKey: key)
    }
}

/// Deep links the widgets hand back to the app. No URL scheme registration is
/// needed: the system launches the owning app for a widget tap and delivers the
/// URL to `onOpenURL` regardless of `CFBundleURLTypes`.
enum WidgetLink {
    static let scheme = "Rolyn"
    static let addExpense = URL(string: "Rolyn://add/expense")!
    static let goals = URL(string: "Rolyn://goals")!
    static let quickExpenses = URL(string: "Rolyn://quick-expenses")!
    static let operations = URL(string: "Rolyn://operations")!
    static let statistics = URL(string: "Rolyn://statistics")!
    static let budgets = URL(string: "Rolyn://budgets")!
    static let subscriptions = URL(string: "Rolyn://subscriptions")!
    static let plan = URL(string: "Rolyn://plan")!
    static let settings = URL(string: "Rolyn://settings")!
    static let olyn = URL(string: "Rolyn://olyn")!
    static let olynVoice = URL(string: "Rolyn://olyn/voice")!
}

struct WidgetSnapshot: Codable, Equatable, Sendable {
    var title: String
    var balanceText: String
    var balanceWhole: String
    var balanceFraction: String
    var incomeText: String
    var spentText: String
    var chartValues: [Int]
    var updatedAt: Date

    /// Spent so far today, already formatted (e.g. "42 zł").
    var todaySpentText: String
    /// One glance line under it — "18% over daily pace", "No spend today".
    var todayCaption: String
    /// Drives the today accent: red when above the daily average.
    var todayOverPace: Bool

    /// nil when the workspace has no budgets set — the budget widget then shows
    /// its call-to-action instead of a ring.
    var budget: BudgetSlice?

    /// This month's spend against last month's. Optional so older payloads and
    /// the widget target both stay tolerant of its absence.
    var comparison: ComparisonSlice?

    /// Top categories for the Quick Log keypad, and the symbol its running
    /// amount renders with. Optional/defaulted for payload tolerance.
    var quickCategories: [QuickCategory]?
    var quickCurrencySymbol: String?
    /// Currency scale and immutable destination captured when the app writes the
    /// snapshot. The extension must not guess exponent=2 or drain into whichever
    /// workspace happens to be active later.
    var quickCurrencyCode: String?
    var quickCurrencyExponent: Int?
    var quickWorkspaceId: UUID?
    var quickAccountId: UUID?
    var goals: [GoalSlice]?
    var quickTemplates: [QuickTemplateTile]?

    struct GoalSlice: Codable, Equatable, Identifiable, Sendable {
        var id: UUID
        var name: String
        var icon: String
        var colorHex: UInt32
        var ratio: Double
        var percentText: String
        var savedText: String
    }

    struct ComparisonSlice: Codable, Equatable, Sendable {
        enum Trend: String, Codable, Sendable {
            case up
            case down
            case flat
        }

        var thisText: String
        var lastText: String
        /// "+10% vs last month", "−8% vs last month", "New spending this month".
        var deltaText: String
        // Optional so payloads written before it existed still decode.
        var trend: Trend?
    }

    struct BudgetSlice: Codable, Equatable, Sendable {
        enum Status: String, Codable, Sendable {
            case onTrack
            case warning
            case over
        }

        /// 0…1, clamped — safe to feed a Gauge/ring directly.
        var ratio: Double
        var percentText: String
        /// "1 240 zł left" or "Over by 200 zł".
        var remainingText: String
        /// "9 days left".
        var caption: String
        var status: Status
    }

    static let placeholder = WidgetSnapshot(
        title: "Personal",
        balanceText: "$12,480",
        balanceWhole: "$12,480",
        balanceFraction: "",
        incomeText: "$4,820",
        spentText: "$1,264",
        chartValues: [8_200, 8_640, 9_100, 8_880, 10_200, 11_050, 12_480],
        updatedAt: Date(timeIntervalSince1970: 0),
        todaySpentText: "$64",
        todayCaption: "12% under daily pace",
        todayOverPace: false,
        budget: BudgetSlice(
            ratio: 0.68,
            percentText: "68%",
            remainingText: "$1,240 left",
            caption: "9 days left",
            status: .onTrack
        ),
        comparison: ComparisonSlice(
            thisText: "$1,264",
            lastText: "$1,150",
            deltaText: "+10% vs last month",
            trend: .up
        ),
        quickCategories: [
            QuickCategory(id: UUID(), name: "Food", iconSymbol: "fork.knife", colorHex: 0x2FB8B0),
            QuickCategory(id: UUID(), name: "Transport", iconSymbol: "car.fill", colorHex: 0x5B8DEF),
            QuickCategory(id: UUID(), name: "Coffee", iconSymbol: "cup.and.saucer.fill", colorHex: 0xC98A3B),
            QuickCategory(id: UUID(), name: "Shopping", iconSymbol: "bag.fill", colorHex: 0xB56BD6)
        ],
        quickCurrencySymbol: "$",
        quickCurrencyCode: "USD",
        quickCurrencyExponent: 2,
        quickWorkspaceId: nil,
        quickAccountId: nil,
        goals: [
            GoalSlice(id: UUID(), name: "Japan trip", icon: "airplane", colorHex: 0x5B8DEF, ratio: 0.62,
                      percentText: "62%", savedText: "$3,100 of $5,000"),
            GoalSlice(id: UUID(), name: "New bike", icon: "bicycle", colorHex: 0x2FB8B0, ratio: 0.35,
                      percentText: "35%", savedText: "$420 of $1,200"),
        ],
        quickTemplates: [
            .sample("Coffee", "cup.and.saucer.fill", 0xC98A3B, "$4.50"),
            .sample("Bus", "bus.fill", 0x5B8DEF, "$2.80"),
            .sample("Lunch", "fork.knife", 0x2FB8B0, "$14"),
            .sample("Gym", "dumbbell.fill", 0xB56BD6, "$12"),
        ]
    )
}

private extension QuickTemplateTile {
    static func sample(_ name: String, _ icon: String, _ colorHex: UInt32, _ amountText: String) -> QuickTemplateTile {
        QuickTemplateTile(
            id: UUID(), name: name, icon: icon, colorHex: colorHex, amountText: amountText, amountMinor: 0,
            currencyCode: "USD", currencyExponent: 2, workspaceId: UUID(), accountId: UUID(), categoryId: UUID()
        )
    }
}

enum WidgetSnapshotStore {
    static let key = "widgetSnapshot.v2"

    static var sharedDefaults: UserDefaults { AppGroup.defaults }

    static func load(defaults: UserDefaults = sharedDefaults) -> WidgetSnapshot? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }

    static func save(_ snapshot: WidgetSnapshot, defaults: UserDefaults = sharedDefaults) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        defaults.set(data, forKey: key)
    }

    static func clear(defaults: UserDefaults = sharedDefaults) {
        defaults.removeObject(forKey: key)
    }
}

// Resolved values rather than a theme id, so the extension never needs the app's theme catalogue.
struct WidgetStyle: Codable, Equatable, Sendable {
    struct Palette: Codable, Equatable, Sendable {
        var background: UInt32
        var card: UInt32
        var pill: UInt32
        var keypadKey: UInt32
        var keypadOp: UInt32
        var textPrimary: UInt32
        var textSecondary: UInt32
        var textTertiary: UInt32
        var accent: UInt32
        var forest: UInt32
        var onForest: UInt32
        var leaf: UInt32
    }

    var light: Palette
    var dark: Palette
    var font: String
}

enum WidgetStyleStore {
    static let key = "widgetStyle.v1"

    static func load(defaults: UserDefaults = AppGroup.defaults) -> WidgetStyle? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(WidgetStyle.self, from: data)
    }

    static func save(_ style: WidgetStyle, defaults: UserDefaults = AppGroup.defaults) {
        guard let data = try? JSONEncoder().encode(style) else { return }
        defaults.set(data, forKey: key)
    }
}

#if targetEnvironment(macCatalyst)
import UIKit

@MainActor
final class MacMenuBar {
    static let shared = MacMenuBar()

    private let settings = AppSettings.shared
    private var hasStarted = false
    private lazy var bridge: (any MenuBarBridge)? = {
        guard let url = Bundle.main.builtInPlugInsURL?.appendingPathComponent("RolynMenuBar.bundle"),
              let bundle = Bundle(url: url), bundle.load(),
              let plugin = bundle.principalClass as? any MenuBarBridge.Type else { return nil }
        return plugin.init()
    }()

    func apply() {
        applyShortcut()
        if settings.showsMenuBarItem { showItem() } else if hasStarted { bridge?.hide() }
    }

    func refresh() {
        if settings.showsMenuBarItem { showItem() }
    }

    private func applyShortcut() {
        guard settings.usesGlobalAddShortcut else {
            if hasStarted { bridge?.unregisterShortcut() }
            return
        }
        hasStarted = true
        let registered = bridge?.registerShortcut { MainActor.assumeIsolated { MacMenuBar.shared.open(WidgetLink.addExpense) } } ?? false
        if !registered { settings.usesGlobalAddShortcut = false }
    }

    private func showItem() {
        hasStarted = true
        let snapshot = settings.appLockEnabled ? nil : WidgetSnapshotStore.load()
        let tiles = snapshot?.quickTemplates ?? []
        bridge?.show(
            headline: snapshot.map { "Spent today: \($0.todaySpentText)" },
            entries: tiles.map { "\($0.name)  \($0.amountText)" },
            shortcut: settings.usesGlobalAddShortcut,
            onAdd: { MainActor.assumeIsolated { MacMenuBar.shared.open(WidgetLink.addExpense) } },
            onEntry: { index in
                MainActor.assumeIsolated {
                    guard tiles.indices.contains(index), QuickTemplateTap.log(tiles[index], now: Date()) else { return }
                    AppDependencies.shared.noteDataChanged()
                }
            },
            onOpen: { MainActor.assumeIsolated { MacMenuBar.shared.open(nil) } }
        )
    }

    private func open(_ url: URL?) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        UIApplication.shared.requestSceneSessionActivation(scenes.first?.session, userActivity: nil, options: nil)
        bridge?.activate()
        if let url { LaunchRoute.shared.url = url }
    }
}
#endif

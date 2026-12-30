import Foundation

@objc(RolynMenuBarBridge)
protocol MenuBarBridge: NSObjectProtocol {
    init()
    func show(headline: String?, entries: [String], shortcut: Bool, onAdd: @escaping () -> Void,
              onEntry: @escaping (Int) -> Void, onOpen: @escaping () -> Void)
    func hide()
    func registerShortcut(_ action: @escaping () -> Void) -> Bool
    func unregisterShortcut()
    func activate()
}

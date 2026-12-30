import AppKit
import Carbon.HIToolbox

@objc(RolynMenuBarPlugin)
final class MenuBarPlugin: NSObject, MenuBarBridge {
    private var item: NSStatusItem?
    private var onAdd: () -> Void = {}
    private var onEntry: (Int) -> Void = { _ in }
    private var onOpen: () -> Void = {}
    private var onShortcut: () -> Void = {}
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?

    override init() { super.init() }

    func show(headline: String?, entries: [String], shortcut: Bool, onAdd: @escaping () -> Void,
              onEntry: @escaping (Int) -> Void, onOpen: @escaping () -> Void) {
        self.onAdd = onAdd
        self.onEntry = onEntry
        self.onOpen = onOpen
        let item = self.item ?? NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.item = item
        let image = NSImage(systemSymbolName: "creditcard", accessibilityDescription: "Rolyn")
        image?.isTemplate = true
        item.button?.image = image
        item.menu = menu(headline: headline, entries: entries, shortcut: shortcut)
    }

    func menu(headline: String?, entries: [String], shortcut: Bool) -> NSMenu {
        let menu = NSMenu()
        if let headline {
            menu.addItem(withTitle: headline, action: nil, keyEquivalent: "")
            menu.addItem(.separator())
        }
        let add = NSMenuItem(title: "New Expense", action: #selector(add), keyEquivalent: shortcut ? "e" : "")
        add.keyEquivalentModifierMask = [.control, .option]
        add.target = self
        menu.addItem(add)
        for (index, title) in entries.enumerated() {
            let entry = NSMenuItem(title: title, action: #selector(log), keyEquivalent: "")
            entry.target = self
            entry.tag = index
            menu.addItem(entry)
        }
        menu.addItem(.separator())
        let open = NSMenuItem(title: "Open Rolyn", action: #selector(open), keyEquivalent: "")
        open.target = self
        menu.addItem(open)
        return menu
    }

    func hide() {
        if let item { NSStatusBar.system.removeStatusItem(item) }
        item = nil
    }

    func registerShortcut(_ action: @escaping () -> Void) -> Bool {
        unregisterShortcut()
        onShortcut = action
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let installed = InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            Unmanaged<MenuBarPlugin>.fromOpaque(context).takeUnretainedValue().onShortcut()
            return noErr
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
        let identifier = EventHotKeyID(signature: OSType(0x524F4C59), id: 1)
        guard installed == noErr, RegisterEventHotKey(
            UInt32(kVK_ANSI_E), UInt32(controlKey | optionKey), identifier, GetApplicationEventTarget(), 0, &hotKey
        ) == noErr else {
            unregisterShortcut()
            return false
        }
        return true
    }

    func unregisterShortcut() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
        hotKey = nil
        handler = nil
    }

    func activate() { NSApplication.shared.activate(ignoringOtherApps: true) }

    @objc private func add() { onAdd() }
    @objc private func log(_ sender: NSMenuItem) { onEntry(sender.tag) }
    @objc private func open() { onOpen() }
}

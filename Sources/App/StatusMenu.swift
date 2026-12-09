import AppKit

/// The lock icon in the menu bar
final class StatusMenu: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

    override init() {
        super.init()
        let m = NSMenu()
        m.delegate = self
        item.menu = m
        refresh()
    }

    func refresh() {
        let open = !SessionManager.shared.sessions.isEmpty
        let img = NSImage(systemSymbolName: open ? "lock.open.fill" : "lock.fill", accessibilityDescription: "File Lock")
        img?.isTemplate = true
        item.button?.image = img
        item.button?.toolTip = open ? "Some files are open – they will lock when you close them" : "File Lock"
    }

    private func add(_ menu: NSMenu, _ title: String, _ action: Selector?, enabled: Bool = true) {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
        i.target = self
        i.isEnabled = enabled && action != nil
        menu.addItem(i)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.autoenablesItems = false
        let sessions = SessionManager.shared.sessions
        if !sessions.isEmpty {
            add(menu, "Currently open:", nil, enabled: false)
            for s in sessions {
                add(menu, "   " + URL(fileURLWithPath: s.plain).lastPathComponent, nil, enabled: false)
            }
            add(menu, "Lock All Now", #selector(lockAll))
            menu.addItem(.separator())
        }
        let apps = AppLock.shared.entries
        if !apps.isEmpty {
            let sub = NSMenu()
            sub.autoenablesItems = false
            for e in apps.sorted(by: { $0.name.localizedCompare($1.name) == .orderedAscending }) {
                let i = NSMenuItem(title: "Remove Lock from “\(e.name)”", action: #selector(unlockApp(_:)), keyEquivalent: "")
                i.target = self
                i.representedObject = e.id
                sub.addItem(i)
            }
            let parent = NSMenuItem(title: "Locked Apps (\(apps.count))", action: nil, keyEquivalent: "")
            parent.submenu = sub
            menu.addItem(parent)
            menu.addItem(.separator())
        }
        add(menu, "Back Up Encryption Key", #selector(backup))
        add(menu, "Restore Key from Backup", #selector(restore))
        menu.addItem(.separator())
        add(menu, "Enable Right-Click Menu", #selector(extensions))
        if !AXIsProcessTrusted() {
            add(menu, "Accessibility Permission (to detect closed files)", #selector(accessibility))
        }
        menu.addItem(.separator())
        add(menu, "Quit", #selector(quit))
    }

    @objc private func lockAll() {
        if UI.confirm("Lock everything now?", "If a file is still open in an app, unsaved changes won’t be included in the locked file.", ok: "Lock All") {
            SessionManager.shared.finishAll()
        }
    }
    @objc private func backup() { Actions.backupKey() }
    @objc private func unlockApp(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { AppLock.shared.unlock(ids: [id]) }
    }
    @objc private func restore() { Actions.restoreKey() }
    @objc private func extensions() { Actions.showExtensionSettings() }
    @objc private func accessibility() {
        _ = Actions.requestAccessibility(prompt: true)
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(u)
        }
    }
    @objc private func quit() { NSApp.terminate(nil) }
}

import Cocoa
import FinderSync

/// Adds to the Finder right-click menu: "Lock with Touch ID", and on a locked item only "Remove Lock" (opening is a double-click)
class FinderSync: FIFinderSync {

    override init() {
        super.init()
        FIFinderSyncController.default().directoryURLs = [URL(fileURLWithPath: "/")]
    }

    override func menu(for menuKind: FIMenuKind) -> NSMenu? {
        guard menuKind == .contextualMenuForItems,
              let items = FIFinderSyncController.default().selectedItemURLs(), !items.isEmpty else { return nil }
        let menu = NSMenu(title: "")
        // Apps are not encrypted – they just ask for Touch ID when launched
        let apps = items.filter { $0.pathExtension.lowercased() == "app" }
        if !apps.isEmpty {
            let lockedApps = apps.filter { isLockedApp($0) }.count
            if lockedApps < apps.count {
                let i = NSMenuItem(title: "Lock with Touch ID", action: #selector(lockApps(_:)), keyEquivalent: "")
                i.image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: nil)
                menu.addItem(i)
            }
            if lockedApps > 0 {
                let r = NSMenuItem(title: "Remove Lock", action: #selector(unlockApps(_:)), keyEquivalent: "")
                r.image = NSImage(systemSymbolName: "lock.open", accessibilityDescription: nil)
                menu.addItem(r)
            }
            return menu
        }
        let lockedCount = items.filter { $0.pathExtension.lowercased() == "filelock" }.count
        if lockedCount < items.count {
            let i = NSMenuItem(title: "Lock with Touch ID", action: #selector(lockItems(_:)), keyEquivalent: "")
            i.image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: nil)
            menu.addItem(i)
        }
        if lockedCount > 0 {
            let r = NSMenuItem(title: "Remove Lock Permanently", action: #selector(unlockItems(_:)), keyEquivalent: "")
            r.image = NSImage(systemSymbolName: "lock.open", accessibilityDescription: nil)
            menu.addItem(r)
        }
        return menu
    }

    @objc func lockItems(_ sender: AnyObject?) { send("lock", locked: false) }
    @objc func unlockItems(_ sender: AnyObject?) { send("unlock", locked: true) }

    @objc func lockApps(_ sender: AnyObject?) { sendApps("lockapp") }
    @objc func unlockApps(_ sender: AnyObject?) { sendApps("unlockapp") }

    /// The list of locked apps is written by the main app to the shared group folder
    private func lockedAppKeys() -> Set<String> {
        guard let g = Bundle.main.object(forInfoDictionaryKey: "FLAppGroup") as? String,
              let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: g),
              let d = try? Data(contentsOf: dir.appendingPathComponent("lockedApps.json")),
              let list = try? JSONSerialization.jsonObject(with: d) as? [String] else { return [] }
        return Set(list)
    }

    private func isLockedApp(_ u: URL) -> Bool {
        let keys = lockedAppKeys()
        if keys.contains(u.path) { return true }
        if let id = Bundle(url: u)?.bundleIdentifier, keys.contains(id) { return true }
        return false
    }

    private func sendApps(_ action: String) {
        guard let items = FIFinderSyncController.default().selectedItemURLs() else { return }
        let chosen = items.filter { $0.pathExtension.lowercased() == "app" }
        guard !chosen.isEmpty else { return }
        var c = URLComponents()
        c.scheme = "filelock"
        c.host = action
        c.queryItems = chosen.map { URLQueryItem(name: "p", value: $0.path) }
        guard let url = c.url else { return }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = false
        NSWorkspace.shared.open(url, configuration: cfg, completionHandler: nil)
    }

    private func send(_ action: String, locked: Bool) {
        guard let items = FIFinderSyncController.default().selectedItemURLs() else { return }
        let chosen = items.filter { ($0.pathExtension.lowercased() == "filelock") == locked }
        guard !chosen.isEmpty else { return }
        var c = URLComponents()
        c.scheme = "filelock"
        c.host = action
        c.queryItems = chosen.map { URLQueryItem(name: "p", value: $0.path) }
        guard let url = c.url else { return }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = false
        NSWorkspace.shared.open(url, configuration: cfg, completionHandler: nil)
    }
}

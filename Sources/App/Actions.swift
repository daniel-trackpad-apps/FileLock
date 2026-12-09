import AppKit
import FinderSync
import ApplicationServices

enum UI {
    static func alert(_ title: String, _ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.addButton(withTitle: "OK")
        a.runModal()
    }

    static func confirm(_ title: String, _ text: String, ok: String, cancel: String = "Cancel") -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.addButton(withTitle: ok)
        a.addButton(withTitle: cancel)
        return a.runModal() == .alertFirstButtonReturn
    }
}

enum Actions {
    static let fm = FileManager.default

    static func lock(_ urls: [URL]) {
        let targets = urls.map { URL(fileURLWithPath: $0.path) }.filter {
            !Locker.isLocked($0) && fm.fileExists(atPath: $0.path) && !Paths.isInternal($0) && $0.path != "/"
        }
        guard !targets.isEmpty else { return }
        // Apps are not encrypted – they just ask for Touch ID when launched
        let apps = targets.filter { AppLock.isApp($0) }
        if !apps.isEmpty { AppLock.shared.lock(apps) }
        let files = targets.filter { !AppLock.isApp($0) }
        guard !files.isEmpty else { return }
        SessionManager.shared.work.async {
            var errors: [String] = []
            for u in files {
                do { try Locker.lock(u) } catch { errors.append("“\(u.lastPathComponent)”: \(error.localizedDescription)") }
            }
            if !errors.isEmpty {
                DispatchQueue.main.async { UI.alert("Some items could not be locked", errors.joined(separator: "\n")) }
            }
        }
    }

    static func removeLock(_ urls: [URL]) {
        let targets = urls.map { URL(fileURLWithPath: $0.path) }.filter { Locker.isLocked($0) && fm.fileExists(atPath: $0.path) }
        guard !targets.isEmpty else { return }
        if targets.contains(where: { t in SessionManager.shared.sessions.contains { $0.locked == t.path } }) {
            UI.alert("The item is currently open", "Close it first, then try removing the lock again.")
            return
        }
        let reason = targets.count == 1
            ? "permanently remove the lock from “\(targets[0].deletingPathExtension().lastPathComponent)”"
            : "permanently remove the lock from \(targets.count) items"
        Auth.shared.request(reason) { ok in
            guard ok else { return }
            SessionManager.shared.work.async {
                var errors: [String] = []
                for u in targets {
                    do { try Locker.unlockForever(u) } catch { errors.append("“\(u.lastPathComponent)”: \(error.localizedDescription)") }
                }
                if !errors.isEmpty {
                    DispatchQueue.main.async { UI.alert("Removing the lock failed", errors.joined(separator: "\n")) }
                }
            }
        }
    }

    // MARK: Key backup and restore

    static func backupKey() {
        Auth.shared.request("back up the encryption key") { ok in
            guard ok else { return }
            NSApp.activate(ignoringOtherApps: true)
            let p = NSSavePanel()
            p.nameFieldStringValue = "File Lock key.flkey"
            p.message = "Keep this file somewhere safe (for example, an external drive). Anyone who has it can open your locked files."
            guard p.runModal() == .OK, let url = p.url else { return }
            do {
                let obj: [String: Any] = ["v": 1, "key": try KeyStore.exportData().base64EncodedString()]
                try JSONSerialization.data(withJSONObject: obj).write(to: url, options: .atomic)
                UI.alert("Key saved", url.path)
            } catch {
                UI.alert("Backup failed", error.localizedDescription)
            }
        }
    }

    static func restoreKey() {
        NSApp.activate(ignoringOtherApps: true)
        let p = NSOpenPanel()
        p.allowsMultipleSelection = false
        p.message = "Choose a key backup file (.flkey)"
        guard p.runModal() == .OK, let url = p.url else { return }
        guard UI.confirm("Replace the encryption key?",
                         "Files locked with the current key (and not with the key in the backup) won’t open after the replacement. Consider backing up the current key first.",
                         ok: "Replace") else { return }
        Auth.shared.request("restore the encryption key from a backup") { ok in
            guard ok else { return }
            do {
                let d = try Data(contentsOf: url)
                guard let obj = try JSONSerialization.jsonObject(with: d) as? [String: Any],
                      let s = obj["key"] as? String, let k = Data(base64Encoded: s) else {
                    throw FLError.io("The backup file is not valid.")
                }
                try KeyStore.replace(with: k)
                UI.alert("Key restored", "Files locked with this key can be opened again.")
            } catch {
                UI.alert("Restore failed", error.localizedDescription)
            }
        }
    }

    // MARK: Initial setup

    static func enableExtensions() {
        let plugins = Bundle.main.builtInPlugInsURL
        DispatchQueue.global().async {
            for name in ["FinderExt.appex", "PreviewExt.appex"] {
                if let u = plugins?.appendingPathComponent(name) {
                    try? Locker.run("/usr/bin/pluginkit", ["-a", u.path])
                }
            }
            for id in ["local.filelock.finder", "local.filelock.preview"] {
                try? Locker.run("/usr/bin/pluginkit", ["-e", "use", "-i", id])
            }
        }
    }

    static func showExtensionSettings() {
        FIFinderSyncController.showExtensionManagementInterface()
    }

    static func requestAccessibility(prompt: Bool) -> Bool {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(opts)
    }
}

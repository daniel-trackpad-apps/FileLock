import AppKit
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var status: StatusMenu?
    private var started = false
    private var allowed = false
    private var pending: [() -> Void] = []

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Only one copy: the app runs only from the Applications folder
        let path = Bundle.main.bundleURL.path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        allowed = path.hasPrefix("/Applications/") || path.hasPrefix(home + "/Applications/")
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(handleURL(_:reply:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if !allowed {
            UI.alert("Please move “File Lock” to the Applications folder",
                     "Drag the app into Applications and open it from there, so there is only one copy on your Mac.")
            NSApp.terminate(nil)
            return
        }
        started = true
        Paths.ensure()
        _ = try? KeyStore.key()
        SessionManager.shared.start()
        PreviewServer.shared.start()
        let st = StatusMenu()
        status = st
        SessionManager.shared.onChange = { [weak st] in st?.refresh() }
        try? SMAppService.mainApp.register()
        Actions.enableExtensions()
        Guard.shared.onMoved = { old, new in SessionManager.shared.moved(from: old, to: new) }
        Guard.shared.start()
        AppLock.shared.start()
        let queued = pending
        pending = []
        queued.forEach { $0() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self.firstRun() }
    }

    /// Actions that arrive before launch finishes wait until everything is ready
    private func run(_ work: @escaping () -> Void) {
        guard allowed else { return }
        if started { work() } else { pending.append(work) }
    }

    private func firstRun() {
        let ud = UserDefaults.standard
        if !ud.bool(forKey: "welcomed") {
            ud.set(true, forKey: "welcomed")
            NSApp.activate(ignoringOtherApps: true)
            let a = NSAlert()
            a.messageText = "“File Lock” is ready"
            a.informativeText = """
            The app runs in the background (the lock icon in the menu bar).

            • Right-click a file or folder → “Lock with Touch ID”.
            • Opening or previewing (Space) a locked item asks for your fingerprint.
            • When you close the file, it locks again by itself, including your changes.

            Next, macOS will ask for “Accessibility” permission – it’s needed to detect when you close a file.

            Backing up the encryption key is strongly recommended: without it, locked files can’t be opened if your Mac is reset.
            """
            a.addButton(withTitle: "Back Up Key Now")
            a.addButton(withTitle: "Later")
            let r = a.runModal()
            _ = Actions.requestAccessibility(prompt: true)
            if r == .alertFirstButtonReturn { Actions.backupKey() }
        } else if !Actions.requestAccessibility(prompt: false) {
            _ = Actions.requestAccessibility(prompt: true)
        }
    }

    func application(_ sender: NSApplication, open urls: [URL]) {
        run { SessionManager.shared.open(urls) }
    }

    @objc private func handleURL(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let s = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
              let c = URLComponents(string: s) else { return }
        let urls = (c.queryItems ?? []).filter { $0.name == "p" }.compactMap { $0.value }.map { URL(fileURLWithPath: $0) }
        let host = c.host
        run {
            switch host {
            case "lock": Actions.lock(urls)
            case "unlock": Actions.removeLock(urls)
            case "lockapp": AppLock.shared.lock(urls)
            case "unlockapp": AppLock.shared.unlock(urls)
            case "open": SessionManager.shared.open(urls)
            default: break
            }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if started { SessionManager.shared.finishAllSync() }
        return .terminateNow
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        status?.refresh()
        return false
    }
}

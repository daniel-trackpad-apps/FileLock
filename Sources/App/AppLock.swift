import AppKit

/// App locking: the app itself is not changed. When a locked app launches it is paused right away (SIGSTOP),
/// Touch ID is requested, and then it continues (SIGCONT) or is closed. Once approved, it stays open until you quit it.
final class AppLock {
    static let shared = AppLock()

    struct Entry: Codable, Equatable {
        let id: String      // bundle id
        var name: String
        var path: String
    }

    private(set) var entries: [Entry] = []
    private var approved = Set<pid_t>()
    private var pending = Set<pid_t>()
    private var kvo: NSKeyValueObservation?
    private let fm = FileManager.default

    /// Apps that can’t be locked
    static let excluded: Set<String> = ["com.apple.finder", "local.filelock", "com.apple.loginwindow",
                                        "com.apple.dock", "com.apple.systemuiserver", "com.apple.SecurityAgent"]

    private var store: URL { Paths.base.appendingPathComponent("apps.json") }
    /// Read-only copy for the Finder extension
    private var shared: URL? { Paths.group?.appendingPathComponent("lockedApps.json") }

    // MARK: Start

    func start() {
        if let d = try? Data(contentsOf: store), let e = try? JSONDecoder().decode([Entry].self, from: d) { entries = e }
        publish()
        // Apps already running at start count as approved (they lock on their next launch)
        for a in NSWorkspace.shared.runningApplications where isLocked(a) { approved.insert(a.processIdentifier) }
        // KVO fires earlier than the did-launch notification, before the app can show a window
        kvo = NSWorkspace.shared.observe(\.runningApplications, options: [.new]) { [weak self] _, change in
            let apps = change.newValue ?? []
            DispatchQueue.main.async { apps.forEach { self?.check($0) } }
        }
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(forName: NSWorkspace.willLaunchApplicationNotification, object: nil, queue: .main) { [weak self] n in
            if let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication { self?.check(a) }
        }
        nc.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] n in
            if let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication { self?.check(a) }
        }
        nc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            if let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
                self?.approved.remove(a.processIdentifier)
                self?.pending.remove(a.processIdentifier)
            }
        }
    }

    // MARK: Checking

    static func bundleID(at url: URL) -> String? { Bundle(url: url)?.bundleIdentifier }

    static func isApp(_ url: URL) -> Bool { url.pathExtension.lowercased() == "app" }

    func isLocked(id: String) -> Bool { entries.contains { $0.id == id } }

    private func isLocked(_ a: NSRunningApplication) -> Bool {
        guard let id = a.bundleIdentifier else { return false }
        return isLocked(id: id)
    }

    private func check(_ a: NSRunningApplication) {
        let pid = a.processIdentifier
        guard pid > 0, !a.isTerminated, isLocked(a), !approved.contains(pid), !pending.contains(pid) else { return }
        pending.insert(pid)
        kill(pid, SIGSTOP)
        let name = a.localizedName ?? entries.first { $0.id == a.bundleIdentifier }?.name ?? "the app"
        Auth.shared.request("open “\(name)”") { [weak self] ok in
            guard let self else { return }
            self.pending.remove(pid)
            if ok {
                self.approved.insert(pid)
                kill(pid, SIGCONT)
                a.activate()
            } else {
                kill(pid, SIGKILL)
            }
        }
    }

    // MARK: Adding and removing

    func lock(_ urls: [URL]) {
        var skipped: [String] = []
        for u in urls {
            let name = u.deletingPathExtension().lastPathComponent
            guard let id = Self.bundleID(at: u) else { skipped.append("“\(name)”: not recognized as an app."); continue }
            if Self.excluded.contains(id) { skipped.append("“\(name)”: this app can’t be locked."); continue }
            if let i = entries.firstIndex(where: { $0.id == id }) {
                entries[i].path = u.path
            } else {
                entries.append(Entry(id: id, name: name, path: u.path))
            }
            // If it is running now, it stays open and asks for Touch ID on its next launch
            for a in NSRunningApplication.runningApplications(withBundleIdentifier: id) { approved.insert(a.processIdentifier) }
        }
        save()
        if !skipped.isEmpty { UI.alert("Some apps could not be locked", skipped.joined(separator: "\n")) }
    }

    func unlock(ids: [String]) {
        let names = entries.filter { ids.contains($0.id) }.map { $0.name }
        guard !names.isEmpty else { return }
        let reason = names.count == 1 ? "remove the lock from “\(names[0])”" : "remove the lock from \(names.count) apps"
        Auth.shared.request(reason) { ok in
            guard ok else { return }
            self.entries.removeAll { ids.contains($0.id) }
            self.save()
        }
    }

    func unlock(_ urls: [URL]) {
        unlock(ids: urls.compactMap { Self.bundleID(at: $0) })
    }

    private func save() {
        if let d = try? JSONEncoder().encode(entries) { try? d.write(to: store, options: .atomic) }
        publish()
    }

    private func publish() {
        guard let s = shared else { return }
        let paths = entries.map { $0.path } + entries.map { $0.id }
        if let d = try? JSONSerialization.data(withJSONObject: paths) { try? d.write(to: s, options: .atomic) }
    }
}

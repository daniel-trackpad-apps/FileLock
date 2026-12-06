import AppKit

struct Session: Codable {
    let id: String
    var locked: String
    let plain: String
    let isDir: Bool
    var fingerprint: String
    let opened: Date
    var misses: Int = 0
}

/// Manages opened files: decrypting, tracking until closed, and re-locking
final class SessionManager {
    static let shared = SessionManager()
    let work = DispatchQueue(label: "local.filelock.work")
    private(set) var sessions: [Session] = []
    private var finishing = Set<String>()
    private var checking = false
    private var timer: Timer?
    var onChange: (() -> Void)?
    let fm = FileManager.default

    func start() {
        recover()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.tick() }
    }

    // MARK: Opening

    func open(_ urls: [URL]) {
        let files = urls.map { URL(fileURLWithPath: $0.path) }.filter { Locker.isLocked($0) && fm.fileExists(atPath: $0.path) }
        guard !files.isEmpty else { return }
        var toAuth: [URL] = []
        for u in files {
            if let s = sessions.first(where: { $0.locked == u.path }) {
                NSWorkspace.shared.open(URL(fileURLWithPath: s.plain))
            } else {
                toAuth.append(u)
            }
        }
        guard !toAuth.isEmpty else { return }
        let reason = toAuth.count == 1
            ? "open “\(toAuth[0].deletingPathExtension().lastPathComponent)”"
            : "open \(toAuth.count) locked items"
        Auth.shared.request(reason) { ok in
            guard ok else { return }
            for u in toAuth { self.openOne(u) }
        }
    }

    private func openOne(_ locked: URL) {
        work.async {
            do {
                let id = UUID().uuidString
                let dir = Paths.openRoot.appendingPathComponent(id, isDirectory: true)
                let plain: URL
                do {
                    plain = try Locker.decrypt(locked, into: dir)
                } catch {
                    try? self.fm.removeItem(at: dir)
                    throw error
                }
                let s = Session(id: id, locked: locked.path, plain: plain.path,
                                isDir: Locker.isDir(plain), fingerprint: Fingerprint.of(plain), opened: Date())
                DispatchQueue.main.async {
                    self.sessions.append(s)
                    self.save()
                    self.onChange?()
                    NSWorkspace.shared.open(plain)
                }
            } catch {
                DispatchQueue.main.async {
                    UI.alert("Can’t open “\(locked.deletingPathExtension().lastPathComponent)”", error.localizedDescription)
                }
            }
        }
    }

    // MARK: Tracking

    private func tick() {
        guard !checking, !sessions.isEmpty else { return }
        checking = true
        let snapshot = sessions.filter { !finishing.contains($0.id) }
        let pids = InUse.regularPIDs()
        DispatchQueue.global(qos: .utility).async {
            let wins = InUse.windows(pids)
            var results: [String: Bool] = [:]
            for s in snapshot {
                if Date().timeIntervalSince(s.opened) < 6 { results[s.id] = true; continue }
                results[s.id] = InUse.isInUse(plainPath: s.plain, isDir: s.isDir, windows: wins)
            }
            DispatchQueue.main.async {
                self.checking = false
                for (id, used) in results {
                    guard let i = self.sessions.firstIndex(where: { $0.id == id }) else { continue }
                    if used {
                        self.sessions[i].misses = 0
                    } else {
                        self.sessions[i].misses += 1
                        if self.sessions[i].misses >= 2 { self.finish(id) }
                    }
                }
            }
        }
    }

    // MARK: Re-locking

    func finish(_ id: String) {
        guard let s = sessions.first(where: { $0.id == id }), !finishing.contains(id) else { return }
        finishing.insert(id)
        work.async {
            var err: Error?
            do { try self.finishSync(s) } catch { err = error }
            DispatchQueue.main.async {
                self.finishing.remove(id)
                if let e = err {
                    if let i = self.sessions.firstIndex(where: { $0.id == id }) { self.sessions[i].misses = -30 }
                    UI.alert("Re-locking failed", "“\(URL(fileURLWithPath: s.plain).lastPathComponent)”: \(e.localizedDescription)\nThe opened copy was kept and will be retried.")
                } else {
                    self.sessions.removeAll { $0.id == id }
                }
                self.save()
                self.onChange?()
            }
        }
    }

    /// A locked item was moved (approved with Touch ID) while open – re-lock it at its new location
    func moved(from old: String, to new: String) {
        for i in sessions.indices where sessions[i].locked == old { sessions[i].locked = new }
        save()
    }

    func finishAll() {
        for s in sessions { finish(s.id) }
    }

    /// On quit – lock everything before exiting
    func finishAllSync() {
        work.sync {}
        for s in sessions where !finishing.contains(s.id) {
            try? finishSync(s)
        }
        sessions.removeAll { !fm.fileExists(atPath: URL(fileURLWithPath: $0.plain).deletingLastPathComponent().path) }
        save()
    }

    private func finishSync(_ s: Session) throws {
        let plain = URL(fileURLWithPath: s.plain)
        let locked = URL(fileURLWithPath: s.locked)
        let holder = plain.deletingLastPathComponent()
        if fm.fileExists(atPath: plain.path) {
            let changed = Fingerprint.of(plain) != s.fingerprint
            if changed || !fm.fileExists(atPath: locked.path) {
                try Locker.relock(plain: plain, to: locked, isDir: s.isDir)
            } else {
                // Items locked by older versions get the new icon when they are closed
                LockIcon.apply(LockIcon.original(of: plain), to: locked)
                Guard.shared.add(locked.path)
            }
        }
        try fm.removeItem(at: holder)
    }

    // MARK: Journal (for recovery after a crash)

    private func save() {
        if let d = try? JSONEncoder().encode(sessions) {
            try? d.write(to: Paths.journal, options: .atomic)
        }
    }

    private func recover() {
        guard let d = try? Data(contentsOf: Paths.journal),
              let old = try? JSONDecoder().decode([Session].self, from: d) else { return }
        var left: [Session] = []
        for s in old {
            let holder = URL(fileURLWithPath: s.plain).deletingLastPathComponent()
            guard fm.fileExists(atPath: holder.path) else { continue }
            do { try finishSync(s) } catch { left.append(s) }
        }
        sessions = left
        save()
    }
}

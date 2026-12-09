import AppKit

/// Guards locked items: moving, renaming, trashing or deleting them the normal way (Finder, drag, etc.)
/// asks for Touch ID. If not approved, the item goes back to where it was.
/// So that a deletion can be undone too, each item has a hidden APFS clone (it takes no extra disk space).
final class Guard {
    static let shared = Guard()
    private let q = DispatchQueue(label: "local.filelock.guard")
    private let fm = FileManager.default

    private struct Record: Codable {
        var path: String
        var clone: String?
        let ino: UInt64
        let dev: Int32
    }

    private final class Watch {
        var rec: Record
        var fd: Int32 = -1
        var src: DispatchSourceFileSystemObject?
        var busy = false
        var dirty = false
        init(_ r: Record) { rec = r }
    }

    private var items: [String: Watch] = [:]
    private var lastDenied: Date?
    private var tick: DispatchSourceTimer?
    private var ticks = 0
    /// Called on main after an approved move (old, new) – to update open files
    var onMoved: ((String, String) -> Void)?

    private var registry: URL { Paths.base.appendingPathComponent("guard.json") }

    // MARK: Start

    func start() {
        var lim = rlimit()
        if getrlimit(RLIMIT_NOFILE, &lim) == 0, lim.rlim_cur < 8192 {
            lim.rlim_cur = min(8192, lim.rlim_max)
            setrlimit(RLIMIT_NOFILE, &lim)
        }
        q.async {
            let found = self.spotlight()
            self.load()
            for p in found { self.addLocked(p) }
            // Registered items missing from their place – deleted or moved while the app was not running
            for w in Array(self.items.values) where w.src == nil {
                if self.ident(w.rec.path) == nil, let c = w.rec.clone, self.fm.fileExists(atPath: c),
                   self.volumeMounted(w.rec.path) {
                    self.deleted(w, whileOff: true)
                }
            }
            self.save()
            let t = DispatchSource.makeTimerSource(queue: self.q)
            t.schedule(deadline: .now() + 3, repeating: 3)
            t.setEventHandler { [weak self] in self?.periodic() }
            t.resume()
            self.tick = t
        }
    }

    private func periodic() {
        ticks += 1
        for w in items.values where w.src != nil { check(w) }
        if ticks % 20 == 0 {   // Every minute: new locked items (copied in from elsewhere) and drives that came back
            let found = spotlight()
            for p in found { addLocked(p) }
            for w in items.values where w.src == nil && !w.busy {
                if let id = ident(w.rec.path), id.ino == w.rec.ino, id.dev == w.rec.dev { attach(w) }
            }
            save()
        }
    }

    private func spotlight() -> [String] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        p.arguments = ["kMDItemFSName == '*.filelock'c"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let all = String(data: data, encoding: .utf8)?.split(separator: "\n").map(String.init) ?? []
        return all.filter { !$0.isEmpty && !Paths.isInternal(URL(fileURLWithPath: $0)) && !isGuardPath($0) }
    }

    // MARK: App interface

    /// Start guarding a locked item (after locking or re-locking)
    func add(_ path: String) {
        q.sync { addLocked(path); save() }
    }

    /// Stop guarding – before the app itself replaces or deletes the file
    func remove(_ path: String) {
        q.sync {
            for (k, w) in items where w.rec.path == path { drop(k, w) }
            save()
        }
    }

    // MARK: Internals

    private func key(_ dev: Int32, _ ino: UInt64) -> String { "\(dev):\(ino)" }

    private func ident(_ path: String) -> (dev: Int32, ino: UInt64)? {
        var st = stat()
        guard lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return nil }
        return (st.st_dev, UInt64(st.st_ino))
    }

    private func devOf(_ path: String) -> Int32? {
        var st = stat()
        return stat(path, &st) == 0 ? st.st_dev : nil
    }

    private func isGuardPath(_ p: String) -> Bool {
        p.contains("/guard.noindex/") || p.contains("/.filelock-guard.noindex/")
    }

    private func isTrash(_ p: String) -> Bool {
        p.contains("/.Trash/") || p.contains("/.Trashes/")
    }

    private func volumeMounted(_ p: String) -> Bool {
        guard p.hasPrefix("/Volumes/") else { return true }
        let parts = p.split(separator: "/", maxSplits: 3)
        guard parts.count >= 2 else { return true }
        return fm.fileExists(atPath: "/Volumes/" + parts[1])
    }

    private func isDirectory(_ p: String) -> Bool {
        var d: ObjCBool = false
        return fm.fileExists(atPath: p, isDirectory: &d) && d.boolValue
    }

    private func name(_ p: String) -> String {
        URL(fileURLWithPath: p).deletingPathExtension().lastPathComponent
    }

    /// The clone folder has to be on the same drive as the file
    private func guardDir(for path: String, dev: Int32) -> URL? {
        let home = Paths.base.appendingPathComponent("guard.noindex", isDirectory: true)
        try? fm.createDirectory(at: home, withIntermediateDirectories: true)
        if devOf(home.path) == dev { return home }
        guard let vol = (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeURLKey]))?.volume else { return nil }
        let d = vol.appendingPathComponent(".filelock-guard.noindex", isDirectory: true)
        try? fm.createDirectory(at: d, withIntermediateDirectories: true)
        return devOf(d.path) == dev ? d : nil
    }

    private func addLocked(_ path: String) {
        guard URL(fileURLWithPath: path).pathExtension.lowercased() == Locker.ext,
              let id = ident(path) else { return }
        let k = key(id.dev, id.ino)
        if let w = items[k] {
            if w.busy { return }
            if w.rec.path != path {
                if let cur = ident(w.rec.path), cur.ino == id.ino, cur.dev == id.dev {
                    // Same file under two names – keep the existing one
                } else {
                    w.rec.path = path
                }
            }
            if w.src == nil { attach(w) }
            return
        }
        var clone: String?
        if let d = guardDir(for: path, dev: id.dev) {
            let c = d.appendingPathComponent(UUID().uuidString).path
            if clonefile(path, c, UInt32(CLONE_NOFOLLOW)) == 0 { clone = c }
        }
        let w = Watch(Record(path: path, clone: clone, ino: id.ino, dev: id.dev))
        items[k] = w
        attach(w)
    }

    private func attach(_ w: Watch) {
        guard w.src == nil else { return }
        let fd = open(w.rec.path, O_EVTONLY)
        guard fd >= 0 else { return }
        var st = stat()
        guard fstat(fd, &st) == 0, UInt64(st.st_ino) == w.rec.ino, st.st_dev == w.rec.dev else { close(fd); return }
        w.fd = fd
        let s = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.rename, .delete, .link, .revoke], queue: q)
        s.setEventHandler { [weak self, weak w, weak s] in
            guard let self, let w, let s else { return }
            if s.data.contains(.revoke) {   // The drive was disconnected
                self.detach(w)
                return
            }
            self.check(w)
        }
        s.setCancelHandler { close(fd) }
        w.src = s
        s.resume()
    }

    private func detach(_ w: Watch) {
        w.src?.cancel()
        w.src = nil
        w.fd = -1
    }

    private func drop(_ k: String, _ w: Watch) {
        detach(w)
        if let c = w.rec.clone { try? fm.removeItem(atPath: c) }
        items[k] = nil
    }

    private func load() {
        guard let d = try? Data(contentsOf: registry),
              let recs = try? JSONDecoder().decode([Record].self, from: d) else { return }
        for var r in recs {
            // The drive number (dev) can change after a restart – match by path and file number
            if let id = ident(r.path), id.ino == r.ino, id.dev != r.dev { r = Record(path: r.path, clone: r.clone, ino: r.ino, dev: id.dev) }
            let k = key(r.dev, r.ino)
            if let old = items[k], old.rec.path == r.path {
                // Duplicate entry for the same file (from an earlier version) – keep one, delete the extra clone
                if let c = r.clone, c != old.rec.clone { try? fm.removeItem(atPath: c) }
                continue
            }
            let w = Watch(r)
            items[k] = w
            if let id = ident(r.path), id.ino == r.ino, id.dev == r.dev { attach(w) }
        }
    }

    private func save() {
        let recs = items.values.map { $0.rec }
        if let d = try? JSONEncoder().encode(recs) { try? d.write(to: registry, options: .atomic) }
    }

    private func currentPath(_ w: Watch) -> String? {
        guard w.src != nil, w.fd >= 0 else { return nil }
        var buf = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(w.fd, F_GETPATH, &buf) != -1 else { return nil }
        return String(cString: buf)
    }

    private func check(_ w: Watch) {
        guard w.src != nil else { return }
        if w.busy { w.dirty = true; return }
        let old = w.rec.path
        if let id = ident(old), id.ino == w.rec.ino, id.dev == w.rec.dev { return }
        if let now = currentPath(w), now != old, !isGuardPath(now),
           let id = ident(now), id.ino == w.rec.ino, id.dev == w.rec.dev {
            moved(w, from: old, to: now)
        } else {
            deleted(w, whileOff: false)
        }
    }

    // MARK: Asking for approval

    private func ask(_ w: Watch, _ reason: String, _ done: @escaping (Bool) -> Void) {
        w.busy = true
        let finish: (Bool) -> Void = { ok in
            if !ok { self.lastDenied = Date() }
            w.busy = false
            done(ok)
            if w.dirty {
                w.dirty = false
                self.check(w)
            }
        }
        // Several items moved together: after one is cancelled, the rest go back without asking again
        if let t = lastDenied, Date().timeIntervalSince(t) < 3 {
            finish(false)
            return
        }
        DispatchQueue.main.async {
            Auth.shared.request(reason) { ok in
                self.q.async { finish(ok) }
            }
        }
    }

    // MARK: Moving

    private func moved(_ w: Watch, from old: String, to new: String) {
        let oldDir = (old as NSString).deletingLastPathComponent
        let toTrash = isTrash(new) && !isTrash(old)
        let itself = isDirectory(oldDir)   // The original folder still exists = the item itself was moved or renamed
        if isTrash(old) || (!itself && !toTrash) {
            // Out of the Trash, or a whole folder moved (with the locked item inside) – no need to ask
            accept(w, from: old, to: new)
            return
        }
        let sameDir = (new as NSString).deletingLastPathComponent == oldDir
        let reason = toTrash ? "move “\(name(old))” to the Trash"
            : sameDir ? "rename “\(name(old))”"
            : "move “\(name(old))”"
        ask(w, reason) { ok in
            guard self.items[self.key(w.rec.dev, w.rec.ino)] === w else { return }
            if ok {
                self.accept(w, from: old, to: new)
            } else {
                self.putBack(w, from: new, to: old)
            }
        }
    }

    private func accept(_ w: Watch, from old: String, to new: String) {
        w.rec.path = new
        save()
        DispatchQueue.main.async { self.onMoved?(old, new) }
    }

    private func putBack(_ w: Watch, from new: String, to old: String) {
        var target = URL(fileURLWithPath: old)
        try? fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: target.path) { target = Paths.unique(target) }
        do {
            try fm.moveItem(atPath: new, toPath: target.path)
            w.rec.path = target.path
            save()
        } catch {
            accept(w, from: old, to: new)
        }
    }

    // MARK: Deleting

    private func deleted(_ w: Watch, whileOff: Bool) {
        let k = key(w.rec.dev, w.rec.ino)
        let path = w.rec.path
        // Deleted from the Trash (moving to the Trash was already approved), or there is no clone to restore
        if isTrash(path) || w.rec.clone == nil || !fm.fileExists(atPath: w.rec.clone!) {
            drop(k, w)
            save()
            return
        }
        detach(w)
        let reason = whileOff
            ? "confirm that “\(name(path))” was deleted (it is no longer in its place)"
            : "delete “\(name(path))”"
        ask(w, reason) { ok in
            guard self.items[k] === w else { return }
            if ok {
                self.drop(k, w)
            } else {
                self.restore(w)
            }
            self.save()
        }
    }

    /// Restores a deleted item from its hidden clone
    private func restore(_ w: Watch) {
        guard let c = w.rec.clone else { return }
        var target = URL(fileURLWithPath: w.rec.path)
        try? fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: target.path) { target = Paths.unique(target) }
        let k = key(w.rec.dev, w.rec.ino)
        guard clonefile(c, target.path, UInt32(CLONE_NOFOLLOW)) == 0 || (try? fm.copyItem(atPath: c, toPath: target.path)) != nil,
              let id = ident(target.path) else { return }
        // The restored file has a new file ID – register it again (the old clone stays as its clone)
        items[k] = nil
        let nw = Watch(Record(path: target.path, clone: c, ino: id.ino, dev: id.dev))
        items[key(id.dev, id.ino)] = nw
        attach(nw)
    }
}

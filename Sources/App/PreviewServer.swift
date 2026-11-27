import Foundation

/// Serves the Quick Look extension (Space in Finder):
/// the extension writes a request to the shared folder, the app asks for Touch ID, decrypts, and returns a path.
final class PreviewServer {
    static let shared = PreviewServer()
    private var root: URL?
    private var source: DispatchSourceFileSystemObject?
    private var timer: Timer?
    private var inflight = Set<String>()
    private let fm = FileManager.default

    private var requests: URL? { root?.appendingPathComponent("requests", isDirectory: true) }
    private var previews: URL? { root?.appendingPathComponent("previews", isDirectory: true) }

    func start() {
        guard let g = Paths.group else { return }
        let req = g.appendingPathComponent("requests", isDirectory: true)
        let prev = g.appendingPathComponent("previews", isDirectory: true)
        root = g
        try? fm.createDirectory(at: req, withIntermediateDirectories: true)
        try? fm.removeItem(at: prev)
        try? fm.createDirectory(at: prev, withIntermediateDirectories: true)
        if let old = try? fm.contentsOfDirectory(at: req, includingPropertiesForKeys: nil) {
            for f in old { try? fm.removeItem(at: f) }
        }
        let fd = open(req.path, O_EVTONLY)
        if fd >= 0 {
            let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
            src.setEventHandler { [weak self] in self?.scan() }
            src.setCancelHandler { close(fd) }
            src.resume()
            source = src
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in self?.scan() }
    }

    private func scan() {
        guard let req = requests, let prev = previews else { return }
        if let items = try? fm.contentsOfDirectory(atPath: req.path) {
            for f in items where f.hasSuffix(".req") {
                let id = String(f.dropLast(4))
                let file = req.appendingPathComponent(f)
                guard !inflight.contains(id) else { continue }
                defer { try? fm.removeItem(at: file) }
                guard let d = try? Data(contentsOf: file),
                      let obj = try? JSONSerialization.jsonObject(with: d) as? [String: String],
                      let path = obj["path"] else { continue }
                inflight.insert(id)
                handle(id, path)
            }
        }
        if let items = try? fm.contentsOfDirectory(atPath: prev.path) {
            let now = Date()
            for f in items {
                let u = prev.appendingPathComponent(f)
                if f.hasSuffix(".release") {
                    let id = String(f.dropLast(8))
                    try? fm.removeItem(at: prev.appendingPathComponent(id, isDirectory: true))
                    try? fm.removeItem(at: prev.appendingPathComponent(id + ".ready"))
                    if !inflight.contains(id) { try? fm.removeItem(at: u) }
                    continue
                }
                // Safety cleanup: no opened copy stays longer than 20 minutes
                if let c = (try? u.resourceValues(forKeys: [.creationDateKey]))?.creationDate,
                   now.timeIntervalSince(c) > 20 * 60 {
                    try? fm.removeItem(at: u)
                }
            }
        }
    }

    private func handle(_ id: String, _ path: String) {
        let url = URL(fileURLWithPath: path)
        guard Locker.isLocked(url), fm.fileExists(atPath: url.path) else {
            reply(id, ["status": "error", "message": "File not found."])
            inflight.remove(id)
            return
        }
        let name = url.deletingPathExtension().lastPathComponent
        Auth.shared.request("preview “\(name)”") { ok in
            guard ok else {
                self.reply(id, ["status": "denied"])
                self.inflight.remove(id)
                return
            }
            guard let prev = self.previews else { return }
            SessionManager.shared.work.async {
                var result: [String: String]
                do {
                    let plain = try Locker.decrypt(url, into: prev.appendingPathComponent(id, isDirectory: true))
                    result = ["status": "ok", "path": plain.path]
                } catch {
                    result = ["status": "error", "message": error.localizedDescription]
                }
                DispatchQueue.main.async {
                    self.reply(id, result)
                    self.inflight.remove(id)
                }
            }
        }
    }

    private func reply(_ id: String, _ obj: [String: String]) {
        guard let prev = previews, let d = try? JSONSerialization.data(withJSONObject: obj) else { return }
        try? d.write(to: prev.appendingPathComponent(id + ".ready"), options: .atomic)
    }
}

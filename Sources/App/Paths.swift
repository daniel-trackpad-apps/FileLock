import Foundation

enum Paths {
    static let fm = FileManager.default

    static var base: URL {
        fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("local.filelock", isDirectory: true)
    }
    static var openRoot: URL { base.appendingPathComponent("open.noindex", isDirectory: true) }
    static var work: URL { base.appendingPathComponent("work.noindex", isDirectory: true) }
    static var journal: URL { base.appendingPathComponent("sessions.json") }

    static var groupID: String {
        Bundle.main.object(forInfoDictionaryKey: "FLAppGroup") as? String ?? ""
    }
    static var group: URL? {
        groupID.isEmpty ? nil : fm.containerURL(forSecurityApplicationGroupIdentifier: groupID)
    }

    static func ensure() {
        for d in [base, openRoot, work] {
            try? fm.createDirectory(at: d, withIntermediateDirectories: true)
        }
        var b = base
        var v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? b.setResourceValues(v)
        // The temporary work folder is cleaned on every launch
        if let items = try? fm.contentsOfDirectory(at: work, includingPropertiesForKeys: nil) {
            for i in items { try? fm.removeItem(at: i) }
        }
    }

    static func isInternal(_ url: URL) -> Bool {
        let p = url.standardizedFileURL.path
        if p.hasPrefix(base.path) { return true }
        if let g = group, p.hasPrefix(g.path) { return true }
        return false
    }

    /// A free name: "Name 2", "Name 3"...
    static func unique(_ url: URL) -> URL {
        if !fm.fileExists(atPath: url.path) { return url }
        let dir = url.deletingLastPathComponent()
        let name = url.lastPathComponent
        var stem = name
        var ext = ""
        if name.hasSuffix(".filelock") {
            stem = String(name.dropLast(9)); ext = ".filelock"
        }
        let inner = (stem as NSString).pathExtension
        let innerStem = (stem as NSString).deletingPathExtension
        for n in 2...999 {
            let candidate = inner.isEmpty ? "\(innerStem) \(n)\(ext)" : "\(innerStem) \(n).\(inner)\(ext)"
            let u = dir.appendingPathComponent(candidate)
            if !fm.fileExists(atPath: u.path) { return u }
        }
        return dir.appendingPathComponent(UUID().uuidString + "-" + name)
    }
}

import AppKit
import ApplicationServices
import CryptoKit

/// Detects whether an opened file is still in use by any app
enum InUse {
    struct Win { let doc: String?; let title: String? }

    /// Call from the main thread to collect the PIDs
    static func regularPIDs() -> [pid_t] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .map { $0.processIdentifier }
    }

    static func windows(_ pids: [pid_t]) -> [Win] {
        guard AXIsProcessTrusted() else { return [] }
        var out: [Win] = []
        for pid in pids {
            let el = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(el, 0.25)
            var v: CFTypeRef?
            guard AXUIElementCopyAttributeValue(el, kAXWindowsAttribute as CFString, &v) == .success,
                  let wins = v as? [AXUIElement] else { continue }
            for w in wins {
                var d: CFTypeRef?
                var t: CFTypeRef?
                AXUIElementCopyAttributeValue(w, kAXDocumentAttribute as CFString, &d)
                AXUIElementCopyAttributeValue(w, kAXTitleAttribute as CFString, &t)
                out.append(Win(doc: d as? String, title: t as? String))
            }
        }
        return out
    }

    static func isInUse(plainPath: String, isDir: Bool, windows: [Win]) -> Bool {
        for w in windows {
            guard let d = w.doc else { continue }
            let p = URL(string: d)?.standardizedFileURL.path ?? d
            if p == plainPath || p.hasPrefix(plainPath + "/") { return true }
        }
        let name = (plainPath as NSString).lastPathComponent
        let stem = (name as NSString).deletingPathExtension
        for w in windows {
            guard let t = w.title, !t.isEmpty else { continue }
            if t == name || t == stem { return true }
            if name.count >= 4 && t.hasPrefix(name) { return true }
            if stem.count >= 4 && t.hasPrefix(stem) { return true }
        }
        return lsof(plainPath, isDir: isDir)
    }

    static func lsof(_ path: String, isDir: Bool) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        p.arguments = isDir ? ["-t", "+D", path] : ["-t", "--", path]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let me = String(ProcessInfo.processInfo.processIdentifier)
        let pids = String(data: data, encoding: .utf8)?
            .split(separator: "\n").map(String.init).filter { !$0.isEmpty && $0 != me } ?? []
        return !pids.isEmpty
    }
}

/// A content "fingerprint" used to tell whether the item was edited
enum Fingerprint {
    static func of(_ url: URL) -> String {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return "missing" }
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        func line(_ u: URL, _ rel: String) -> String {
            let v = try? u.resourceValues(forKeys: Set(keys))
            let m = v?.contentModificationDate?.timeIntervalSince1970 ?? 0
            return "\(rel)|\(v?.fileSize ?? -1)|\(m)"
        }
        if !isDir.boolValue { return line(url, "") }
        var lines: [String] = []
        if let en = fm.enumerator(at: url, includingPropertiesForKeys: keys) {
            for case let u as URL in en {
                lines.append(line(u, String(u.path.dropFirst(url.path.count))))
            }
        }
        lines.sort()
        let digest = SHA256.hash(data: Data(lines.joined(separator: "\n").utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

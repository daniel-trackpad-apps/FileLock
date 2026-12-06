import Foundation
import CryptoKit

enum Locker {
    static let ext = "filelock"
    static let fm = FileManager.default

    static func isLocked(_ u: URL) -> Bool { u.pathExtension.lowercased() == ext }

    static func isDir(_ u: URL) -> Bool {
        var d: ObjCBool = false
        return fm.fileExists(atPath: u.path, isDirectory: &d) && d.boolValue
    }

    static func run(_ tool: String, _ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let errPipe = Pipe()
        p.standardError = errPipe
        p.standardOutput = FileHandle.nullDevice
        try p.run()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        if p.terminationStatus != 0 {
            let e = String(data: errData, encoding: .utf8) ?? ""
            throw FLError.io("The file operation failed: \(e)")
        }
    }

    private static func lockedURL(for src: URL) -> URL {
        let clean = URL(fileURLWithPath: src.path)
        return clean.deletingLastPathComponent()
            .appendingPathComponent(clean.lastPathComponent + "." + ext, isDirectory: false)
    }

    private static func partURL(for dst: URL) -> URL {
        dst.deletingLastPathComponent().appendingPathComponent("." + dst.lastPathComponent + ".part", isDirectory: false)
    }

    /// Encrypts an item (file or folder) and replaces it with a .filelock file
    @discardableResult
    static func lock(_ srcIn: URL) throws -> URL {
        let src = URL(fileURLWithPath: srcIn.path)
        let key = try KeyStore.key()
        let dir = isDir(src)
        let dst = Paths.unique(lockedURL(for: src))
        let part = partURL(for: dst)
        let icon = LockIcon.original(of: src)
        try encryptItem(src, isDir: dir, to: part, key: key)
        do {
            try fm.moveItem(at: part, to: dst)
        } catch {
            try? fm.removeItem(at: part)
            throw error
        }
        LockIcon.apply(icon, to: dst)
        Guard.shared.add(dst.path)
        try fm.removeItem(at: src)
        return dst
    }

    private static func encryptItem(_ src: URL, isDir dir: Bool, to part: URL, key: SymmetricKey) throws {
        var input = src
        var archive: URL?
        if dir {
            let a = Paths.work.appendingPathComponent(UUID().uuidString + ".cpio")
            try run("/usr/bin/ditto", ["-c", "--keepParent", src.path, a.path])
            input = a
            archive = a
        }
        defer { if let a = archive { try? fm.removeItem(at: a) } }
        do {
            try FLCrypto.encrypt(src: input, dst: part, isDir: dir, key: key)
        } catch {
            try? fm.removeItem(at: part)
            throw error
        }
    }

    /// Decrypts into an empty folder. Returns the path of the opened item.
    static func decrypt(_ locked: URL, into dir: URL) throws -> URL {
        let key = try KeyStore.key()
        let header = try FLCrypto.readHeader(locked)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        if header.isDir {
            let a = Paths.work.appendingPathComponent(UUID().uuidString + ".cpio")
            defer { try? fm.removeItem(at: a) }
            try FLCrypto.decrypt(src: locked, dst: a, key: key)
            try run("/usr/bin/ditto", ["-x", a.path, dir.path])
            let items = try fm.contentsOfDirectory(atPath: dir.path).filter { $0 != ".DS_Store" }
            guard let first = items.first else { throw FLError.corrupted }
            return dir.appendingPathComponent(first, isDirectory: true)
        } else {
            let name = locked.deletingPathExtension().lastPathComponent
            let out = dir.appendingPathComponent(name, isDirectory: false)
            try FLCrypto.decrypt(src: locked, dst: out, key: key)
            return out
        }
    }

    /// Permanently removes the lock – the item becomes a regular item again, in the same place
    @discardableResult
    static func unlockForever(_ locked: URL) throws -> URL {
        let tmp = Paths.work.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: tmp) }
        let plain = try decrypt(locked, into: tmp)
        let dest = Paths.unique(locked.deletingLastPathComponent().appendingPathComponent(plain.lastPathComponent))
        try fm.moveItem(at: plain, to: dest)
        Guard.shared.remove(locked.path)
        do { try fm.removeItem(at: locked) } catch { Guard.shared.add(locked.path); throw error }
        return dest
    }

    /// Re-locks an opened copy (saves the changes into the locked file)
    static func relock(plain: URL, to locked: URL, isDir dir: Bool) throws {
        let key = try KeyStore.key()
        try? fm.createDirectory(at: locked.deletingLastPathComponent(), withIntermediateDirectories: true)
        let part = partURL(for: locked)
        try encryptItem(plain, isDir: dir, to: part, key: key)
        if fm.fileExists(atPath: locked.path) {
            Guard.shared.remove(locked.path)
            do { _ = try fm.replaceItemAt(locked, withItemAt: part) } catch { Guard.shared.add(locked.path); throw error }
        } else {
            try fm.moveItem(at: part, to: locked)
        }
        LockIcon.apply(LockIcon.original(of: plain), to: locked)
        Guard.shared.add(locked.path)
    }
}

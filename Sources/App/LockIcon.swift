import AppKit
import UniformTypeIdentifiers

/// The icon of a locked item: the original file or folder icon, with a small lock in the corner
enum LockIcon {
    static let mint = NSColor(srgbRed: 0.10, green: 0.62, blue: 0.52, alpha: 1)

    /// Call before the original item is removed
    static func original(of item: URL) -> NSImage {
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: item.path, isDirectory: &isDir)
        if isDir.boolValue { return NSWorkspace.shared.icon(forFile: item.path) }
        // For files: the generic icon of the file type only (no content preview, so nothing of the locked file leaks)
        if let t = UTType(filenameExtension: item.pathExtension) { return NSWorkspace.shared.icon(for: t) }
        return NSWorkspace.shared.icon(for: .data)
    }

    static func apply(_ base: NSImage, to locked: URL) {
        // Stored as the file’s custom icon; the .filelock extension is hidden so the original name shows
        NSWorkspace.shared.setIcon(badged(base), forFile: locked.path, options: [])
        var u = locked
        var v = URLResourceValues()
        v.hasHiddenExtension = true
        try? u.setResourceValues(v)
    }

    static func badged(_ base: NSImage) -> NSImage {
        NSImage(size: NSSize(width: 512, height: 512), flipped: false) { rect in
            let S = rect.width
            base.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)

            // A small circle in the bottom-right corner with a white lock inside
            let d = S * 0.34
            let r = NSRect(x: rect.maxX - d - S * 0.03, y: rect.minY + S * 0.05, width: d, height: d)
            NSGraphicsContext.saveGraphicsState()
            let sh = NSShadow()
            sh.shadowColor = NSColor(white: 0, alpha: 0.30)
            sh.shadowOffset = NSSize(width: 0, height: -S * 0.006)
            sh.shadowBlurRadius = S * 0.02
            sh.set()
            NSColor.white.setFill()
            NSBezierPath(ovalIn: r).fill()
            NSGraphicsContext.restoreGraphicsState()
            mint.setFill()
            NSBezierPath(ovalIn: r.insetBy(dx: S * 0.018, dy: S * 0.018)).fill()

            let cfg = NSImage.SymbolConfiguration(pointSize: d * 0.42, weight: .bold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
            if let lock = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
                let ls = lock.size
                lock.draw(in: NSRect(x: r.midX - ls.width / 2, y: r.midY - ls.height / 2, width: ls.width, height: ls.height))
            }
            return true
        }
    }
}

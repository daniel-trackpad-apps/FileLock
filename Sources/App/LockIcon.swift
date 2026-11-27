import AppKit

/// The icon of a locked item: the original file or folder icon, with a small lock in the corner
enum LockIcon {
    static let mint = NSColor(srgbRed: 0.10, green: 0.62, blue: 0.52, alpha: 1)

    /// Call before the original item is removed
    static func original(of item: URL) -> NSImage {
        NSWorkspace.shared.icon(forFile: item.path)
    }

    static func apply(_ base: NSImage, to locked: URL) {
        guard let img = badged(base) else { return }
        NSWorkspace.shared.setIcon(img, forFile: locked.path, options: [])
    }

    static func badged(_ base: NSImage) -> NSImage? {
        let px = 1024
        let S: CGFloat = 512
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        rep.size = NSSize(width: S, height: S)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        ctx.imageInterpolation = .high

        base.draw(in: NSRect(x: 0, y: 0, width: S, height: S), from: .zero, operation: .sourceOver, fraction: 1)

        // A small circle in the bottom-right corner with a white lock inside
        let d = S * 0.34
        let r = NSRect(x: S - d - S * 0.03, y: S * 0.05, width: d, height: d)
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
        NSGraphicsContext.restoreGraphicsState()

        let img = NSImage(size: NSSize(width: S, height: S))
        img.addRepresentation(rep)
        return img
    }
}

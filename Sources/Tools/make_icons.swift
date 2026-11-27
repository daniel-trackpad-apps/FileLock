import AppKit

// Creates AppIcon.iconset and LockedDoc.iconset in the folder given as an argument
// and, if a second argument is given, also saves an icon preview there (1024 PNG)
let out = CommandLine.arguments[1]
let previewPath = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : nil

// Soft mint – a friendly, non-threatening color
let mintTop = NSColor(srgbRed: 0.42, green: 0.88, blue: 0.72, alpha: 1)
let mintBottom = NSColor(srgbRed: 0.10, green: 0.62, blue: 0.52, alpha: 1)
let mintDeep = NSColor(srgbRed: 0.08, green: 0.52, blue: 0.44, alpha: 1)

func symbol(_ name: String, size: CGFloat, color: NSColor, weight: NSFont.Weight = .medium) -> NSImage? {
    let cfg = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
    guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) else { return nil }
    return NSImage(size: img.size, flipped: false) { r in
        img.draw(in: r)
        color.set()
        r.fill(using: .sourceAtop)
        return true
    }
}

/// A rounded lock: rounded body, thick shackle with round caps, and a fingerprint instead of a keyhole
func drawLock(cx: CGFloat, bottom: CGFloat, unit u: CGFloat,
              body: NSColor, shackle: NSColor, glyph: NSColor, shadow: Bool) {
    let bodyW = 0.42 * u, bodyH = 0.33 * u
    let bodyRect = NSRect(x: cx - bodyW / 2, y: bottom, width: bodyW, height: bodyH)
    let shR = 0.12 * u, shW = 0.068 * u
    let shBase = bodyRect.maxY - shW * 0.2
    let shTop = shBase + 0.10 * u

    NSGraphicsContext.saveGraphicsState()
    if shadow {
        let sh = NSShadow()
        sh.shadowColor = NSColor(white: 0, alpha: 0.22)
        sh.shadowOffset = NSSize(width: 0, height: -0.012 * u)
        sh.shadowBlurRadius = 0.035 * u
        sh.set()
    }
    // Shackle
    let arc = NSBezierPath()
    arc.move(to: NSPoint(x: cx - shR, y: shBase))
    arc.line(to: NSPoint(x: cx - shR, y: shTop))
    arc.appendArc(withCenter: NSPoint(x: cx, y: shTop), radius: shR, startAngle: 180, endAngle: 0, clockwise: true)
    arc.line(to: NSPoint(x: cx + shR, y: shBase))
    arc.lineWidth = shW
    arc.lineCapStyle = .round
    arc.lineJoinStyle = .round
    shackle.setStroke()
    arc.stroke()
    // Body
    let bp = NSBezierPath(roundedRect: bodyRect, xRadius: 0.085 * u, yRadius: 0.085 * u)
    body.setFill()
    bp.fill()
    NSGraphicsContext.restoreGraphicsState()

    // Fingerprint
    if let fp = symbol("touchid", size: 0.19 * u, color: glyph, weight: .medium) {
        let r = NSRect(x: cx - fp.size.width / 2, y: bodyRect.midY - fp.size.height / 2,
                       width: fp.size.width, height: fp.size.height)
        fp.draw(in: r)
    }
}

func render(_ px: Int, doc: Bool) -> NSBitmapImageRep {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high

    if doc {
        let page = NSRect(x: s * 0.17, y: s * 0.05, width: s * 0.66, height: s * 0.90)
        let p = NSBezierPath(roundedRect: page, xRadius: s * 0.06, yRadius: s * 0.06)
        NSColor.white.setFill(); p.fill()
        NSColor(white: 0.78, alpha: 1).setStroke(); p.lineWidth = max(1, s * 0.012); p.stroke()
        drawLock(cx: s / 2, bottom: s * 0.30, unit: s * 0.95,
                 body: mintBottom, shackle: mintBottom, glyph: .white, shadow: false)
    } else {
        // Tile following the macOS icon grid (824 of 1024)
        let tile = NSRect(x: s * 0.0977, y: s * 0.0977, width: s * 0.8047, height: s * 0.8047)
        let radius = s * 0.18
        let path = NSBezierPath(roundedRect: tile, xRadius: radius, yRadius: radius)

        NSGraphicsContext.saveGraphicsState()
        let drop = NSShadow()
        drop.shadowColor = NSColor(white: 0, alpha: 0.25)
        drop.shadowOffset = NSSize(width: 0, height: -s * 0.008)
        drop.shadowBlurRadius = s * 0.02
        drop.set()
        mintBottom.setFill(); path.fill()
        NSGraphicsContext.restoreGraphicsState()

        NSGradient(starting: mintTop, ending: mintBottom)?.draw(in: path, angle: -90)
        // Subtle gloss at the top
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        let gloss = NSBezierPath(ovalIn: NSRect(x: tile.minX - s * 0.2, y: tile.midY + s * 0.05,
                                                 width: tile.width + s * 0.4, height: tile.height * 0.9))
        NSColor(white: 1, alpha: 0.10).setFill()
        gloss.fill()
        NSGraphicsContext.restoreGraphicsState()

        drawLock(cx: s / 2, bottom: s * 0.25, unit: s,
                 body: .white, shackle: NSColor(white: 1, alpha: 0.96), glyph: mintDeep, shadow: true)
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func png(_ rep: NSBitmapImageRep) -> Data { rep.representation(using: .png, properties: [:])! }

for (name, doc) in [("AppIcon", false), ("LockedDoc", true)] {
    let dir = "\(out)/\(name).iconset"
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    for base in [16, 32, 128, 256, 512] {
        try! png(render(base, doc: doc)).write(to: URL(fileURLWithPath: "\(dir)/icon_\(base)x\(base).png"))
        try! png(render(base * 2, doc: doc)).write(to: URL(fileURLWithPath: "\(dir)/icon_\(base)x\(base)@2x.png"))
    }
}
if let p = previewPath {
    try! png(render(1024, doc: false)).write(to: URL(fileURLWithPath: p))
}
print("icons ok")

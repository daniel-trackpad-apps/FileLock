import AppKit

// Background for the DMG drag window: 660×400 points (Retina resolution)
let out = CommandLine.arguments[1]
let W: CGFloat = 660, H: CGFloat = 400
let scale: CGFloat = 2
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W * scale), pixelsHigh: Int(H * scale),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = NSSize(width: W, height: H)

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let all = NSRect(x: 0, y: 0, width: W, height: H)

let top = NSColor(srgbRed: 0.93, green: 0.99, blue: 0.96, alpha: 1)
let bottom = NSColor(srgbRed: 0.84, green: 0.95, blue: 0.91, alpha: 1)
NSGradient(starting: top, ending: bottom)?.draw(in: all, angle: -90)

let mint = NSColor(srgbRed: 0.10, green: 0.62, blue: 0.52, alpha: 1)

// Arrow from left to right: from the app (left) to Applications (right)
let y: CGFloat = H - 190
let arrow = NSBezierPath()
arrow.move(to: NSPoint(x: 265, y: y))
arrow.line(to: NSPoint(x: 392, y: y))
arrow.lineWidth = 6
arrow.lineCapStyle = .round
mint.withAlphaComponent(0.55).setStroke()
arrow.stroke()
let head = NSBezierPath()
head.move(to: NSPoint(x: 376, y: y + 16))
head.line(to: NSPoint(x: 398, y: y))
head.line(to: NSPoint(x: 376, y: y - 16))
head.lineWidth = 6
head.lineCapStyle = .round
head.lineJoinStyle = .round
head.stroke()

// Title and hint
let para = NSMutableParagraphStyle()
para.alignment = .center
para.baseWritingDirection = .leftToRight
func text(_ s: String, size: CGFloat, weight: NSFont.Weight, color: NSColor, yPos: CGFloat) {
    let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: size, weight: weight),
        .foregroundColor: color,
        .paragraphStyle: para,
    ]
    NSAttributedString(string: s, attributes: attrs).draw(in: NSRect(x: 20, y: yPos, width: W - 40, height: size * 1.6))
}
text("Drag “File Lock” to the Applications folder", size: 19, weight: .semibold,
     color: NSColor(white: 0.18, alpha: 1), yPos: 72)
text("Then open it once from Applications", size: 14, weight: .regular,
     color: NSColor(white: 0.40, alpha: 1), yPos: 46)

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("dmg background ok")

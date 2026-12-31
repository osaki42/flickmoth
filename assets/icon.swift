// Draws the logo, a moth whose wings are play buttons: the app icon, and logo.png for the sidebar.
// Usage: swift icon.swift out.iconset
import AppKit
let out = CommandLine.arguments[1]
let amber = NSColor(srgbRed: 1, green: 0.77, blue: 0.33, alpha: 1)

/// One side's rounded triangle; `side` is 1 for the right wing, -1 for the left.
func wing(_ side: CGFloat, _ pts: [(CGFloat, CGFloat)], round: CGFloat) {
    let p = NSBezierPath()
    for (i, q) in pts.enumerated() { let at = NSPoint(x: 512 + side * q.0, y: q.1); if i == 0 { p.move(to: at) } else { p.line(to: at) } }
    p.close(); p.lineWidth = round; p.lineJoinStyle = .round; p.fill(); p.stroke()
}
func moth() {
    amber.setFill(); amber.setStroke()
    for side in [CGFloat(1), -1] {
        wing(side, [(66, 446), (66, 682), (286, 622)], round: 60)
        wing(side, [(62, 372), (176, 392), (62, 292)], round: 48)
        let feeler = NSBezierPath(); feeler.move(to: NSPoint(x: 512 + side * 12, y: 690))
        feeler.curve(to: NSPoint(x: 512 + side * 96, y: 800), controlPoint1: NSPoint(x: 512 + side * 20, y: 750), controlPoint2: NSPoint(x: 512 + side * 50, y: 790))
        feeler.lineWidth = 26; feeler.lineCapStyle = .round; feeler.stroke()
    }
    NSBezierPath(roundedRect: NSRect(x: 488, y: 262, width: 48, height: 440), xRadius: 24, yRadius: 24).fill()
}
func save(_ name: String, _ n: Int, _ draw: (CGContext) -> Void) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    draw(NSGraphicsContext.current!.cgContext)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: name))
}
for (pt, scale) in [(16,1),(16,2),(32,1),(32,2),(128,1),(128,2),(256,1),(256,2),(512,1),(512,2)] {
    save("\(out)/icon_\(pt)x\(pt)\(scale == 2 ? "@2x" : "").png", pt * scale) { c in
        c.scaleBy(x: CGFloat(pt * scale) / 1024, y: CGFloat(pt * scale) / 1024)
        let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
        NSGradient(starting: NSColor(srgbRed: 0.25, green: 0.26, blue: 0.30, alpha: 1), ending: NSColor(srgbRed: 0.09, green: 0.09, blue: 0.11, alpha: 1))!.draw(in: tile, angle: -90)
        moth()
    }
}
// The moth alone, see-through around it, cropped close.
save("\(out)/../logo.png", 96) { c in
    c.scaleBy(x: 96 / 620, y: 96 / 620); c.translateBy(x: -202, y: -236); moth()
}

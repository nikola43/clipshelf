// Draws Resources/AppIcon.icns: run `swift scripts/make-icon.swift` from the repo root.
import AppKit

func draw(_ size: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = size / 1024
    // macOS icon grid: 824pt body centred in 1024, corner radius ~185.
    let body = NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    let shape = NSBezierPath(roundedRect: body, xRadius: 185 * s, yRadius: 185 * s)
    NSGraphicsContext.current?.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
    shadow.shadowBlurRadius = 24 * s
    shadow.shadowOffset = NSSize(width: 0, height: -10 * s)
    shadow.set()
    NSGradient(colors: [NSColor(red: 0.47, green: 0.33, blue: 0.95, alpha: 1),
                        NSColor(red: 0.13, green: 0.62, blue: 0.70, alpha: 1)])!.draw(in: shape, angle: -55)
    NSGraphicsContext.current?.restoreGraphicsState()

    // Three cards fanned on a shelf.
    let card = NSSize(width: 250 * s, height: 330 * s)
    let tints = [NSColor(red: 1.0, green: 0.62, blue: 0.30, alpha: 1),
                 NSColor(red: 0.38, green: 0.85, blue: 0.80, alpha: 1),
                 NSColor(red: 1, green: 1, blue: 1, alpha: 1)]
    for (i, x) in [292.0, 512.0, 732.0].enumerated() {
        let angle = [-10.0, 0, 10][i]
        NSGraphicsContext.current?.saveGraphicsState()
        let t = NSAffineTransform()
        t.translateX(by: CGFloat(x) * s, yBy: 508 * s)
        t.rotate(byDegrees: CGFloat(angle))
        t.concat()
        let r = NSRect(x: -card.width / 2, y: -card.height / 2, width: card.width, height: card.height)
        let sh = NSShadow()
        sh.shadowColor = NSColor.black.withAlphaComponent(0.25)
        sh.shadowBlurRadius = 18 * s
        sh.shadowOffset = NSSize(width: 0, height: -8 * s)
        sh.set()
        NSColor.white.setFill()
        NSBezierPath(roundedRect: r, xRadius: 36 * s, yRadius: 36 * s).fill()
        NSShadow().set()
        // Coloured header band and text lines.
        let header = NSBezierPath(roundedRect: NSRect(x: r.minX, y: r.maxY - 80 * s, width: r.width, height: 80 * s),
                                  xRadius: 36 * s, yRadius: 36 * s)
        header.append(NSBezierPath(rect: NSRect(x: r.minX, y: r.maxY - 80 * s, width: r.width, height: 40 * s)))
        (i == 2 ? NSColor(red: 0.47, green: 0.33, blue: 0.95, alpha: 1) : tints[i]).setFill()
        header.fill()
        NSColor(white: 0.82, alpha: 1).setFill()
        for (j, w) in [0.72, 0.56, 0.66].enumerated() {
            NSBezierPath(roundedRect: NSRect(x: r.minX + 30 * s, y: r.maxY - 135 * s - CGFloat(j) * 48 * s,
                                             width: r.width * CGFloat(w), height: 22 * s),
                         xRadius: 11 * s, yRadius: 11 * s).fill()
        }
        NSGraphicsContext.current?.restoreGraphicsState()
    }
    // The shelf.
    NSColor.white.withAlphaComponent(0.92).setFill()
    NSBezierPath(roundedRect: NSRect(x: 170 * s, y: 300 * s, width: 684 * s, height: 46 * s),
                 xRadius: 23 * s, yRadius: 23 * s).fill()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let set = URL(fileURLWithPath: "build/AppIcon.iconset")
try? FileManager.default.removeItem(at: set)
try! FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        try! draw(CGFloat(base * scale)).representation(using: .png, properties: [:])!.write(to: set.appendingPathComponent(name))
    }
}
try! draw(1024).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "docs/icon.png"))

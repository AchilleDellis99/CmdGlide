// Uso: swift scripts/make-icon.swift Resources/AppIcon.icns
import AppKit

let set = FileManager.default.temporaryDirectory.appendingPathComponent("CmdGlide-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = base * scale, k = CGFloat(px) / 1024
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let t = NSAffineTransform(); t.scale(by: k); t.concat()
        NSColor(red: 0.36, green: 0.36, blue: 0.98, alpha: 1).setFill()
        NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186).fill()
        let z = NSBezierPath()
        z.move(to: NSPoint(x: 330, y: 680)); z.line(to: NSPoint(x: 694, y: 680))
        z.line(to: NSPoint(x: 330, y: 344)); z.line(to: NSPoint(x: 694, y: 344))
        z.lineWidth = 84; z.lineCapStyle = .round; z.lineJoinStyle = .round
        NSColor.white.setStroke(); z.stroke()
        let name = "icon_\(base)x\(base)\(scale == 2 ? "@2x" : "").png"
        try rep.representation(using: .png, properties: [:])!.write(to: set.appendingPathComponent(name))
    }
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set.path, "-o", CommandLine.arguments[1]]
try p.run(); p.waitUntilExit()
exit(p.terminationStatus)

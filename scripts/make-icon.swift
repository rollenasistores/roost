// Draws the app icon and writes Resources/Roost.icns. Run from the repository root: swift scripts/make-icon.swift
import AppKit

func draw(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(pixels) / 1024
    func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: x * s, y: y * s, width: w * s, height: h * s) }

    // The rounded square every Mac icon sits on.
    let plate = NSBezierPath(roundedRect: rect(100, 100, 824, 824), xRadius: 185 * s, yRadius: 185 * s)
    NSGradient(colors: [NSColor(srgbRed: 0.09, green: 0.09, blue: 0.15, alpha: 1), NSColor(srgbRed: 0.04, green: 0.04, blue: 0.08, alpha: 1)])!
        .draw(in: plate, angle: -90)

    // Four tiles in a dwindle spiral: one half, one quarter, two eighths. AppKit's y axis points up.
    let cyan = NSColor(srgbRed: 0.2, green: 0.8, blue: 1, alpha: 1)
    let green = NSColor(srgbRed: 0, green: 1, blue: 0.6, alpha: 1)
    let tiles: [(CGRect, Bool)] = [
        (rect(200, 200, 296, 624), true),
        (rect(528, 528, 296, 296), false),
        (rect(528, 200, 132, 296), false),
        (rect(692, 200, 132, 296), false),
    ]
    for (tile, active) in tiles {
        let path = NSBezierPath(roundedRect: tile, xRadius: 44 * s, yRadius: 44 * s)
        if active {
            NSGradient(colors: [cyan.withAlphaComponent(0.22), green.withAlphaComponent(0.22)])!.draw(in: path, angle: -45)
            let ring = NSBezierPath(roundedRect: tile.insetBy(dx: 11 * s, dy: 11 * s), xRadius: 34 * s, yRadius: 34 * s)
            // Stroke with a gradient by clipping to the stroked outline.
            let outline = ring.cgPath.copy(strokingWithWidth: 22 * s, lineCap: .round, lineJoin: .round, miterLimit: 10)
            let context = NSGraphicsContext.current!.cgContext
            context.saveGState()
            context.addPath(outline)
            context.clip()
            context.drawLinearGradient(CGGradient(colorsSpace: nil, colors: [cyan.cgColor, green.cgColor] as CFArray, locations: nil)!,
                                       start: CGPoint(x: tile.minX, y: tile.maxY), end: CGPoint(x: tile.maxX, y: tile.minY), options: [])
            context.restoreGState()
        } else {
            NSColor(white: 1, alpha: 0.16).setFill()
            path.fill()
        }
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let fm = FileManager.default
let iconset = fm.temporaryDirectory.appendingPathComponent("Roost.iconset")
try? fm.removeItem(at: iconset)
try fm.createDirectory(at: iconset, withIntermediateDirectories: true)
for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
    try draw(points * scale).write(to: iconset.appendingPathComponent(name))
}
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconset.path, "-o", "Resources/Roost.icns"]
try task.run()
task.waitUntilExit()
try draw(512).write(to: URL(fileURLWithPath: "docs/icon.png"))
print(task.terminationStatus == 0 ? "wrote Resources/Roost.icns and docs/icon.png" : "iconutil failed")

// Draws AppIcon.icns: swift Resources/make-icon.swift
import AppKit

func draw(_ size: CGFloat) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let scale = NSAffineTransform()
    scale.scale(by: size / 1024)
    scale.concat()

    // Everything below is drawn on a 412-point tile, y up.
    let tile = NSAffineTransform()
    tile.translateX(by: 100, yBy: 100)
    tile.scale(by: 2)
    tile.concat()

    let back = NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: 412, height: 412), xRadius: 93, yRadius: 93)
    NSGradient(starting: NSColor(srgbRed: 0.2, green: 0.23, blue: 0.3, alpha: 1), ending: NSColor(srgbRed: 0.07, green: 0.08, blue: 0.12, alpha: 1))!
        .draw(in: back, angle: -90)

    // A bright sun behind a lowered eyelid.
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(rect: NSRect(x: 0, y: 0, width: 412, height: 206)).addClip()
    NSGradient(starting: NSColor(srgbRed: 1, green: 0.93, blue: 0.7, alpha: 1), ending: NSColor(srgbRed: 1, green: 0.72, blue: 0.3, alpha: 1))!
        .draw(in: NSBezierPath(ovalIn: NSRect(x: 126, y: 126, width: 160, height: 160)), angle: -90)
    NSGraphicsContext.restoreGraphicsState()
    NSColor.white.setStroke()
    let lid = NSBezierPath()
    lid.move(to: NSPoint(x: 76, y: 206))
    lid.line(to: NSPoint(x: 336, y: 206))
    let lashes = NSBezierPath()
    for degrees in [215.0, 242.5, 270, 297.5, 325] {
        let a = degrees * .pi / 180
        lashes.move(to: NSPoint(x: 206 + 108 * cos(a), y: 206 + 108 * sin(a)))
        lashes.line(to: NSPoint(x: 206 + 138 * cos(a), y: 206 + 138 * sin(a)))
    }
    for path in [lid, lashes] {
        path.lineWidth = 22
        path.lineCapStyle = .round
        path.stroke()
    }
    return rep.representation(using: .png, properties: [:])!
}
let here = URL(filePath: #filePath).deletingLastPathComponent()
let set = FileManager.default.temporaryDirectory.appending(path: "AppIcon.iconset")
try? FileManager.default.removeItem(at: set)
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    try draw(CGFloat(points)).write(to: set.appending(path: "icon_\(points)x\(points).png"))
    try draw(CGFloat(points * 2)).write(to: set.appending(path: "icon_\(points)x\(points)@2x.png"))
}
let tool = try Process.run(URL(filePath: "/usr/bin/iconutil"), arguments: ["-c", "icns", set.path, "-o", here.appending(path: "AppIcon.icns").path])
tool.waitUntilExit()
exit(tool.terminationStatus)

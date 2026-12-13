// Rebuilds AppIcon.icns from venetian-mask.svg. Run: swift assets/make-icon.swift
import AppKit

let assets = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let svg = try String(contentsOf: assets.appending(path: "venetian-mask.svg"), encoding: .utf8)
let glyph = NSImage(data: Data(svg.replacingOccurrences(of: "currentColor", with: "#ffffff").utf8))!

let iconset = FileManager.default.temporaryDirectory.appending(path: "AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = points * scale
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let unit = CGFloat(pixels) / 1024  // Apple's 1024 px icon grid
        let tile = NSRect(x: 100 * unit, y: 100 * unit, width: 824 * unit, height: 824 * unit)
        NSGradient(starting: NSColor(red: 0.16, green: 0.22, blue: 0.55, alpha: 1),
                   ending: NSColor(red: 0.30, green: 0.45, blue: 0.90, alpha: 1))!
            .draw(in: NSBezierPath(roundedRect: tile, xRadius: 185 * unit, yRadius: 185 * unit), angle: 90)
        glyph.draw(in: NSRect(x: 212 * unit, y: 212 * unit, width: 600 * unit, height: 600 * unit))
        NSGraphicsContext.current?.flushGraphics()
        let suffix = scale == 2 ? "@2x" : ""
        try bitmap.representation(using: .png, properties: [:])!
            .write(to: iconset.appending(path: "icon_\(points)x\(points)\(suffix).png"))
    }
}

let iconutil = try Process.run(
    URL(fileURLWithPath: "/usr/bin/iconutil"),
    arguments: ["-c", "icns", iconset.path, "-o", assets.appending(path: "AppIcon.icns").path])
iconutil.waitUntilExit()
exit(iconutil.terminationStatus)

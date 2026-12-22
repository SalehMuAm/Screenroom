#!/usr/bin/env swift
import AppKit
import Foundation

// Render every icon size directly so small Dock/Finder icons remain crisp.
let outputDirectory = CommandLine.arguments.dropFirst().first ?? ".build/assets/Screenroom.iconset"
let destination = URL(fileURLWithPath: outputDirectory, isDirectory: true)
try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)

func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> NSColor {
    NSColor(srgbRed: red / 255, green: green / 255, blue: blue / 255, alpha: 1)
}

func renderIcon(pixels: Int) throws -> Data {
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixels,
        pixelsHigh: pixels,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ), let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
        throw NSError(domain: "ScreenroomIcon", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not create the icon canvas."])
    }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    defer { NSGraphicsContext.restoreGraphicsState() }
    context.imageInterpolation = .high
    context.shouldAntialias = true
    context.cgContext.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)

    let tile = NSBezierPath(roundedRect: NSRect(x: 64, y: 64, width: 896, height: 896), xRadius: 202, yRadius: 202)
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.20)
    shadow.shadowBlurRadius = 30
    shadow.shadowOffset = NSSize(width: 0, height: -12)
    NSGraphicsContext.saveGraphicsState()
    shadow.set()
    color(74, 20, 27).setFill()
    tile.fill()
    NSGraphicsContext.restoreGraphicsState()
    tile.setClip()
    NSGradient(starting: color(96, 26, 35), ending: color(42, 9, 14))!.draw(in: tile, angle: -90)

    // Light from the screen falls across the floor of a dark room.
    let floor = NSBezierPath()
    floor.move(to: NSPoint(x: 212, y: 372))
    floor.line(to: NSPoint(x: 812, y: 372))
    floor.line(to: NSPoint(x: 980, y: 64))
    floor.line(to: NSPoint(x: 44, y: 64))
    floor.close()
    color(142, 74, 44).setFill()
    floor.fill()
    color(255, 196, 92).setFill()
    NSBezierPath(roundedRect: NSRect(x: 192, y: 420, width: 640, height: 400), xRadius: 22, yRadius: 22).fill()

    // One armchair: the room is yours.
    color(42, 9, 14).setFill()
    for (seat, radius) in [(NSRect(x: 382, y: 0, width: 260, height: 300), 70),
                           (NSRect(x: 326, y: 0, width: 70, height: 190), 35),
                           (NSRect(x: 628, y: 0, width: 70, height: 190), 35)] as [(NSRect, CGFloat)] {
        NSBezierPath(roundedRect: seat, xRadius: radius, yRadius: radius).fill()
    }

    guard let png = bitmap.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "ScreenroomIcon", code: 2, userInfo: [NSLocalizedDescriptionKey: "Could not encode the icon as PNG."])
    }
    return png
}

let iconTypes = [
    "16x1": "icp4", "16x2": "ic11",
    "32x1": "icp5", "32x2": "ic12",
    "128x1": "ic07", "128x2": "ic13",
    "256x1": "ic08", "256x2": "ic14",
    "512x1": "ic09", "512x2": "ic10"
]
func bigEndianBytes(_ number: UInt32) -> Data {
    var value = number.bigEndian
    return withUnsafeBytes(of: &value) { Data($0) }
}

var chunks = Data()
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let suffix = scale == 2 ? "@2x" : ""
        let filename = "icon_\(points)x\(points)\(suffix).png"
        let png = try renderIcon(pixels: points * scale)
        try png.write(to: destination.appendingPathComponent(filename))
        // Modern ICNS stores PNG representations in typed, big-endian chunks.
        chunks.append(Data(iconTypes["\(points)x\(scale)"]!.utf8))
        chunks.append(bigEndianBytes(UInt32(png.count + 8)))
        chunks.append(png)
    }
}
let iconPath = CommandLine.arguments.dropFirst(2).first
    ?? destination.deletingLastPathComponent().appendingPathComponent("Screenroom.icns").path
var iconData = Data("icns".utf8)
iconData.append(bigEndianBytes(UInt32(chunks.count + 8)))
iconData.append(chunks)
try iconData.write(to: URL(fileURLWithPath: iconPath))
guard let image = NSImage(contentsOfFile: iconPath), !image.representations.isEmpty else {
    throw NSError(domain: "ScreenroomIcon", code: 3, userInfo: [NSLocalizedDescriptionKey: "The generated icon failed validation."])
}
print("Generated icon: \(iconPath)")

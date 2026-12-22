import AppKit
import XCTest
@testable import Screenroom

enum TestImages {
    static func image(width: Int, height: Int, space: CFString = CGColorSpace.sRGB, draw: (CGContext) -> Void) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                            space: CGColorSpace(name: space)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        draw(context)
        return try XCTUnwrap(context.makeImage())
    }

    /// Fine black and white columns: any detail that survives shows up as high contrast.
    static func stripes(width: Int = 200, height: Int = 120) throws -> CGImage {
        try image(width: width, height: height) { context in
            context.setFillColor(NSColor.black.cgColor)
            for x in stride(from: 0, to: width, by: 4) { context.fill(CGRect(x: x, y: 0, width: 2, height: height)) }
        }
    }

    /// Brightness at a point with a bottom-left origin.
    static func brightness(_ image: CGImage, x: Int, y: Int) throws -> CGFloat {
        let color = NSBitmapImageRep(cgImage: image).colorAt(x: x, y: image.height - 1 - y)?.usingColorSpace(.deviceRGB)
        return try XCTUnwrap(color).brightnessComponent
    }

    static func contrast(_ image: CGImage, in area: CGRect) throws -> CGFloat {
        let bitmap = NSBitmapImageRep(cgImage: image)
        var low: CGFloat = 1, high: CGFloat = 0
        for x in Int(area.minX)..<Int(area.maxX) {
            for y in Int(area.minY)..<Int(area.maxY) {
                let value = try XCTUnwrap(bitmap.colorAt(x: x, y: image.height - 1 - y)?.usingColorSpace(.deviceRGB)).brightnessComponent
                low = min(low, value); high = max(high, value)
            }
        }
        return high - low
    }

    static func decode(_ data: Data) throws -> CGImage {
        try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
    }
}

extension XCTestCase {
    func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ScreenroomTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func temporaryDefaults() -> UserDefaults {
        let name = "ScreenroomTests-\(UUID().uuidString)"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: name) }
        return UserDefaults(suiteName: name)!
    }
}

import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

enum AnnotationTool: String, CaseIterable, Identifiable, Codable {
    case select, pen, highlight, arrow, line, rectangle, ellipse, text, step, redact, crop

    var id: String { rawValue }
    var title: String {
        switch self {
        case .select: return String(localized: "Select")
        case .pen: return String(localized: "Pen")
        case .highlight: return String(localized: "Highlighter")
        case .arrow: return String(localized: "Arrow")
        case .line: return String(localized: "Line")
        case .rectangle: return String(localized: "Rectangle")
        case .ellipse: return String(localized: "Ellipse")
        case .text: return String(localized: "Text")
        case .step: return String(localized: "Numbered step")
        case .redact: return String(localized: "Redact")
        case .crop: return String(localized: "Crop")
        }
    }
    var symbol: String {
        switch self {
        case .select: return "cursorarrow"
        case .pen: return "pencil.tip"
        case .highlight: return "highlighter"
        case .arrow: return "arrow.up.right"
        case .line: return "line.diagonal"
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .text: return "textformat"
        case .step: return "1.circle"
        case .redact: return "eye.slash"
        case .crop: return "crop"
        }
    }
    /// The letter that picks this tool while the canvas has focus.
    var key: Character {
        switch self {
        case .select: return "v"
        case .pen: return "p"
        case .highlight: return "h"
        case .arrow: return "a"
        case .line: return "l"
        case .rectangle: return "r"
        case .ellipse: return "o"
        case .text: return "t"
        case .step: return "n"
        case .redact: return "b"
        case .crop: return "c"
        }
    }
    /// Shapes defined by two corners or two ends, which can be resized.
    var isTwoPoint: Bool { [.arrow, .line, .rectangle, .ellipse, .redact].contains(self) }
    var usesColor: Bool { self != .crop }

    var instruction: String {
        switch self {
        case .select: return String(localized: "Click an annotation to move, resize, or restyle it. Double-click text to edit it.")
        case .pen: return String(localized: "Drag to draw.")
        case .highlight: return String(localized: "Drag over anything you want to stand out.")
        case .arrow: return String(localized: "Drag toward the point you want to highlight.")
        case .line: return String(localized: "Drag to draw a line. Hold Shift to snap its angle.")
        case .rectangle: return String(localized: "Drag to draw a rectangle. Hold Shift for a square.")
        case .ellipse: return String(localized: "Drag to draw an ellipse. Hold Shift for a circle.")
        case .text: return String(localized: "Type your text, then click the image to place it.")
        case .step: return String(localized: "Click to place the next number.")
        case .redact: return String(localized: "Drag over private details. Use Solid for passwords and account numbers.")
        case .crop: return String(localized: "Drag to choose what to keep. You can change it again at any time.")
        }
    }
}

struct AnnotationColor: Equatable, Identifiable, Codable {
    let name: String
    let red: CGFloat
    let green: CGFloat
    let blue: CGFloat

    var id: String { name }
    var nsColor: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: 1) }
    var swiftUIColor: Color { Color(nsColor: nsColor) }
    var localizedName: String {
        switch name {
        case "Coral": return String(localized: "Coral")
        case "Amber": return String(localized: "Amber")
        case "Green": return String(localized: "Green")
        case "Blue": return String(localized: "Blue")
        case "Violet": return String(localized: "Violet")
        case "White": return String(localized: "White")
        case "Charcoal": return String(localized: "Charcoal")
        default: return name
        }
    }
    /// Reads clearly when drawn on top of this color.
    var contrasting: NSColor {
        0.299 * red + 0.587 * green + 0.114 * blue > 0.62 ? NSColor(white: 0.1, alpha: 1) : .white
    }

    static let palette: [AnnotationColor] = [
        .init(name: "Coral", red: 0.96, green: 0.28, blue: 0.25),
        .init(name: "Amber", red: 1, green: 0.69, blue: 0.13),
        .init(name: "Green", red: 0.17, green: 0.75, blue: 0.46),
        .init(name: "Blue", red: 0.18, green: 0.52, blue: 0.98),
        .init(name: "Violet", red: 0.67, green: 0.39, blue: 0.94),
        .init(name: "White", red: 1, green: 1, blue: 1),
        .init(name: "Charcoal", red: 0.10, green: 0.11, blue: 0.13)
    ]
}

struct ScreenshotAnnotation: Identifiable, Equatable, Codable {
    var id = UUID()
    let tool: AnnotationTool
    var points: [CGPoint]
    var color: AnnotationColor
    var strokeWidth: CGFloat
    var text = ""
    var fontSize: CGFloat = 52
    /// Set only for text too wide for its image, which wraps instead of being cut off.
    var wrapWidth: CGFloat?
    /// Redactions either pixelate what is underneath or cover it with a flat color.
    var solid = false

    /// Highlighter strokes are wide so one pass covers a line of text.
    var drawnWidth: CGFloat { tool == .highlight ? strokeWidth * 4 : strokeWidth }
    var stepRadius: CGFloat { 14 + strokeWidth * 2 }

    var bounds: CGRect {
        if tool == .text, let point = points.first {
            return CGRect(origin: point, size: textSize)
        }
        guard let first = points.first else { return .zero }
        if tool == .step { return CGRect(origin: first, size: .zero).insetBy(dx: -stepRadius, dy: -stepRadius) }
        return points.dropFirst().reduce(CGRect(origin: first, size: .zero)) { bounds, point in
            CGRect(x: min(bounds.minX, point.x), y: min(bounds.minY, point.y),
                   width: max(bounds.maxX, point.x) - min(bounds.minX, point.x),
                   height: max(bounds.maxY, point.y) - min(bounds.minY, point.y))
        }
    }

    var attributedText: NSAttributedString {
        NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: color.nsColor
        ])
    }

    private var textSize: CGSize {
        guard let wrapWidth else { return attributedText.size() }
        let size = attributedText.boundingRect(with: CGSize(width: wrapWidth, height: .greatestFiniteMagnitude),
                                               options: .usesLineFragmentOrigin).size
        return CGSize(width: min(ceil(size.width), wrapWidth), height: ceil(size.height))
    }

    func drawText() {
        guard let point = points.first else { return }
        if let wrapWidth {
            // Lay out at the measured width so lines break exactly where bounds expects.
            attributedText.draw(with: CGRect(x: point.x, y: point.y, width: wrapWidth, height: textSize.height),
                                options: .usesLineFragmentOrigin)
        } else {
            attributedText.draw(at: point)
        }
    }

    /// Places text fully inside the image: shifted from the edges, then wrapped, then
    /// reduced in size only when a word or the wrapped lines still do not fit.
    static func text(_ text: String, at point: CGPoint, color: AnnotationColor, strokeWidth: CGFloat,
                     fontSize: CGFloat, inside imageSize: CGSize) -> ScreenshotAnnotation {
        var annotation = ScreenshotAnnotation(tool: .text, points: [point], color: color,
                                              strokeWidth: strokeWidth, text: text, fontSize: fontSize)
        if annotation.textSize.width > imageSize.width || annotation.textSize.height > imageSize.height {
            annotation.wrapWidth = imageSize.width
            let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
            while annotation.fontSize > 6 {
                let attributes = [NSAttributedString.Key.font: NSFont.systemFont(ofSize: annotation.fontSize, weight: .semibold)]
                let longestWord = words.map { ($0 as NSString).size(withAttributes: attributes).width }.max() ?? 0
                if longestWord <= imageSize.width && annotation.textSize.height <= imageSize.height { break }
                annotation.fontSize = max(6, annotation.fontSize * 0.9)
            }
        }
        let size = annotation.textSize
        annotation.points = [CGPoint(x: min(point.x, max(0, imageSize.width - size.width)),
                                     y: min(point.y, max(0, imageSize.height - size.height)))]
        return annotation
    }

    var path: CGPath {
        let path = CGMutablePath()
        guard let start = points.first else { return path }
        let end = points.last ?? start
        switch tool {
        case .rectangle, .redact:
            path.addRect(bounds)
        case .ellipse, .step:
            path.addEllipse(in: bounds)
        case .arrow:
            path.move(to: start)
            path.addLine(to: end)
            let angle = atan2(end.y - start.y, end.x - start.x)
            let length = min(max(strokeWidth * 4.5, 18), hypot(end.x - start.x, end.y - start.y) * 0.55)
            for offset in [-CGFloat.pi / 6, CGFloat.pi / 6] {
                path.move(to: end)
                path.addLine(to: CGPoint(x: end.x - length * cos(angle + offset),
                                        y: end.y - length * sin(angle + offset)))
            }
        case .pen, .highlight, .line:
            path.move(to: start)
            for point in points.dropFirst() { path.addLine(to: point) }
            // Give a click with the pen a visible round dot.
            if points.count == 1 { path.addLine(to: CGPoint(x: start.x + 0.01, y: start.y)) }
        case .select, .text, .crop:
            break
        }
        return path
    }

    func contains(_ point: CGPoint, tolerance: CGFloat, includingInterior: Bool = true) -> Bool {
        if tool == .step { return hypot(point.x - bounds.midX, point.y - bounds.midY) <= stepRadius + tolerance }
        // Both cover their whole area, so there is no empty middle to click through.
        if tool == .text || tool == .redact { return bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point) }
        if includingInterior, tool == .rectangle || tool == .ellipse, path.contains(point) { return true }
        return path.copy(strokingWithWidth: drawnWidth + tolerance * 2, lineCap: .round,
                         lineJoin: .round, miterLimit: 10).contains(point)
    }

    func translated(by delta: CGSize, inside imageSize: CGSize) -> ScreenshotAnnotation {
        let box = bounds
        let dx = min(max(delta.width, -box.minX), max(-box.minX, imageSize.width - box.maxX))
        let dy = min(max(delta.height, -box.minY), max(-box.minY, imageSize.height - box.maxY))
        var result = self
        result.points = points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
        return result
    }

    /// Points that resize the shape: both ends of a line, or the four corners of a box.
    var handles: [CGPoint] {
        guard tool.isTwoPoint, points.count == 2 else { return [] }
        return tool == .arrow || tool == .line ? points : AnnotationGeometry.corners(of: bounds)
    }

    func movingHandle(_ index: Int, to point: CGPoint) -> ScreenshotAnnotation {
        guard handles.indices.contains(index) else { return self }
        var result = self
        if tool == .arrow || tool == .line { result.points[index] = point }
        else { result.points = [handles[(index + 2) % 4], point] }
        return result
    }
}

enum AnnotationGeometry {
    /// Clockwise, so the opposite corner is always two steps away.
    static func corners(of rect: CGRect) -> [CGPoint] {
        [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.minX, y: rect.maxY),
         CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.minY)]
    }

    static func rect(from a: CGPoint, to b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    /// Whole pixels inside the image, or nil when the crop would change nothing.
    static func normalizedCrop(_ rect: CGRect, imageSize: CGSize) -> CGRect? {
        let full = CGRect(origin: .zero, size: imageSize)
        let crop = rect.integral.intersection(full)
        guard !crop.isNull, crop.width >= 8, crop.height >= 8, crop != full else { return nil }
        return crop
    }

    /// Prefers what is visibly under the pointer. The empty middle of a shape counts
    /// only when nothing else is there, so it cannot block annotations inside it.
    static func annotation(at point: CGPoint, in annotations: [ScreenshotAnnotation], tolerance: CGFloat) -> ScreenshotAnnotation? {
        annotations.last { $0.contains(point, tolerance: tolerance, includingInterior: false) }
            ?? annotations.last { $0.contains(point, tolerance: tolerance) }
    }

    static func fittedRect(imageSize: CGSize, in bounds: CGRect, inset: CGFloat = 28, maxScale: CGFloat = .infinity) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return .zero }
        let available = bounds.insetBy(dx: inset, dy: inset)
        let scale = max(0, min(available.width / imageSize.width, available.height / imageSize.height, maxScale))
        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                      width: size.width, height: size.height)
    }

    static func imagePoint(from point: CGPoint, imageRect: CGRect, imageSize: CGSize) -> CGPoint {
        guard imageRect.width > 0, imageRect.height > 0 else { return .zero }
        return CGPoint(x: min(max((point.x - imageRect.minX) / imageRect.width * imageSize.width, 0), imageSize.width),
                       y: min(max((point.y - imageRect.minY) / imageRect.height * imageSize.height, 0), imageSize.height))
    }

    static func constrainedEnd(start: CGPoint, end: CGPoint, tool: AnnotationTool) -> CGPoint {
        let dx = end.x - start.x
        let dy = end.y - start.y
        if tool == .rectangle || tool == .ellipse || tool == .redact {
            let side = min(abs(dx), abs(dy))
            return CGPoint(x: start.x + (dx < 0 ? -side : side), y: start.y + (dy < 0 ? -side : side))
        }
        let distance = hypot(dx, dy)
        let angle = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4)
        return CGPoint(x: start.x + cos(angle) * distance, y: start.y + sin(angle) * distance)
    }
}

enum AnnotationRenderer {
    /// `image` is the untouched screenshot, which redactions sample their blocks from.
    static func draw(_ annotations: [ScreenshotAnnotation], over image: CGImage, in context: CGContext) {
        context.saveGState()
        for annotation in annotations {
            context.setStrokeColor(annotation.color.nsColor.cgColor)
            context.setFillColor(annotation.color.nsColor.cgColor)
            context.setLineWidth(annotation.drawnWidth)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            switch annotation.tool {
            case .text:
                withTextContext(context) { annotation.drawText() }
            case .step:
                context.fillEllipse(in: annotation.bounds)
                let number = NSAttributedString(string: annotation.text, attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: annotation.stepRadius * (annotation.text.count > 1 ? 0.95 : 1.2), weight: .bold),
                    .foregroundColor: annotation.color.contrasting
                ])
                let size = number.size()
                withTextContext(context) {
                    number.draw(at: CGPoint(x: annotation.bounds.midX - size.width / 2, y: annotation.bounds.midY - size.height / 2))
                }
            case .redact:
                let area = annotation.bounds.integral
                if annotation.solid { context.fill(area) }
                else { pixelate(area, of: image, in: context) }
            case .highlight:
                context.saveGState()
                context.setAlpha(0.4)
                context.addPath(annotation.path)
                context.strokePath()
                context.restoreGState()
            default:
                context.addPath(annotation.path)
                context.strokePath()
            }
        }
        context.restoreGState()
    }

    private static func withTextContext(_ context: CGContext, draw: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        draw()
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Blocks are large relative to the area so only a few averaged colors survive.
    static func blockSize(for area: CGRect) -> CGFloat { max(16, (min(area.width, area.height) / 3).rounded()) }

    private static func pixelate(_ area: CGRect, of image: CGImage, in context: CGContext) {
        let area = area.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard !area.isEmpty else { return }
        // Cover first: the area must never stay readable because the effect failed.
        context.setFillColor(NSColor.darkGray.cgColor)
        context.fill(area)
        let block = blockSize(for: area)
        let columns = max(1, Int((area.width / block).rounded(.up)))
        let rows = max(1, Int((area.height / block).rounded(.up)))
        guard let blocks = averagedBlocks(of: image, in: area, size: block, columns: columns, rows: rows) else { return }
        context.saveGState()
        context.clip(to: area)
        context.interpolationQuality = .none
        // Edge blocks may extend past the area; the clip trims them.
        context.draw(blocks, in: CGRect(x: area.minX, y: area.minY, width: CGFloat(columns) * block, height: CGFloat(rows) * block))
        context.restoreGState()
    }

    /// One pixel per block, each the plain average of every pixel it covers. Scaling the
    /// image down with Core Graphics skips pixels, which lets some of the detail through.
    private static func averagedBlocks(of image: CGImage, in area: CGRect, size: CGFloat, columns: Int, rows: Int) -> CGImage? {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!, format = CGImageAlphaInfo.noneSkipLast.rawValue
        let width = Int(area.width), height = Int(area.height), size = Int(size)
        // CGImage crops from the top-left; annotations use a bottom-left origin.
        let crop = CGRect(x: area.minX, y: CGFloat(image.height) - area.maxY, width: area.width, height: area.height)
        guard let part = image.cropping(to: crop),
              let source = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: format),
              let output = CGContext(data: nil, width: columns, height: rows, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: format),
              let input = source.data?.assumingMemoryBound(to: UInt8.self),
              let result = output.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        // An opaque base stops transparent pixels from revealing the shapes around them.
        source.setFillColor(NSColor.gray.cgColor)
        source.fill(CGRect(x: 0, y: 0, width: width, height: height))
        source.draw(part, in: CGRect(x: 0, y: 0, width: width, height: height))
        for row in 0..<rows {
            // Bitmap rows run from the top, while blocks are laid out from the bottom.
            let bottom = height - row * size, lines = max(0, bottom - size)..<bottom
            for column in 0..<columns {
                let pixels = (column * size)..<min(width, (column + 1) * size)
                var red = 0, green = 0, blue = 0
                for y in lines {
                    var pixel = input + y * source.bytesPerRow + pixels.lowerBound * 4
                    for _ in pixels {
                        red += Int(pixel[0]); green += Int(pixel[1]); blue += Int(pixel[2])
                        pixel += 4
                    }
                }
                let count = max(1, lines.count * pixels.count)
                let target = result + (rows - 1 - row) * output.bytesPerRow + column * 4
                target[0] = UInt8(red / count); target[1] = UInt8(green / count); target[2] = UInt8(blue / count); target[3] = 255
            }
        }
        return output.makeImage()
    }

    static func renderedImage(_ image: CGImage, annotations: [ScreenshotAnnotation], crop: CGRect? = nil,
                              scale: CGFloat = 1) throws -> CGImage {
        let full = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let area = crop ?? full
        if annotations.isEmpty && area == full && scale == 1 { return image }
        let width = max(1, Int((area.width * scale).rounded())), height = max(1, Int((area.height * scale).rounded()))
        func context(in space: CGColorSpace) -> CGContext? {
            CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        }
        // Keep the screenshot's own colors; displays with a wide gamut capture more than sRGB holds.
        let native = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? context(in: $0) : nil }
        guard let context = native ?? context(in: CGColorSpace(name: CGColorSpace.sRGB)!) else {
            throw AnnotationEditorError.renderFailed
        }
        context.interpolationQuality = .high
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -area.minX, y: -area.minY)
        context.draw(image, in: full)
        draw(annotations, over: image, in: context)
        guard let output = context.makeImage() else { throw AnnotationEditorError.renderFailed }
        return output
    }
}

enum AnnotationImageLoader {
    static func uprightImage(from source: CGImageSource) -> CGImage? {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let orientation = (properties?[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        guard (2...8).contains(orientation) else { return CGImageSourceCreateImageAtIndex(source, 0, nil) }
        // ImageIO applies EXIF rotation and mirroring for JPEG, HEIC, and TIFF.
        // Always decode the full image, ignoring any embedded preview; omitting
        // a maximum pixel size preserves the source's full pixel resolution.
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

enum AnnotationEditorError: LocalizedError {
    case unreadableImage, renderFailed, clipboardFailed
    var errorDescription: String? {
        switch self {
        case .unreadableImage: return String(localized: "This image could not be opened. Try taking another screenshot.")
        case .renderFailed: return String(localized: "The edited image could not be created. Try again with a smaller image.")
        case .clipboardFailed: return String(localized: "The image could not be copied to the clipboard.")
        }
    }
}

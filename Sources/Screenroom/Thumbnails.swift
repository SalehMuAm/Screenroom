import AppKit
import AVFoundation
import ImageIO

/// Small previews and file facts, loaded off the main thread and kept in a bounded cache.
@MainActor
enum Thumbnails {
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 60
        return cache
    }()

    static func image(for item: CaptureItem, edits: EditStore, size: Int = 480) async -> NSImage? {
        let key = "\(size) \(item.id) \(stamp(item.url)) \(stamp(edits.recordURL(for: item.id)))" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let image = await make(item, edits: edits, size: size) else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }

    private static func stamp(_ url: URL) -> TimeInterval {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate ?? 0
    }

    private static func make(_ item: CaptureItem, edits: EditStore, size: Int) async -> NSImage? {
        let url = item.url
        if item.kind == .recording {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: CGFloat(size), height: CGFloat(size))
            guard let result = try? await generator.image(at: .zero) else { return nil }
            return NSImage(cgImage: result.image, size: .zero)
        }
        return await Task.detached(priority: .utility) {
            if edits.hasEdits(for: item) {
                return (try? edits.renderedImage(for: item, maxPixelSize: CGFloat(size))).map { NSImage(cgImage: $0.image, size: .zero) }
            }
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: size,
                    kCGImageSourceShouldCacheImmediately: true
                  ] as CFDictionary) else { return nil }
            return NSImage(cgImage: image, size: .zero)
        }.value
    }

    /// Length or pixel size, followed by the file size.
    static func details(for item: CaptureItem) async -> String? {
        guard let bytes = try? item.url.resourceValues(forKeys: [.fileSizeKey]).fileSize else { return nil }
        let size = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
        if item.kind == .recording {
            guard let duration = try? await AVURLAsset(url: item.url).load(.duration), duration.isNumeric else { return size }
            return "\(RecordingClock.format(duration.seconds)) · \(size)"
        }
        guard let source = CGImageSourceCreateWithURL(item.url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return size }
        return "\(pixelSizeText(width, height)) · \(size)"
    }
}

extension String {
    /// Keeps symbols and sizes in order inside right-to-left text.
    var leftToRight: String { "\u{2066}\(self)\u{2069}" }
}

func pixelSizeText(_ width: Int, _ height: Int) -> String {
    let style = IntegerFormatStyle<Int>.number.grouping(.never)
    return "\(width.formatted(style)) × \(height.formatted(style))".leftToRight
}

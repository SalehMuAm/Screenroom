import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Records how many pixels make up a point, so a Retina screenshot opens at the size
/// it had on screen instead of twice as large.
struct ImageResolution: Equatable {
    var dpi: CGFloat = 72

    init(scale: CGFloat) { dpi = 72 * max(1, scale) }

    init(source: CGImageSource) {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        if let value = (properties?[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue, value > 0 { dpi = value }
    }

    var properties: CFDictionary {
        [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary
    }

    func pngData(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, properties)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}

/// Changes made to a screenshot. They are kept apart from the image, which is never altered.
struct ImageEdits: Codable, Equatable {
    var annotations: [ScreenshotAnnotation] = []
    /// In image pixels with a bottom-left origin; nil keeps the whole image.
    var crop: CGRect?

    var isEmpty: Bool { annotations.isEmpty && crop == nil }
}

/// Saves edits beside the library index, one small file per screenshot.
struct EditStore {
    let directory: URL

    private struct Record: Codable {
        var edits: ImageEdits
        /// Edits belong to exact image contents. If another app changes the file,
        /// drawing them over the new picture would be wrong.
        var fingerprint: Fingerprint
    }

    private struct Fingerprint: Codable, Equatable {
        let size: Int
        let modified: Double

        init?(_ url: URL) {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let size = (attributes[.size] as? NSNumber)?.intValue,
                  let modified = attributes[.modificationDate] as? Date else { return nil }
            self.size = size
            self.modified = modified.timeIntervalSinceReferenceDate
        }

        static func == (a: Fingerprint, b: Fingerprint) -> Bool {
            a.size == b.size && abs(a.modified - b.modified) < 0.001
        }
    }

    func recordURL(for id: UUID) -> URL { directory.appendingPathComponent("\(id.uuidString).json") }
    /// Holds the untouched image after the user exports over the original file.
    func originalURL(for id: UUID) -> URL { directory.appendingPathComponent("\(id.uuidString).original") }

    func hasEdits(for item: CaptureItem) -> Bool {
        guard let edits = edits(for: item.id, imageURL: item.url) else { return false }
        return !edits.isEmpty || FileManager.default.fileExists(atPath: originalURL(for: item.id).path)
    }

    func edits(for id: UUID, imageURL: URL) -> ImageEdits? {
        guard let data = try? Data(contentsOf: recordURL(for: id)),
              let record = try? JSONDecoder().decode(Record.self, from: data),
              record.fingerprint == Fingerprint(imageURL) else { return nil }
        return record.edits
    }

    /// The image that edits apply to.
    func baseURL(for id: UUID, imageURL: URL) -> URL {
        let original = originalURL(for: id)
        let usesOriginal = edits(for: id, imageURL: imageURL) != nil && FileManager.default.fileExists(atPath: original.path)
        return usesOriginal ? original : imageURL
    }

    func save(_ edits: ImageEdits, for id: UUID, imageURL: URL) throws {
        let hasOriginal = FileManager.default.fileExists(atPath: originalURL(for: id).path)
        if edits.isEmpty && !hasOriginal {
            remove(id)
            return
        }
        guard let fingerprint = Fingerprint(imageURL) else { throw CocoaError(.fileNoSuchFile) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(Record(edits: edits, fingerprint: fingerprint)).write(to: recordURL(for: id), options: .atomic)
    }

    /// Call before exporting over the original, so its annotations stay removable.
    func preserveOriginal(for id: UUID, imageURL: URL) throws {
        guard baseURL(for: id, imageURL: imageURL) == imageURL else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let original = originalURL(for: id)
        try? FileManager.default.removeItem(at: original)
        try FileManager.default.copyItem(at: imageURL, to: original)
    }

    func remove(_ id: UUID) {
        try? FileManager.default.removeItem(at: recordURL(for: id))
        try? FileManager.default.removeItem(at: originalURL(for: id))
    }

    /// The screenshot as it looks in the editor. Redactions must be applied everywhere a
    /// capture leaves Screenroom, not only when it is exported from the editor.
    func renderedImage(for item: CaptureItem, maxPixelSize: CGFloat? = nil) throws -> (image: CGImage, resolution: ImageResolution) {
        guard let source = CGImageSourceCreateWithURL(baseURL(for: item.id, imageURL: item.url) as CFURL, nil),
              let image = AnnotationImageLoader.uprightImage(from: source) else { throw AnnotationEditorError.unreadableImage }
        let edits = edits(for: item.id, imageURL: item.url) ?? ImageEdits()
        let longest = max(edits.crop?.width ?? CGFloat(image.width), edits.crop?.height ?? CGFloat(image.height))
        let scale = maxPixelSize.map { min(1, $0 / max(longest, 1)) } ?? 1
        return (try AnnotationRenderer.renderedImage(image, annotations: edits.annotations, crop: edits.crop, scale: scale),
                ImageResolution(source: source))
    }

    func pngData(for item: CaptureItem) throws -> Data {
        let (image, resolution) = try renderedImage(for: item)
        guard let data = resolution.pngData(image) else { throw AnnotationEditorError.renderFailed }
        return data
    }

    /// A file that is safe to hand to another app: the original when nothing was edited,
    /// otherwise a temporary copy with the edits applied.
    func shareableURL(for item: CaptureItem) throws -> URL {
        guard item.kind == .screenshot, hasEdits(for: item) else { return item.url }
        let folder = Self.temporaryFolder.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("\(item.title) Edited.png")
        try pngData(for: item).write(to: url)
        return url
    }

    static let temporaryFolder = FileManager.default.temporaryDirectory.appendingPathComponent("Screenroom-shared")
    static func removeTemporaryFiles() { try? FileManager.default.removeItem(at: temporaryFolder) }
}

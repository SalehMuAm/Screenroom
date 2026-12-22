import AppKit
import XCTest
@testable import Screenroom

final class EditorFeatureTests: XCTestCase {
    private let red = AnnotationColor.palette[0], charcoal = AnnotationColor.palette[6]
    private let secret = CGRect(x: 40, y: 30, width: 96, height: 48)

    private func redaction(solid: Bool = false) -> ScreenshotAnnotation {
        ScreenshotAnnotation(tool: .redact, points: [secret.origin, CGPoint(x: secret.maxX, y: secret.maxY)],
                             color: charcoal, strokeWidth: 6, solid: solid)
    }

    func testRedactionRemovesDetailOnlyInsideItsArea() throws {
        let image = try TestImages.stripes()
        XCTAssertGreaterThan(try TestImages.contrast(image, in: secret), 0.95)
        for solid in [false, true] {
            let output = try AnnotationRenderer.renderedImage(image, annotations: [redaction(solid: solid)])
            XCTAssertLessThan(try TestImages.contrast(output, in: secret), 0.25, "solid: \(solid)")
            XCTAssertGreaterThan(try TestImages.contrast(output, in: CGRect(x: 0, y: 0, width: 39, height: 29)), 0.95)
        }
    }

    func testRedactionSamplesTheAreaItCovers() throws {
        // Dark lower half, light upper half: a flipped sample would swap them.
        let image = try TestImages.image(width: 200, height: 200) {
            $0.setFillColor(NSColor.black.cgColor); $0.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
        }
        let low = ScreenshotAnnotation(tool: .redact, points: [CGPoint(x: 20, y: 10), CGPoint(x: 100, y: 80)], color: red, strokeWidth: 6)
        let high = ScreenshotAnnotation(tool: .redact, points: [CGPoint(x: 20, y: 120), CGPoint(x: 100, y: 190)], color: red, strokeWidth: 6)
        let output = try AnnotationRenderer.renderedImage(image, annotations: [low, high])
        XCTAssertLessThan(try TestImages.brightness(output, x: 60, y: 45), 0.2)
        XCTAssertGreaterThan(try TestImages.brightness(output, x: 60, y: 155), 0.8)
    }

    func testRedactionHidesTransparentImages() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 200, height: 120, bitsPerComponent: 8, bytesPerRow: 0,
                                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(NSColor.black.cgColor)
        for x in stride(from: 0, to: 200, by: 4) { context.fill(CGRect(x: x, y: 0, width: 2, height: 120)) }
        let output = try AnnotationRenderer.renderedImage(XCTUnwrap(context.makeImage()), annotations: [redaction()])
        XCTAssertLessThan(try TestImages.contrast(output, in: secret), 0.25)
    }

    func testCropKeepsTheChosenPixelsAndAnnotationPositions() throws {
        let image = try TestImages.image(width: 200, height: 120) {
            $0.setFillColor(NSColor.black.cgColor); $0.fill(CGRect(x: 100, y: 60, width: 10, height: 10))
        }
        let output = try AnnotationRenderer.renderedImage(image, annotations: [], crop: CGRect(x: 90, y: 50, width: 60, height: 40))
        XCTAssertEqual([output.width, output.height], [60, 40])
        XCTAssertLessThan(try TestImages.brightness(output, x: 15, y: 15), 0.1)
        XCTAssertGreaterThan(try TestImages.brightness(output, x: 5, y: 5), 0.9)
    }

    func testCropIsLimitedToTheImageAndIgnoresNoChange() {
        let size = CGSize(width: 200, height: 120)
        XCTAssertEqual(AnnotationGeometry.normalizedCrop(CGRect(x: 150, y: 90, width: 100, height: 100), imageSize: size),
                       CGRect(x: 150, y: 90, width: 50, height: 30))
        XCTAssertNil(AnnotationGeometry.normalizedCrop(CGRect(origin: .zero, size: size), imageSize: size))
        XCTAssertNil(AnnotationGeometry.normalizedCrop(CGRect(x: 10, y: 10, width: 3, height: 50), imageSize: size))
    }

    func testExportKeepsWideGamutColorsAndRetinaSize() throws {
        let image = try TestImages.image(width: 80, height: 40, space: CGColorSpace.displayP3) { _ in }
        let output = try AnnotationRenderer.renderedImage(image, annotations: [redaction(solid: true)])
        XCTAssertEqual(output.colorSpace?.name, CGColorSpace.displayP3)
        let data = try XCTUnwrap(ImageResolution(scale: 2).pngData(output))
        XCTAssertEqual(NSImage(data: data)?.size, NSSize(width: 40, height: 20), "A 2x capture should open at its size on screen")
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        XCTAssertEqual(ImageResolution(source: source).dpi, 144, accuracy: 0.1)
    }

    func testResizingFromACornerKeepsTheOppositeCorner() {
        let box = ScreenshotAnnotation(tool: .rectangle, points: [CGPoint(x: 10, y: 20), CGPoint(x: 60, y: 80)], color: red, strokeWidth: 6)
        XCTAssertEqual(box.handles.count, 4)
        for (index, corner) in box.handles.enumerated() {
            let resized = box.movingHandle(index, to: CGPoint(x: 100, y: 100))
            XCTAssertTrue(resized.handles.contains(box.handles[(index + 2) % 4]), "corner \(corner)")
            XCTAssertEqual(resized.id, box.id)
        }
        let arrow = ScreenshotAnnotation(tool: .arrow, points: [.zero, CGPoint(x: 50, y: 0)], color: red, strokeWidth: 6)
        XCTAssertEqual(arrow.movingHandle(0, to: CGPoint(x: 5, y: 5)).points, [CGPoint(x: 5, y: 5), CGPoint(x: 50, y: 0)])
    }

    @MainActor
    private func savedItem(in root: URL) throws -> (CaptureLibrary, CaptureItem) {
        let library = CaptureLibrary(rootDirectory: root)
        let png = try XCTUnwrap(ImageResolution(scale: 2).pngData(TestImages.stripes()))
        return (library, try library.storeScreenshot(png))
    }

    @MainActor
    private func editor(_ library: CaptureLibrary, _ item: CaptureItem) -> AnnotationEditorModel {
        AnnotationEditorModel(imageURL: item.url, itemID: item.id, store: library.edits)
    }

    @MainActor
    func testEditsAreSavedAndStayEditableWithoutChangingTheOriginal() throws {
        let (library, item) = try savedItem(in: temporaryFolder())
        let original = try Data(contentsOf: item.url)
        let first = editor(library, item)
        first.append(redaction())
        first.setCrop(CGRect(x: 20, y: 20, width: 150, height: 80))
        XCTAssertFalse(first.hasUnsavedEdits)

        let second = editor(library, item)
        XCTAssertEqual(second.annotations, first.annotations)
        XCTAssertEqual(second.crop, first.crop)
        XCTAssertEqual(try Data(contentsOf: item.url), original)

        first.history.undo()
        first.history.undo()
        XCTAssertFalse(library.edits.hasEdits(for: item))
        XCTAssertFalse(FileManager.default.fileExists(atPath: library.edits.recordURL(for: item.id).path))
    }

    @MainActor
    func testEveryWayOutOfTheLibraryAppliesRedactions() throws {
        let (library, item) = try savedItem(in: temporaryFolder())
        XCTAssertEqual(try library.edits.shareableURL(for: item), item.url)
        editor(library, item).append(redaction())

        let shared = try library.edits.shareableURL(for: item)
        defer { try? FileManager.default.removeItem(at: shared.deletingLastPathComponent()) }
        XCTAssertNotEqual(shared, item.url)
        let copied = try library.edits.pngData(for: item)
        for data in [try Data(contentsOf: shared), copied] {
            XCTAssertLessThan(try TestImages.contrast(TestImages.decode(data), in: secret), 0.25)
        }
        let preview = try library.edits.renderedImage(for: item, maxPixelSize: 100).image
        XCTAssertEqual(preview.width, 100)
        XCTAssertLessThan(try TestImages.contrast(preview, in: CGRect(x: 22, y: 17, width: 44, height: 20)), 0.25)
    }

    @MainActor
    func testExportingOverTheOriginalKeepsAnnotationsRemovable() throws {
        let (library, item) = try savedItem(in: temporaryFolder())
        let model = editor(library, item)
        model.append(redaction(solid: true))
        try model.write(to: item.url)
        XCTAssertLessThan(try TestImages.contrast(TestImages.decode(Data(contentsOf: item.url)), in: secret), 0.25)

        let reopened = editor(library, item)
        XCTAssertEqual(reopened.annotations.count, 1, "The annotation must not be drawn into the base image")
        reopened.deleteAll()
        XCTAssertGreaterThan(try TestImages.contrast(TestImages.decode(reopened.pngData()), in: secret), 0.95)
    }

    @MainActor
    func testEditsAreNotAppliedToAnImageChangedByAnotherApp() throws {
        let (library, item) = try savedItem(in: temporaryFolder())
        editor(library, item).append(redaction())
        try XCTUnwrap(ImageResolution(scale: 1).pngData(TestImages.image(width: 50, height: 50) { _ in })).write(to: item.url)
        XCTAssertTrue(editor(library, item).annotations.isEmpty)
        XCTAssertFalse(library.edits.hasEdits(for: item))
    }

    @MainActor
    func testFailedAutosaveIsReportedSoLeavingCanWarn() throws {
        let root = try temporaryFolder()
        let (library, item) = try savedItem(in: root)
        try Data().write(to: root.appendingPathComponent("Edits"))
        let model = editor(library, item)
        model.append(redaction())
        XCTAssertTrue(model.hasUnsavedEdits)
        try FileManager.default.removeItem(at: root.appendingPathComponent("Edits"))
        model.append(redaction())
        XCTAssertFalse(model.hasUnsavedEdits)
    }

    @MainActor
    func testStepsCountUpAndStylesApplyToTheSelection() {
        let model = AnnotationEditorModel(imageURL: URL(fileURLWithPath: "/nonexistent-screenshot.png"))
        for _ in 0..<3 { model.append(model.newAnnotation(.step, points: [CGPoint(x: 50, y: 50)])) }
        XCTAssertEqual(model.annotations.map(\.text), ["1", "2", "3"])
        model.select(model.annotations[1])
        model.deleteSelection()
        XCTAssertEqual(model.nextStep, 4, "Numbers must never repeat")

        model.tool = .select
        model.select(model.annotations[0])
        model.setColor(AnnotationColor.palette[3])
        model.setStrokeWidth(20)
        XCTAssertEqual(model.annotations[0].color, AnnotationColor.palette[3])
        XCTAssertEqual(model.annotations[0].strokeWidth, 20)
        XCTAssertEqual(model.annotations[1].color, red)
        model.history.undo()
        XCTAssertEqual(model.annotations[0].strokeWidth, 6)

        model.tool = .arrow
        model.setColor(AnnotationColor.palette[1])
        XCTAssertEqual(model.annotations[0].color, AnnotationColor.palette[3], "Choosing the next color must not restyle old work")
    }

    @MainActor
    func testTextIsPlacedInsideTheCrop() throws {
        let (library, item) = try savedItem(in: temporaryFolder())
        let model = editor(library, item)
        let crop = CGRect(x: 60, y: 40, width: 100, height: 60)
        model.setCrop(crop)
        let text = model.newText("Hi", at: CGPoint(x: 158, y: 98), fontSize: 28)
        XCTAssertTrue(crop.contains(text.bounds), "\(text.bounds)")
    }

    func testTextRecognitionReadsAScreenshotButNotRedactedText() async throws {
        let image = try TestImages.image(width: 900, height: 200) { context in
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            NSAttributedString(string: "Invoice total 4821", attributes: [.font: NSFont.systemFont(ofSize: 72), .foregroundColor: NSColor.black])
                .draw(at: CGPoint(x: 40, y: 60))
            NSGraphicsContext.restoreGraphicsState()
        }
        let text = try await TextRecognizer.lines(in: image).joined(separator: " ")
        XCTAssertTrue(text.contains("Invoice") && text.contains("4821"), text)

        let cover = ScreenshotAnnotation(tool: .redact, points: [CGPoint(x: 20, y: 40), CGPoint(x: 880, y: 160)], color: charcoal, strokeWidth: 6)
        let hidden = try await TextRecognizer.lines(in: AnnotationRenderer.renderedImage(image, annotations: [cover])).joined()
        XCTAssertFalse(hidden.contains("4821") || hidden.contains("Invoice"), hidden)
    }

    func testEveryToolHasItsOwnKey() {
        XCTAssertEqual(Set(AnnotationTool.allCases.map(\.key)).count, AnnotationTool.allCases.count)
    }
}

private extension AnnotationEditorModel {
    func deleteAll() { change([], action: "Clear") }
}

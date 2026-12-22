import AVFoundation
import SwiftUI
import XCTest
@testable import Screenroom

final class ViewerTests: XCTestCase {
    private let size = CGSize(width: 1100, height: 760)

    private func edges(_ x: CGFloat, _ y: CGFloat, showing: Set<RoomEdge> = [], rightToLeft: Bool = false) -> Set<RoomEdge> {
        EdgeReveal.edges(near: CGPoint(x: x, y: y), in: size, showing: showing, rightToLeft: rightToLeft)
    }

    func testControlsStayHiddenUntilThePointerNearsAnEdge() {
        XCTAssertEqual(edges(550, 380), [])
        XCTAssertEqual(edges(1090, 380), [], "Nothing waits on the far side")
        XCTAssertEqual(edges(550, 20), [.top])
        XCTAssertEqual(edges(10, 380), [.side])
        XCTAssertEqual(edges(550, 750), [.bottom])
        XCTAssertEqual(edges(550, -5), [], "Outside the window")
    }

    func testAShownEdgeStaysWhileThePointerUsesIt() {
        XCTAssertEqual(edges(150, 380), [])
        XCTAssertEqual(edges(150, 380, showing: [.side]), [.side])
        XCTAssertEqual(edges(220, 380, showing: [.side]), [])
    }

    func testTheSideIsOnTheRightInRightToLeftLayouts() {
        XCTAssertEqual(edges(1090, 380, rightToLeft: true), [.side])
        XCTAssertEqual(edges(10, 380, rightToLeft: true), [])
    }

    func testCaptionReplacesOnlyAutomaticNames() {
        func caption(_ name: String, _ kind: CaptureKind) -> String { CaptureItem(url: URL(fileURLWithPath: "/tmp/\(name)"), kind: kind).caption }
        let automatic = caption("Screenshot 2026-12-23 at 09.41.07 B2A3.png", .screenshot)
        XCTAssertTrue(automatic.hasPrefix("Screenshot, "))
        XCTAssertFalse(automatic.contains("B2A3"))
        XCTAssertEqual(caption("Retry fix walkthrough.mp4", .recording), "Retry fix walkthrough")
        XCTAssertEqual(caption("Screenshot 2026-12-23 notes.png", .screenshot), "Screenshot 2026-12-23 notes")
    }

    @MainActor
    func testDayTitles() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 1)))
        func title(daysAgo: Int) throws -> String {
            HomeView.title(for: calendar.startOfDay(for: try XCTUnwrap(calendar.date(byAdding: .day, value: -daysAgo, to: now))), now: now, calendar: calendar)
        }
        XCTAssertEqual(try title(daysAgo: 0), "Today")
        XCTAssertEqual(try title(daysAgo: 1), "Yesterday")
        XCTAssertFalse(try title(daysAgo: 3).contains("20"), "A weekday, not a date")
        XCTAssertTrue(try title(daysAgo: 10).contains("13"))
        XCTAssertFalse(try title(daysAgo: 10).contains("2026"))
        XCTAssertTrue(try title(daysAgo: 400).contains("2025"))
    }

    func testShortStorageWarningAppearsWithTheFullOne() {
        XCTAssertNil(RecordingStorage(availableBytes: RecordingStorage.warningAvailableBytes).shortWarning)
        XCTAssertNil(RecordingStorage(availableBytes: nil).shortWarning)
        XCTAssertNotNil(RecordingStorage(availableBytes: RecordingStorage.warningAvailableBytes - 1).shortWarning)
    }

    @MainActor
    func testNeighborsSkipMissingFilesAndStopAtTheEnds() throws {
        let root = try temporaryFolder()
        let model = AppModel(library: CaptureLibrary(rootDirectory: root), registerHotKeys: false)
        for name in ["a", "missing", "b"] {
            let url = root.appendingPathComponent("\(name).png")
            if name != "missing" { try Data([0]).write(to: url) }
            model.library.add(url: url, kind: .screenshot)
        }
        let first = try XCTUnwrap(model.library.items.first), last = try XCTUnwrap(model.library.items.last)
        model.selectedItem = first
        model.showNeighbor(of: first, step: -1)
        XCTAssertEqual(model.selectedItem, first)
        model.showNeighbor(of: first, step: 1)
        XCTAssertEqual(model.selectedItem, last)
        model.closeCapture()
        XCTAssertNil(model.selectedItem)
    }

    @MainActor
    func testTrimmingKeepsThePartBetweenItsEnds() async throws {
        let root = try temporaryFolder()
        let url = root.appendingPathComponent("video.mp4")
        try await makeVideo(at: url, seconds: 4)
        let projector = Projector(url: url)
        await projector.load()
        XCTAssertEqual(projector.duration, 4, accuracy: 0.1)
        XCTAssertEqual(projector.hasAudio, false)

        projector.setStart(1)
        XCTAssertNil(projector.range, "The ends do nothing until trimming starts")
        projector.beginTrimming()
        XCTAssertNil(projector.trimmedRange, "Nothing is cut off yet")
        projector.setStart(1)
        projector.setEnd(3)
        let kept = try XCTUnwrap(projector.trimmedRange)
        XCTAssertEqual(kept.start.seconds, 1, accuracy: 0.001)
        XCTAssertEqual(kept.duration.seconds, 2, accuracy: 0.001)

        projector.setStart(10)
        XCTAssertEqual(try XCTUnwrap(projector.range).lowerBound, 3 - Projector.shortestTrim, accuracy: 0.001, "The ends cannot cross")
        projector.setEnd(99)
        XCTAssertLessThanOrEqual(try XCTUnwrap(projector.range).upperBound, projector.duration)
        projector.endTrimming()
        XCTAssertNil(projector.trimmedRange)
    }

    @MainActor
    func testADamagedRecordingIsReported() async throws {
        let url = try temporaryFolder().appendingPathComponent("damaged.mp4")
        try Data("not a video".utf8).write(to: url)
        let projector = Projector(url: url)
        await projector.load()
        XCTAssertTrue(projector.failed)
    }

    @MainActor
    func testAScreenshotOpensForViewingUntilEditingBegins() throws {
        let url = try temporaryFolder().appendingPathComponent("image.png")
        try XCTUnwrap(NSBitmapImageRep(cgImage: TestImages.stripes()).representation(using: .png, properties: [:])).write(to: url)
        let model = AnnotationEditorModel(imageURL: url)
        XCTAssertFalse(model.isEditing)
        model.beginEditing(with: .crop)
        XCTAssertTrue(model.isEditing)
        XCTAssertEqual(model.tool, .crop)
        model.finishEditing()
        XCTAssertFalse(model.isEditing)
        XCTAssertNotEqual(model.tool, .crop, "The crop tool shows the parts that were cut away")

        let missing = AnnotationEditorModel(imageURL: URL(fileURLWithPath: "/nonexistent-screenshot.png"))
        missing.beginEditing()
        XCTAssertFalse(missing.isEditing)
    }

    @MainActor
    func testScrollingViewsDoNotReachUnderTheTopBar() throws {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 300),
                              styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let content = NSHostingView(rootView: OwnFrame { ScrollView { Color.red.frame(height: 900) } }.padding(.top, EdgeReveal.topHeight).ignoresSafeArea())
        window.contentView = content
        RoomWindow.prepare(window)
        window.layoutIfNeeded()
        func scroll(in view: NSView) -> NSScrollView? { view as? NSScrollView ?? view.subviews.lazy.compactMap(scroll).first }
        let found = try XCTUnwrap(scroll(in: content))
        XCTAssertLessThanOrEqual(found.convert(found.bounds, to: nil).maxY, 300 - EdgeReveal.topHeight)
    }
}

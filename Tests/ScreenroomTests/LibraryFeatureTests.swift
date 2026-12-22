import AVFoundation
import Carbon
import XCTest
@testable import Screenroom

final class LibraryFeatureTests: XCTestCase {
    @MainActor
    func testRenameMovesTheFileAndKeepsItsEdits() throws {
        let library = CaptureLibrary(rootDirectory: try temporaryFolder())
        let item = try library.storeScreenshot(XCTUnwrap(ImageResolution(scale: 1).pngData(TestImages.stripes())))
        try library.edits.save(ImageEdits(crop: CGRect(x: 0, y: 0, width: 50, height: 50)), for: item.id, imageURL: item.url)

        let renamed = try library.rename(item, to: "  Invoice 3/4 ")

        XCTAssertEqual(renamed.title, "Invoice 3-4")
        XCTAssertEqual(renamed.id, item.id)
        XCTAssertFalse(item.exists)
        XCTAssertTrue(renamed.exists)
        XCTAssertTrue(library.edits.hasEdits(for: renamed))
        XCTAssertEqual(library.items, [renamed])
    }

    @MainActor
    func testRenameNeverReplacesAnotherFile() throws {
        let library = CaptureLibrary(rootDirectory: try temporaryFolder())
        let first = try library.rename(library.storeScreenshot(Data([1])), to: "Taken")
        let second = try library.storeScreenshot(Data([2]))
        XCTAssertThrowsError(try library.rename(second, to: "Taken"))
        XCTAssertEqual(try library.rename(second, to: "...").url, second.url)
        XCTAssertEqual(try Data(contentsOf: first.url), Data([1]))
        XCTAssertEqual(try Data(contentsOf: second.url), Data([2]))
        XCTAssertEqual(try library.rename(first, to: "taken").title, "taken")
    }

    @MainActor
    func testTrashRemovesOnlyFilesThatWereMoved() throws {
        struct Blocked: Error {}
        var trashed: [URL] = []
        let library = CaptureLibrary(rootDirectory: try temporaryFolder()) { url in
            if trashed.count == 1 { throw Blocked() }
            trashed.append(url)
            try FileManager.default.removeItem(at: url)
        }
        let items = try (1...3).map { try library.storeScreenshot(Data([UInt8($0)])) }
        XCTAssertThrowsError(try library.moveToTrash(items))
        XCTAssertEqual(trashed, [items[0].url])
        XCTAssertEqual(Set(library.items.map(\.id)), Set(items.dropFirst().map(\.id)))
    }

    @MainActor
    func testChosenFolderIsUsedAndAMissingOneFallsBack() throws {
        let root = try temporaryFolder(), chosen = try temporaryFolder()
        let library = CaptureLibrary(rootDirectory: root, defaults: temporaryDefaults())
        library.setFolder(chosen, for: .screenshot)
        XCTAssertEqual(try library.storeScreenshot(Data([1])).url.deletingLastPathComponent().path, chosen.path)
        XCTAssertEqual(try library.directory(for: .recording).lastPathComponent, "Movies")
        XCTAssertNil(library.persistenceError)

        try FileManager.default.removeItem(at: chosen)
        let fallback = try library.storeScreenshot(Data([2]))
        XCTAssertTrue(fallback.exists)
        XCTAssertEqual(fallback.url.deletingLastPathComponent().lastPathComponent, "Pictures")
        XCTAssertNotNil(library.persistenceError)
        XCTAssertFalse(FileManager.default.fileExists(atPath: chosen.path), "A missing drive must not be replaced by a folder")
    }

    func testTrimmingSavesAShorterCopyAndKeepsTheOriginal() async throws {
        let folder = try temporaryFolder()
        let source = folder.appendingPathComponent("source.mp4"), output = folder.appendingPathComponent("trimmed.mp4")
        try await makeVideo(at: source, seconds: 4)
        let original = try Data(contentsOf: source)
        try await RecordingTrimmer.export(source, range: CMTimeRange(start: CMTime(seconds: 1, preferredTimescale: 600),
                                                                    end: CMTime(seconds: 3, preferredTimescale: 600)), to: output)
        let duration = try await AVURLAsset(url: output).load(.duration).seconds
        XCTAssertEqual(duration, 2, accuracy: 0.15)
        XCTAssertEqual(try Data(contentsOf: source), original)
    }

    func testShortcutsNeedAModifierAndCannotCollide() throws {
        let defaults = temporaryDefaults()
        var shortcuts = ShortcutPreferences(defaults: defaults)
        XCTAssertEqual(shortcuts[.screenshot].label, "⇧⌘6")
        XCTAssertNil(KeyShortcut(keyCode: UInt16(kVK_ANSI_P), flags: .shift))
        XCTAssertFalse(shortcuts.canUse(shortcuts[.recording], for: .screenshot))
        XCTAssertTrue(shortcuts.canUse(shortcuts[.screenshot], for: .screenshot))

        let custom = try XCTUnwrap(KeyShortcut(keyCode: UInt16(kVK_F13), flags: [.control, .option]))
        XCTAssertEqual(custom.label, "⌃⌥F13")
        shortcuts.set(custom, for: .screenshot)
        XCTAssertEqual(ShortcutPreferences(defaults: defaults)[.screenshot], custom)
        shortcuts.reset()
        XCTAssertTrue(ShortcutPreferences(defaults: defaults).areDefault)
    }

    func testClockFormatsMinutesAndHours() {
        XCTAssertEqual(RecordingClock.format(0), "0:00")
        XCTAssertEqual(RecordingClock.format(65), "1:05")
        XCTAssertEqual(RecordingClock.format(3725), "1:02:05")
        XCTAssertEqual(RecordingClock.format(-3), "0:00")
    }
}

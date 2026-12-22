import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers

enum CaptureSource: String, CaseIterable, Identifiable {
    case region, window, display

    var id: String { rawValue }
    var title: String {
        switch self {
        case .region: return String(localized: "Area")
        case .window: return String(localized: "Window")
        case .display: return String(localized: "Screen")
        }
    }
    var symbol: String {
        switch self {
        case .region: return "viewfinder"
        case .window: return "macwindow"
        case .display: return "display"
        }
    }
    var detail: String {
        switch self {
        case .region: return String(localized: "Drag to select exactly what you need.")
        case .window: return String(localized: "Choose a single app window.")
        case .display: return String(localized: "Capture an entire display.")
        }
    }
}

enum CaptureKind: String, Codable, CaseIterable {
    case screenshot, recording
    /// Used in file names, which stay the same in every language.
    var fileName: String { self == .screenshot ? "Screenshot" : "Recording" }
    var title: String { self == .screenshot ? String(localized: "Screenshot") : String(localized: "Recording") }
    var symbol: String { self == .screenshot ? "photo" : "video" }
}

struct CaptureItem: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var url: URL
    var kind: CaptureKind
    var createdAt: Date = Date()
    var title: String { url.deletingPathExtension().lastPathComponent }
    /// The kind and time for an automatic file name, or the name someone gave it.
    var caption: String {
        let pattern = #"^(Screenshot|Recording) \d{4}-\d\d-\d\d at \d\d\.\d\d\.\d\d [0-9A-F]{4}$"#
        guard title.range(of: pattern, options: .regularExpression) != nil,
              let taken = Self.nameDate.date(from: String(title.dropFirst(kind.fileName.count + 1).dropLast(5))) else { return title }
        return String(localized: "\(kind.title), \(taken.formatted(date: .omitted, time: .shortened))")
    }
    /// The date inside an automatic file name, which is the same in every language.
    static let nameDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return formatter
    }()
    var exists: Bool { FileManager.default.fileExists(atPath: url.path) }
}

/// Lets one entry this version cannot read be skipped without losing the others.
private struct ReadableItem: Decodable {
    let item: CaptureItem?
    init(from decoder: Decoder) { item = try? CaptureItem(from: decoder) }
}

enum LibraryError: LocalizedError {
    case nameTaken(String)
    var errorDescription: String? {
        switch self {
        case .nameTaken(let name): return String(localized: "“\(name)” already exists in this folder. Choose a different name.")
        }
    }
}

@MainActor
final class CaptureLibrary: ObservableObject {
    @Published private(set) var items: [CaptureItem] = []
    @Published var persistenceError: String?
    private let indexURL: URL
    private let picturesDirectory: URL
    private let moviesDirectory: URL
    private let defaults: UserDefaults?
    private let trash: (URL) throws -> Void
    let edits: EditStore
    private var needsIndexBackup = false
    private var indexBackupURL: URL?

    init(rootDirectory: URL? = nil, defaults: UserDefaults? = nil,
         trash: @escaping (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) {
        let files = FileManager.default
        self.defaults = defaults ?? (rootDirectory == nil ? .standard : nil)
        self.trash = trash
        if let rootDirectory {
            indexURL = rootDirectory.appendingPathComponent("library.json")
            picturesDirectory = rootDirectory.appendingPathComponent("Pictures")
            moviesDirectory = rootDirectory.appendingPathComponent("Movies")
        } else {
            let home = files.homeDirectoryForCurrentUser
            indexURL = home.appendingPathComponent("Library/Application Support/Screenroom/library.json")
            picturesDirectory = home.appendingPathComponent("Pictures/Screenroom", isDirectory: true)
            moviesDirectory = home.appendingPathComponent("Movies/Screenroom", isDirectory: true)
        }
        edits = EditStore(directory: indexURL.deletingLastPathComponent().appendingPathComponent("Edits", isDirectory: true))
        if files.fileExists(atPath: indexURL.path) {
            do {
                let entries = try JSONDecoder().decode([ReadableItem].self, from: Data(contentsOf: indexURL))
                items = entries.compactMap(\.item)
                let unreadable = entries.count - items.count
                if unreadable > 0 {
                    // Back up the full index before the next save drops these entries.
                    needsIndexBackup = true
                    persistenceError = String(localized: "Library entries that could not be read: \(unreadable). They will not be shown. No files were deleted. Look for them in Pictures/Screenroom and Movies/Screenroom.")
                }
            } catch {
                needsIndexBackup = true
                persistenceError = String(localized: "The capture library could not be loaded. Your original files are still in Pictures/Screenroom and Movies/Screenroom. \(error.localizedDescription)")
            }
        }
    }

    private static func folderKey(_ kind: CaptureKind) -> String { kind == .screenshot ? "screenshotFolder" : "recordingFolder" }

    /// The folder picked in Settings, or nil for the default one.
    func customFolder(for kind: CaptureKind) -> URL? {
        defaults?.string(forKey: Self.folderKey(kind)).map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    func setFolder(_ url: URL?, for kind: CaptureKind) {
        objectWillChange.send()
        defaults?.set(url?.path, forKey: Self.folderKey(kind))
    }

    /// Falls back to the default folder when the chosen one is missing, such as on a
    /// disconnected drive, so a capture is never lost.
    func directory(for kind: CaptureKind) throws -> URL {
        if let custom = customFolder(for: kind), isUsable(custom) { return custom }
        let directory = kind == .screenshot ? picturesDirectory : moviesDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func isUsable(_ folder: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory) && isDirectory.boolValue
            && FileManager.default.isWritableFile(atPath: folder.path)
    }

    func newDestination(for kind: CaptureKind) throws -> URL {
        if let custom = customFolder(for: kind), !isUsable(custom) {
            persistenceError = String(localized: "“\(custom.lastPathComponent)” isn't available. This capture is saved in the default folder instead. You can choose another folder in Settings.")
        }
        let name = "\(kind.fileName) \(CaptureItem.nameDate.string(from: Date())) \(UUID().uuidString.prefix(4))"
        return try directory(for: kind).appendingPathComponent(name).appendingPathExtension(kind == .screenshot ? "png" : "mp4")
    }

    @discardableResult
    func storeScreenshot(from temporaryURL: URL) throws -> CaptureItem {
        let destination = try newDestination(for: .screenshot)
        try FileManager.default.copyItem(at: temporaryURL, to: destination)
        return add(url: destination, kind: .screenshot)
    }

    func storeScreenshot(_ png: Data) throws -> CaptureItem {
        let destination = try newDestination(for: .screenshot)
        try png.write(to: destination, options: .withoutOverwriting)
        return add(url: destination, kind: .screenshot)
    }

    @discardableResult
    func add(url: URL, kind: CaptureKind) -> CaptureItem {
        if let existing = items.first(where: { $0.url.standardizedFileURL == url.standardizedFileURL }) {
            return existing
        }
        let item = CaptureItem(url: url, kind: kind)
        items.insert(item, at: 0)
        persist()
        return item
    }

    func removeFromLibrary(_ item: CaptureItem) { removeFromLibrary([item]) }

    /// Forgets the entries and their annotations. The original files stay where they are.
    func removeFromLibrary(_ removed: [CaptureItem]) {
        let ids = Set(removed.map(\.id))
        items.removeAll { ids.contains($0.id) }
        ids.forEach(edits.remove)
        persist()
    }

    func moveToTrash(_ removed: [CaptureItem]) throws {
        var trashed: [CaptureItem] = []
        // Entries already handled leave the library even if a later file fails.
        defer { if !trashed.isEmpty { removeFromLibrary(trashed) } }
        for item in removed {
            if item.exists { try trash(item.url) }
            trashed.append(item)
        }
    }

    @discardableResult
    func rename(_ item: CaptureItem, to name: String) throws -> CaptureItem {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return item }
        // A slash would mean another folder, and a leading dot would hide the file.
        var cleaned = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasPrefix(".") { cleaned.removeFirst() }
        guard !cleaned.isEmpty, cleaned != item.title else { return items[index] }
        let destination = item.url.deletingLastPathComponent().appendingPathComponent(cleaned).appendingPathExtension(item.url.pathExtension)
        let changesCaseOnly = cleaned.lowercased() == item.title.lowercased()
        guard changesCaseOnly || !FileManager.default.fileExists(atPath: destination.path) else {
            throw LibraryError.nameTaken(cleaned)
        }
        try FileManager.default.moveItem(at: item.url, to: destination)
        items[index].url = destination
        persist()
        return items[index]
    }

    private func persist() {
        do {
            try FileManager.default.createDirectory(at: indexURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if needsIndexBackup {
                let backup = indexURL.deletingLastPathComponent()
                    .appendingPathComponent("library-unreadable-\(UUID().uuidString).json")
                // Never replace an index we could not read until its contents
                // have been preserved. A failed copy leaves persistence blocked.
                try FileManager.default.copyItem(at: indexURL, to: backup)
                indexBackupURL = backup
                needsIndexBackup = false
                persistenceError = String(localized: "The previous library index could not be fully read. A backup was saved at \(backup.path). Your media files were not deleted.")
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(items).write(to: indexURL, options: .atomic)
        } catch {
            if needsIndexBackup {
                persistenceError = String(localized: "Your capture is saved, but the unreadable library index at \(indexURL.path) could not be backed up. It has been left unchanged. \(error.localizedDescription)")
            } else {
                let recovery = indexBackupURL.map { " " + String(localized: "The previous library index is backed up at \($0.path).") } ?? ""
                persistenceError = String(localized: "Your capture is saved, but the library index could not be updated.\(recovery) \(error.localizedDescription)")
            }
        }
    }
}

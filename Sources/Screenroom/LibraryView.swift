import AppKit
import AVKit
import SwiftUI

struct LibraryView: View {
    @ObservedObject var model: AppModel
    @State private var filter: LibraryFilter = .all
    @State private var query = ""
    @State private var isSelecting = false
    @State private var selection: Set<UUID> = []
    @State private var renaming: CaptureItem?
    @State private var newName = ""
    @State private var removal: Removal?

    private enum LibraryFilter: String { case all, screenshot, recording }

    private struct Removal {
        let items: [CaptureItem]
        let toTrash: Bool
    }

    private var visibleItems: [CaptureItem] {
        model.library.items.filter { item in
            (filter == .all || item.kind.rawValue == filter.rawValue)
                && (query.isEmpty || item.title.localizedCaseInsensitiveContains(query))
        }
    }

    /// Only what is on screen, so a hidden capture is never deleted by surprise.
    private var selectedItems: [CaptureItem] { visibleItems.filter { selection.contains($0.id) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("A place for your captures.").font(.system(size: 26, weight: .medium, design: .rounded)).tracking(ScreenroomStyle.tracking(-0.7))
                    Text("Open a screenshot to annotate, or replay a recording.").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                Menu {
                    Button("Screenshots") { model.revealFolder(for: .screenshot) }
                    Button("Recordings") { model.revealFolder(for: .recording) }
                } label: { Label("Open capture folders", systemImage: "folder").labelStyle(.iconOnly) }
                .menuStyle(.borderlessButton).frame(width: 28)
                .help("Open capture folders")
            }
            HStack {
                Picker("Filter captures", selection: $filter) {
                    Text("All").tag(LibraryFilter.all)
                    Text("Screenshots").tag(LibraryFilter.screenshot)
                    Text("Recordings").tag(LibraryFilter.recording)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer()
                TextField("Search captures", text: $query)
                    .textFieldStyle(.roundedBorder).frame(maxWidth: 210)
                Button(isSelecting ? "Done" : "Select") {
                    isSelecting.toggle()
                    selection = []
                }
                .disabled(!isSelecting && visibleItems.isEmpty)
                .help("Choose several captures. You can also Command-click them.")
            }
            if visibleItems.isEmpty { emptyView } else { grid }
        }
        .padding(30)
        .alert("Rename Capture", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { item in
            TextField("Name", text: $newName)
            Button("Rename") { model.rename(item, to: newName) }
            Button("Cancel", role: .cancel) {}
        }
        .alert(removalTitle, isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }), presenting: removal) { removal in
            Button(removal.toTrash ? "Move to Trash" : "Remove", role: .destructive) { perform(removal) }
            Button("Cancel", role: .cancel) {}
        } message: { removal in
            if removal.items.contains(where: model.library.edits.hasEdits) {
                Text("Annotations and crops you added in Screenroom will be deleted and can't be restored.")
            } else if removal.toTrash {
                Text("You can restore the files from the Trash.")
            } else {
                Text("The files stay in their folders.")
            }
        }
    }

    private var removalTitle: String {
        guard let removal else { return "" }
        let count = removal.items.count
        if removal.toTrash {
            return count == 1 ? String(localized: "Move this capture to the Trash?") : String(localized: "Move selected captures to the Trash? (\(count))")
        }
        return count == 1 ? String(localized: "Remove this capture from the library?") : String(localized: "Remove selected captures from the library? (\(count))")
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 225), spacing: 16)], spacing: 20) {
                ForEach(visibleItems) { item in
                    CaptureCard(item: item, edits: model.library.edits, isSelecting: isSelecting, isSelected: selection.contains(item.id)) {
                        activate(item)
                    }
                    .onDrag { model.dragProvider(for: item) }
                    .contextMenu { menu(for: item) }
                }
            }
            .padding(.bottom, 20)
        }
        .safeAreaInset(edge: .bottom) { if isSelecting { selectionBar } }
        .onDeleteCommand { if isSelecting, !selectedItems.isEmpty { remove(selectedItems, toTrash: true) } }
    }

    private func activate(_ item: CaptureItem) {
        if NSEvent.modifierFlags.contains(.command) { isSelecting = true }
        guard isSelecting else { model.open(item); return }
        if selection.remove(item.id) == nil { selection.insert(item.id) }
    }

    @ViewBuilder private func menu(for item: CaptureItem) -> some View {
        Button("Open") { model.open(item) }
        Button("Copy") { model.copy([item]) }.disabled(!item.exists)
        Button("Rename…") { newName = item.title; renaming = item }.disabled(!item.exists)
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
        Divider()
        Button("Remove from Library") { remove([item], toTrash: false) }
        Button("Move to Trash") { remove([item], toTrash: true) }.disabled(!item.exists)
    }

    /// One capture goes to the Trash right away because it is easy to restore. Ask
    /// first when several would go, or when edits would be lost for good.
    private func remove(_ items: [CaptureItem], toTrash: Bool) {
        let request = Removal(items: items, toTrash: toTrash)
        if items.count > 1 || items.contains(where: model.library.edits.hasEdits) { removal = request } else { perform(request) }
    }

    private func perform(_ removal: Removal) {
        if removal.toTrash { model.moveToTrash(removal.items) } else { model.library.removeFromLibrary(removal.items) }
        selection.subtract(removal.items.map(\.id))
        if visibleItems.isEmpty { isSelecting = false }
    }

    private var selectionBar: some View {
        let items = selectedItems
        return HStack(spacing: 10) {
            Text("Selected: \(items.count)").font(.system(size: 12, weight: .medium)).monospacedDigit()
            Button("Select All") { selection = Set(visibleItems.map(\.id)) }
            Spacer()
            Group {
                Button("Copy") { model.copy(items) }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(items.map(\.url)) }
                Button("Remove from Library") { remove(items, toTrash: false) }
                Button("Move to Trash", role: .destructive) { remove(items, toTrash: true) }
            }
            .disabled(items.isEmpty)
        }
        .padding(12)
        .background(ScreenroomStyle.card, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(ScreenroomStyle.hairline, lineWidth: 1))
        .padding(.bottom, 4)
    }

    private var emptyView: some View {
        let empty = emptyState
        return VStack(spacing: 15) {
            Image(systemName: query.isEmpty ? "square.stack.3d.up" : "magnifyingglass")
                .font(.system(size: 40, weight: .ultraLight)).foregroundStyle(.secondary)
            Text(empty.title)
                .font(.system(size: 19, weight: .medium, design: .rounded))
            Text(empty.detail)
                .font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center).lineSpacing(4)
            if query.isEmpty {
                Button("Make a capture") { model.page = .capture }
                    .buttonStyle(.borderedProminent).padding(.top, 6)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyState: (title: LocalizedStringKey, detail: LocalizedStringKey) {
        if !query.isEmpty { return ("No matching captures", "Try a different name or capture type.") }
        if model.library.items.isEmpty || filter == .all {
            return ("Room for your first capture.", "Everything you capture will appear here,\nready for a quick edit or another look.")
        }
        return filter == .recording
            ? ("No recordings yet", "Your screen recordings will appear here.")
            : ("No screenshots yet", "Your screenshots will appear here.")
    }
}

private struct CaptureCard: View {
    let item: CaptureItem
    let edits: EditStore
    let isSelecting: Bool
    let isSelected: Bool
    let open: () -> Void
    @State private var thumbnail: NSImage?
    @State private var details: String?
    @State private var isEdited = false
    @State private var isMissing = false

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 0) {
                ZStack {
                    ScreenroomStyle.preview
                    if let thumbnail {
                        Image(nsImage: thumbnail).resizable().scaledToFit().padding(10)
                    } else {
                        Image(systemName: isMissing ? "exclamationmark.triangle" : item.kind.symbol)
                            .font(.system(size: 25)).foregroundStyle(.secondary)
                    }
                    if item.kind == .recording {
                        Image(systemName: "play.fill").font(.system(size: 18))
                            .foregroundStyle(.white).padding(15).background(.black.opacity(0.55), in: Circle())
                    }
                }
                .frame(height: 145).clipped()
                .overlay(alignment: .topTrailing) {
                    if isSelecting {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 19)).symbolRenderingMode(.palette)
                            .foregroundStyle(.white, isSelected ? ScreenroomStyle.accent : .black.opacity(0.35))
                            .padding(9)
                    }
                }
                VStack(alignment: .leading, spacing: 7) {
                    Text(item.title).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    HStack(spacing: 5) {
                        Image(systemName: item.kind.symbol)
                        if isMissing { Text("File missing") } else { Text(verbatim: details ?? " ").lineLimit(1) }
                        if isEdited { Image(systemName: "pencil").help("Edited in Screenroom") }
                        Spacer()
                        Text(item.createdAt, format: .dateTime.month(.abbreviated).day()).fixedSize()
                    }.font(.system(size: 10)).foregroundStyle(.secondary)
                }.padding(13)
            }
            .background(ScreenroomStyle.card, in: RoundedRectangle(cornerRadius: 10))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(isSelected ? ScreenroomStyle.accent : ScreenroomStyle.hairline, lineWidth: isSelected ? 2 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isSelecting ? "\(item.kind.title): \(item.title)" : "Open \(item.kind.title): \(item.title)")
        .accessibilityValue(isEdited ? Text("Edited in Screenroom") : Text(verbatim: details ?? ""))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .task(id: item.url) {
            isMissing = !item.exists
            guard !isMissing else { return }
            isEdited = item.kind == .screenshot && edits.hasEdits(for: item)
            thumbnail = await Thumbnails.image(for: item, edits: edits)
            details = await Thumbnails.details(for: item)
        }
    }
}

struct RecordingPreview: View {
    let item: CaptureItem
    @ObservedObject var model: AppModel
    @State private var player: AVPlayer?
    @State private var hasAudioTrack: Bool?
    @State private var controls = PlayerControls()
    @State private var isTrimming = false

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color(red: 0.12, green: 0.13, blue: 0.14)
                if let player {
                    RecordingPlayerView(player: player, controls: controls)
                        .padding(24)
                } else { ProgressView().tint(.white) }
            }
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(item.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    Text("Saved to \((item.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath.leftToRight)")
                        .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    if let hasAudioTrack {
                        Label(hasAudioTrack ? "Includes audio" : "No audio track",
                              systemImage: hasAudioTrack ? "speaker.wave.2" : "speaker.slash")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button { trim() } label: { Label(isTrimming ? "Trimming…" : "Trim", systemImage: "scissors") }
                    .disabled(isTrimming || player == nil)
                    .help("Save a shorter copy. The original is kept.")
                Button("Open in QuickTime") { NSWorkspace.shared.open([item.url], withApplicationAt: URL(fileURLWithPath: "/System/Applications/QuickTime Player.app"), configuration: NSWorkspace.OpenConfiguration()) }
                ShareLink(item: item.url) { Label("Share", systemImage: "square.and.arrow.up") }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                    .buttonStyle(.borderedProminent)
            }.padding(20).background(ScreenroomStyle.card)
        }
        .task(id: item.url) {
            player?.pause()
            player = AVPlayer(url: item.url)
            hasAudioTrack = nil
            if let tracks = try? await AVURLAsset(url: item.url).loadTracks(withMediaType: .audio),
               !Task.isCancelled {
                hasAudioTrack = !tracks.isEmpty
            }
        }
        .onDisappear { player?.pause(); player = nil }
    }

    private func trim() {
        guard let view = controls.view, view.canBeginTrimming, let playing = player?.currentItem else { return }
        isTrimming = true
        Task {
            defer { isTrimming = false }
            guard await view.beginTrimming() == .okButton else { return }
            // The player keeps the chosen range as its playback limits.
            let duration = playing.duration
            let start = playing.reversePlaybackEndTime.isNumeric ? playing.reversePlaybackEndTime : .zero
            let end = playing.forwardPlaybackEndTime.isNumeric ? playing.forwardPlaybackEndTime : duration
            guard end > start, start > .zero || end < duration else { return }
            await model.trim(item, to: CMTimeRange(start: start, end: end))
        }
    }
}

/// Gives the Trim button access to the native player's own trimming controls.
private final class PlayerControls {
    weak var view: AVPlayerView?
}

/// Use AVKit's native view directly so playback does not depend on the SwiftUI
/// VideoPlayer overlay resolving AVPlayerView's superclass metadata at runtime.
private struct RecordingPlayerView: NSViewRepresentable {
    let player: AVPlayer
    let controls: PlayerControls

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.showsFullScreenToggleButton = true
        view.videoGravity = .resizeAspect
        view.player = player
        controls.view = view
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player {
            view.player?.pause()
            view.player = player
        }
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
        view.player?.pause()
        view.player = nil
    }
}

import AppKit
import SwiftUI

/// The front of house: every capture on the wall, newest first, with the controls for
/// making another one along the bottom.
struct HomeView: View {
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

    private static let margin: CGFloat = 36

    private var visibleItems: [CaptureItem] {
        model.library.items.filter { item in
            (filter == .all || item.kind.rawValue == filter.rawValue)
                && (query.isEmpty || item.title.localizedCaseInsensitiveContains(query) || item.caption.localizedCaseInsensitiveContains(query))
        }
    }

    /// Only what is on screen, so a hidden capture is never deleted by surprise.
    private var selectedItems: [CaptureItem] { visibleItems.filter { selection.contains($0.id) } }

    var body: some View {
        ZStack {
            ScreenroomStyle.wall
            if visibleItems.isEmpty { emptyRoom } else { pictures }
        }
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .overlay(alignment: .bottom) {
            // Pictures sink into the dark before they reach the booth.
            LinearGradient(colors: [ScreenroomStyle.wallBottom.opacity(0), ScreenroomStyle.wallBottom], startPoint: .top, endPoint: .bottom)
                .frame(height: Booth.height + 70).allowsHitTesting(false)
        }
        .overlay(alignment: .bottom) {
            Group { if isSelecting { selectionBar } else { Booth(model: model) } }
                .padding(.horizontal, 20).padding(.bottom, 20)
        }
        .foregroundStyle(ScreenroomStyle.ink)
        // macOS would put the cursor in the search field before anyone asked to search.
        .onAppear { DispatchQueue.main.async { model.mainWindow?.makeFirstResponder(nil) } }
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

    // MARK: Header

    private var header: some View {
        HStack(spacing: 2) {
            filterButton("Everything", .all)
            filterButton("Screenshots", .screenshot)
            filterButton("Recordings", .recording)
            Spacer(minLength: 16)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(ScreenroomStyle.quietInk).accessibilityHidden(true)
                TextField("Search captures", text: $query).textFieldStyle(.plain).font(.system(size: 13))
            }
            .padding(.horizontal, 10).frame(width: 190, height: 30)
            .background(ScreenroomStyle.booth.opacity(0.55), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            Button(isSelecting ? "Done" : "Select") {
                isSelecting.toggle()
                selection = []
            }
            .disabled(!isSelecting && visibleItems.isEmpty)
            .help("Choose several captures. You can also Command-click them.")
            .padding(.leading, 6)
            Menu {
                Button("Open image…") { model.openImage() }.disabled(model.busy)
                Divider()
                Button("Open Screenshots Folder") { model.revealFolder(for: .screenshot) }
                Button("Open Recordings Folder") { model.revealFolder(for: .recording) }
            } label: { Image(systemName: "folder") }
            .menuStyle(.button).menuIndicator(.hidden)
            .help("Open an image or a capture folder").accessibilityLabel("Open an image or a capture folder")
            Button { model.showingSettings = true } label: { Image(systemName: "slider.horizontal.3") }
                .help("Settings").accessibilityLabel("Settings")
        }
        .buttonStyle(QuietButtonStyle())
        .modifier(WindowButtonSpace())
        .frame(height: EdgeReveal.topHeight)
        .background(ScreenroomStyle.wallTop)
    }

    private func filterButton(_ title: LocalizedStringKey, _ value: LibraryFilter) -> some View {
        Button { filter = value } label: {
            Text(title).foregroundStyle(filter == value ? ScreenroomStyle.ink : ScreenroomStyle.quietInk)
        }
        .accessibilityAddTraits(filter == value ? .isSelected : [])
    }

    // MARK: Wall

    private struct Day: Identifiable {
        let id: Date
        var items: [CaptureItem]
    }

    private var days: [Day] {
        Dictionary(grouping: visibleItems) { Calendar.current.startOfDay(for: $0.createdAt) }
            .map { Day(id: $0.key, items: $0.value) }.sorted { $0.id > $1.id }
    }

    private var pictures: some View {
        let days = days
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 44) {
                ForEach(days) { day in
                    if day.id == days.first?.id, query.isEmpty, let latest = day.items.first {
                        VStack(alignment: .leading, spacing: 34) {
                            nowShowing(latest, day: day.id)
                            if day.items.count > 1 { grid(Array(day.items.dropFirst())) }
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 16) {
                            Text(verbatim: Self.title(for: day.id)).font(ScreenroomStyle.display(44))
                                .accessibilityAddTraits(.isHeader)
                            grid(day.items)
                        }
                    }
                }
            }
            .padding(.horizontal, Self.margin).padding(.top, 14)
            // Clear of the booth.
            .padding(.bottom, Booth.height + 48)
        }
        .onDeleteCommand { if isSelecting, !selectedItems.isEmpty { remove(selectedItems, toTrash: true) } }
    }

    /// The latest capture, large, with its day beside it like the title on a poster.
    private func nowShowing(_ item: CaptureItem, day: Date) -> some View {
        HStack(alignment: .bottom, spacing: 30) {
            picture(item, height: 300, showsCaption: false)
                .layoutPriority(1)
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: Self.title(for: day)).font(ScreenroomStyle.display(84)).lineLimit(2).minimumScaleFactor(0.5)
                    .accessibilityAddTraits(.isHeader)
                CaptureFacts(item: item, edits: model.library.edits)
            }
            .frame(minWidth: 190, maxWidth: .infinity, alignment: .leading)
        }
    }

    private func grid(_ items: [CaptureItem]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 24, alignment: .bottomLeading)], alignment: .leading, spacing: 28) {
            ForEach(items) { picture($0, height: 156, showsCaption: true) }
        }
    }

    private func picture(_ item: CaptureItem, height: CGFloat, showsCaption: Bool) -> some View {
        WallPicture(item: item, edits: model.library.edits, height: height, showsCaption: showsCaption,
                    isSelecting: isSelecting, isSelected: selection.contains(item.id)) { activate(item) }
            .onDrag { model.dragProvider(for: item) }
            .contextMenu { menu(for: item) }
    }

    static func title(for day: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(day, inSameDayAs: now) { return String(localized: "Today") }
        let age = calendar.dateComponents([.day], from: day, to: calendar.startOfDay(for: now)).day ?? 0
        if age == 1 { return String(localized: "Yesterday") }
        if (2..<7).contains(age) { return day.formatted(.dateTime.weekday(.wide)) }
        if calendar.isDate(day, equalTo: now, toGranularity: .year) { return day.formatted(.dateTime.day().month(.wide)) }
        return day.formatted(.dateTime.day().month(.wide).year())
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
        Button("Show in Finder") { model.revealInFinder(item) }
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
        return HStack(spacing: 6) {
            Text("Selected: \(items.count)").font(ScreenroomStyle.display(22)).monospacedDigit().padding(.trailing, 10)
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
        .buttonStyle(QuietButtonStyle())
        .boothPanel()
    }

    // MARK: Nothing to show

    /// A lit screen with nothing on it yet.
    private var emptyRoom: some View {
        let empty = emptyState
        return VStack(spacing: 14) {
            Text(empty.title).font(ScreenroomStyle.display(46)).multilineTextAlignment(.center)
            Text(empty.detail).font(.system(size: 14)).multilineTextAlignment(.center).lineSpacing(4)
        }
        .foregroundStyle(ScreenroomStyle.onLamp)
        .padding(36)
        .frame(width: 560, height: 315)
        .background(ScreenroomStyle.ink)
        .background(alignment: .top) {
            // Its light on the floor in front of it.
            FloorLight().fill(LinearGradient(colors: [ScreenroomStyle.ink.opacity(0.2), .clear], startPoint: .top, endPoint: .bottom))
                .frame(width: 760, height: 150).offset(y: 323)
        }
        .padding(.bottom, Booth.height + 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyState: (title: LocalizedStringKey, detail: LocalizedStringKey) {
        if !query.isEmpty { return ("No matching captures", "Try a different name or capture type.") }
        switch filter {
        case .all:
            return ("Nothing showing yet", "Press \(model.shortcuts[.screenshot].displayLabel) for a screenshot or \(model.shortcuts[.recording].displayLabel) to record.\nEverything stays on this Mac.")
        case .recording: return ("No recordings yet", "Your screen recordings will appear here.")
        case .screenshot: return ("No screenshots yet", "Your screenshots will appear here.")
        }
    }
}

private struct FloorLight: Shape {
    func path(in rect: CGRect) -> Path {
        let inset = rect.width * 0.13
        return Path { path in
            path.move(to: CGPoint(x: rect.minX + inset, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX - inset, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.closeSubpath()
        }
    }
}

/// A capture hung on the wall at its own shape. Its lamp comes on under the pointer.
private struct WallPicture: View {
    let item: CaptureItem
    let edits: EditStore
    let height: CGFloat
    let showsCaption: Bool
    let isSelecting: Bool
    let isSelected: Bool
    let open: () -> Void
    @State private var image: NSImage?
    @State private var isMissing = false
    @State private var isHovering = false

    private var isLit: Bool { isHovering || isSelected || !showsCaption }

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 9) {
                VStack(spacing: 7) {
                    PictureLight(isOn: isHovering || isSelected)
                    Group {
                        if let image {
                            Image(nsImage: image).resizable().scaledToFit()
                        } else {
                            ScreenroomStyle.booth.aspectRatio(1.6, contentMode: .fit).overlay {
                                Image(systemName: isMissing ? "exclamationmark.triangle" : item.kind.symbol)
                                    .font(.system(size: 22)).foregroundStyle(ScreenroomStyle.quietInk)
                            }
                        }
                    }
                    .brightness(isLit ? 0 : -0.1)
                    .animation(.easeOut(duration: 0.18), value: isLit)
                    .overlay(alignment: .bottomLeading) { if item.kind == .recording { PlayMark().padding(8) } }
                    .overlay(alignment: .topTrailing) {
                        if isSelecting {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 20)).symbolRenderingMode(.palette)
                                .foregroundStyle(isSelected ? ScreenroomStyle.onLamp : ScreenroomStyle.ink, isSelected ? ScreenroomStyle.lamp : ScreenroomStyle.booth)
                                .padding(9)
                        }
                    }
                }
                .frame(maxHeight: height, alignment: .bottom)
                .fixedSize(horizontal: false, vertical: image == nil)
                if showsCaption { CaptureFacts(item: item, edits: edits) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(item.title)
        .accessibilityLabel(isSelecting ? "\(item.kind.title): \(item.caption)" : "Open \(item.kind.title): \(item.caption)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .task(id: item.url) {
            isMissing = !item.exists
            if !isMissing { image = await Thumbnails.image(for: item, edits: edits, size: showsCaption ? 480 : 1200) }
        }
    }
}

/// The name of a capture, with its size and length.
private struct CaptureFacts: View {
    let item: CaptureItem
    let edits: EditStore
    @State private var details: String?
    @State private var isEdited = false
    @State private var isMissing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: item.caption).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
            HStack(spacing: 5) {
                if isMissing { Text("File missing") } else { Text(verbatim: details ?? " ") }
                if isEdited { Image(systemName: "pencil").help("Edited in Screenroom").accessibilityLabel("Edited in Screenroom") }
            }
            .font(.system(size: 12)).monospacedDigit().foregroundStyle(ScreenroomStyle.quietInk).lineLimit(1)
        }
        .task(id: item.url) {
            isMissing = !item.exists
            guard !isMissing else { return }
            isEdited = item.kind == .screenshot && edits.hasEdits(for: item)
            details = await Thumbnails.details(for: item)
        }
    }
}

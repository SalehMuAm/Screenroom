import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AnnotationEditorModel: ObservableObject {
    let imageURL: URL
    let image: CGImage?
    let resolution: ImageResolution
    let history = UndoManager()
    @Published var annotations: [ScreenshotAnnotation] = []
    @Published private(set) var crop: CGRect?
    @Published private(set) var savedAnnotations: [ScreenshotAnnotation] = []
    @Published private(set) var autosaveFailed = false
    @Published var selectedID: UUID?
    @Published var tool: AnnotationTool = .arrow {
        didSet { if tool != oldValue { status = "" } }
    }
    @Published var color = AnnotationColor.palette[0]
    @Published var strokeWidth: CGFloat = 6
    @Published var fontSize: CGFloat = 52
    @Published var solidRedaction = false
    @Published var textToPlace = ""
    @Published var errorMessage: String?
    @Published var status = ""
    @Published private(set) var isReadingText = false
    /// 1 fits the image in the window.
    @Published private(set) var zoom: CGFloat = 1
    var pan = CGSize.zero
    private let itemID: UUID?
    private let store: EditStore?

    static let zoomRange: ClosedRange<CGFloat> = 1...16

    var imageSize: CGSize { CGSize(width: image?.width ?? 0, height: image?.height ?? 0) }
    var isDirty: Bool { annotations != savedAnnotations }
    /// Edits are saved as they are made. Leaving needs a warning only when that is not working.
    var hasUnsavedEdits: Bool { store == nil ? isDirty : autosaveFailed }
    /// The part of the image on screen. Cropping needs to see everything.
    var visibleArea: CGRect { tool == .crop ? CGRect(origin: .zero, size: imageSize) : crop ?? CGRect(origin: .zero, size: imageSize) }
    var selection: ScreenshotAnnotation? { annotations.first { $0.id == selectedID } }
    var outputSize: CGSize { crop?.size ?? imageSize }
    /// The kind of annotation the style controls change.
    var styledTool: AnnotationTool { tool == .select ? selection?.tool ?? .select : tool }

    init(imageURL: URL, itemID: UUID? = nil, store: EditStore? = nil) {
        self.imageURL = imageURL
        self.itemID = itemID
        self.store = store
        let baseURL = itemID.flatMap { store?.baseURL(for: $0, imageURL: imageURL) } ?? imageURL
        // ImageIO decodes lazily. Read the file now so saving over the original
        // cannot replace the image underneath the editor.
        if let data = try? Data(contentsOf: baseURL), let source = CGImageSourceCreateWithData(data as CFData, nil) {
            image = AnnotationImageLoader.uprightImage(from: source)
            resolution = ImageResolution(source: source)
        } else {
            image = nil
            resolution = ImageResolution(scale: 1)
        }
        history.groupsByEvent = false
        history.levelsOfUndo = 60
        if let itemID, let edits = store?.edits(for: itemID, imageURL: imageURL) {
            annotations = edits.annotations
            savedAnnotations = edits.annotations
            crop = edits.crop
        }
    }

    func change(_ updated: [ScreenshotAnnotation], action: String) {
        let previous = annotations
        annotations = updated
        registerUndo(previous, action: action)
        if !updated.contains(where: { $0.id == selectedID }) { selectedID = nil }
        status = ""
    }

    func registerUndo(_ previous: [ScreenshotAnnotation], action: String) {
        history.beginUndoGrouping()
        history.registerUndo(withTarget: self) { target in target.change(previous, action: action) }
        history.setActionName(action)
        history.endUndoGrouping()
        autosave()
        objectWillChange.send()
    }

    func setCrop(_ rect: CGRect?) {
        let updated = rect.flatMap { AnnotationGeometry.normalizedCrop($0, imageSize: imageSize) }
        guard updated != crop else { return }
        let previous = crop
        crop = updated
        history.beginUndoGrouping()
        history.registerUndo(withTarget: self) { target in target.setCrop(previous) }
        history.setActionName(String(localized: "Crop"))
        history.endUndoGrouping()
        resetZoom()
        autosave()
    }

    private func autosave() {
        guard let store, let itemID else { return }
        do {
            try store.save(ImageEdits(annotations: annotations, crop: crop), for: itemID, imageURL: imageURL)
            savedAnnotations = annotations
            autosaveFailed = false
        } catch { autosaveFailed = true }
    }

    func append(_ annotation: ScreenshotAnnotation) {
        change(annotations + [annotation], action: String(localized: "Add \(annotation.tool.title)"))
        selectedID = annotation.id
    }

    func replace(_ annotation: ScreenshotAnnotation, action: String) {
        change(annotations.map { $0.id == annotation.id ? annotation : $0 }, action: action)
    }

    func deleteSelection() {
        guard let selectedID else { return }
        change(annotations.filter { $0.id != selectedID }, action: String(localized: "Delete Annotation"))
    }

    /// Continues from the highest number so removing a step never creates a duplicate.
    var nextStep: Int { (annotations.filter { $0.tool == .step }.compactMap { Int($0.text) }.max() ?? 0) + 1 }

    func newAnnotation(_ tool: AnnotationTool, points: [CGPoint]) -> ScreenshotAnnotation {
        ScreenshotAnnotation(tool: tool, points: points, color: color, strokeWidth: strokeWidth,
                             text: tool == .step ? "\(nextStep)" : "", solid: tool == .redact && solidRedaction)
    }

    /// Lays text out inside the part of the image that will be exported.
    func newText(_ text: String, at point: CGPoint, id: UUID = UUID(), color: AnnotationColor? = nil, fontSize: CGFloat? = nil) -> ScreenshotAnnotation {
        let area = visibleArea
        var annotation = ScreenshotAnnotation.text(text, at: CGPoint(x: point.x - area.minX, y: point.y - area.minY),
                                                   color: color ?? self.color, strokeWidth: strokeWidth,
                                                   fontSize: fontSize ?? self.fontSize, inside: area.size)
        annotation.id = id
        annotation.points = annotation.points.map { CGPoint(x: $0.x + area.minX, y: $0.y + area.minY) }
        return annotation
    }

    // MARK: Style

    func select(_ annotation: ScreenshotAnnotation?) {
        selectedID = annotation?.id
        guard let annotation else { return }
        // Show the selection's own style in the toolbar.
        color = annotation.color
        if annotation.tool == .text { fontSize = annotation.fontSize } else { strokeWidth = annotation.strokeWidth }
        if annotation.tool == .redact { solidRedaction = annotation.solid }
    }

    func setColor(_ value: AnnotationColor) { color = value; restyleSelection { $0.color = value } }
    func setStrokeWidth(_ value: CGFloat) { strokeWidth = value; restyleSelection { $0.strokeWidth = value } }
    func setSolidRedaction(_ value: Bool) { solidRedaction = value; restyleSelection { $0.solid = value } }
    func setFontSize(_ value: CGFloat) {
        fontSize = value
        restyleSelection { [self] in
            if $0.tool == .text, let point = $0.points.first {
                $0 = newText($0.text, at: point, id: $0.id, color: $0.color, fontSize: value)
            }
        }
    }

    private func restyleSelection(_ update: (inout ScreenshotAnnotation) -> Void) {
        guard tool == .select, var annotation = selection else { return }
        let previous = annotation
        update(&annotation)
        if annotation != previous { replace(annotation, action: String(localized: "Change Style")) }
    }

    // MARK: Zoom

    func setZoom(_ value: CGFloat) {
        zoom = min(max(value, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
        if zoom == 1 { pan = .zero }
    }
    func resetZoom() { setZoom(1) }

    // MARK: Output

    func outputImage() throws -> CGImage {
        guard let image else { throw AnnotationEditorError.unreadableImage }
        return try AnnotationRenderer.renderedImage(image, annotations: annotations, crop: crop)
    }

    func pngData() throws -> Data {
        guard let data = resolution.pngData(try outputImage()) else { throw AnnotationEditorError.renderFailed }
        return data
    }

    func copy() {
        do {
            let data = try pngData()
            NSPasteboard.general.clearContents()
            guard NSPasteboard.general.setData(data, forType: .png) else { throw AnnotationEditorError.clipboardFailed }
            status = String(localized: "Copied to clipboard")
        } catch { errorMessage = error.localizedDescription }
    }

    /// Reads the exported image, so text under a redaction is never copied.
    func copyText() {
        guard !isReadingText else { return }
        isReadingText = true
        status = String(localized: "Reading text…")
        Task {
            defer { isReadingText = false }
            do {
                let lines = try await TextRecognizer.lines(in: outputImage())
                guard !lines.isEmpty else { status = String(localized: "No text found"); return }
                NSPasteboard.general.clearContents()
                guard NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string) else {
                    throw AnnotationEditorError.clipboardFailed
                }
                status = String(localized: "Text copied to clipboard")
            } catch {
                status = ""
                errorMessage = error.localizedDescription
            }
        }
    }

    func write(to url: URL) throws {
        let data = try pngData()
        let replacesOriginal = url.standardizedFileURL.resolvingSymlinksInPath() == imageURL.standardizedFileURL.resolvingSymlinksInPath()
        if replacesOriginal, let store, let itemID { try store.preserveOriginal(for: itemID, imageURL: imageURL) }
        try data.write(to: url, options: .atomic)
        savedAnnotations = annotations
        // The file changed on purpose; keep these edits attached to it.
        if replacesOriginal { autosave() }
        autosaveFailed = false
    }

    func save(onSave: @escaping (URL) -> Void) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = String(localized: "\(imageURL.deletingPathExtension().lastPathComponent) Edited") + ".png"
        panel.canCreateDirectories = true
        panel.title = String(localized: "Save Edited Screenshot")
        let completion: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            do {
                try self.write(to: url)
                self.status = String(localized: "Saved \(url.lastPathComponent)")
                onSave(url)
            } catch { self.errorMessage = error.localizedDescription }
        }
        if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: completion) }
        else { panel.begin(completionHandler: completion) }
    }
}

struct ScreenshotEditor: View {
    @StateObject private var model: AnnotationEditorModel
    @State private var showingClearConfirmation = false
    private let onSave: (URL) -> Void
    private let onDirtyChange: (Bool) -> Void

    init(item: CaptureItem, store: EditStore, onSave: @escaping (URL) -> Void, onDirtyChange: @escaping (Bool) -> Void = { _ in }) {
        _model = StateObject(wrappedValue: AnnotationEditorModel(imageURL: item.url, itemID: item.id, store: store))
        self.onSave = onSave
        self.onDirtyChange = onDirtyChange
    }

    var body: some View {
        VStack(spacing: 0) {
            editorToolbar
            Divider()
            if model.image != nil {
                AnnotationCanvas(model: model)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView("Unable to Open Screenshot", systemImage: "photo.badge.exclamationmark",
                                       description: Text(AnnotationEditorError.unreadableImage.localizedDescription))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .windowBackgroundColor))
            }
            Divider()
            statusBar
        }
        .onAppear { onDirtyChange(model.hasUnsavedEdits) }
        .onChange(of: model.hasUnsavedEdits) { _, dirty in onDirtyChange(dirty) }
        .alert("Remove All Annotations?", isPresented: $showingClearConfirmation) {
            Button("Cancel", role: .cancel) {}
            Button("Remove All", role: .destructive) { model.change([], action: String(localized: "Clear Annotations")) }
        } message: {
            Text("The original screenshot stays intact. You can undo this change.")
        }
        .alert("Screenshot Editor", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK", role: .cancel) { model.errorMessage = nil }
        } message: { Text(model.errorMessage ?? "") }
    }

    private var statusBar: some View {
        HStack(spacing: 12) {
            if model.autosaveFailed {
                Label("Edits aren't being saved. Save a PNG to keep them.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).lineLimit(1)
            } else {
                Text(model.status.isEmpty ? model.tool.instruction : model.status)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 12)
            if model.image != nil {
                HStack(spacing: 6) {
                    Button { model.setZoom(model.zoom / 1.5) } label: { Image(systemName: "minus.magnifyingglass") }
                        .disabled(model.zoom <= 1)
                        .keyboardShortcut("-", modifiers: .command)
                        .help("Zoom out (⌘−)").accessibilityLabel("Zoom out")
                    Button { model.resetZoom() } label: {
                        Text(model.zoom == 1 ? String(localized: "Fit") : Double(model.zoom).formatted(FloatingPointFormatStyle<Double>.Percent().precision(.fractionLength(0))))
                            .monospacedDigit().frame(minWidth: 38)
                    }
                    .keyboardShortcut("0", modifiers: .command)
                    .help("Fit in window (⌘0)")
                    Button { model.setZoom(model.zoom * 1.5) } label: { Image(systemName: "plus.magnifyingglass") }
                        .disabled(model.zoom >= AnnotationEditorModel.zoomRange.upperBound)
                        .keyboardShortcut("=", modifiers: .command)
                        .help("Zoom in (⌘+)").accessibilityLabel("Zoom in")
                }
                .buttonStyle(.plain)
                Text(verbatim: pixelSizeText(Int(model.outputSize.width), Int(model.outputSize.height)))
                    .monospacedDigit()
                    .fixedSize()
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .frame(height: 30)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var editorToolbar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 2) {
                ForEach(AnnotationTool.allCases) { tool in
                    Button { model.tool = tool } label: {
                        Image(systemName: tool.symbol)
                            .font(.system(size: 14, weight: .medium))
                            .frame(width: 30, height: 29)
                            .foregroundStyle(model.tool == tool ? Color.accentColor : Color.primary)
                            .background(model.tool == tool ? Color.accentColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("\(tool.title) (\(String(tool.key).uppercased()))")
                    .accessibilityLabel(tool.title)
                    .accessibilityAddTraits(model.tool == tool ? .isSelected : [])
                }
                Divider().frame(height: 20).padding(.horizontal, 5)
                Button { model.history.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                    .disabled(!model.history.canUndo)
                    .help("Undo (⌘Z)")
                    .accessibilityLabel("Undo")
                Button { model.history.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                    .disabled(!model.history.canRedo)
                    .help("Redo (⇧⌘Z)")
                    .accessibilityLabel("Redo")
                Button { showingClearConfirmation = true } label: { Image(systemName: "trash") }
                    .disabled(model.annotations.isEmpty)
                    .help("Remove all annotations")
                    .accessibilityLabel("Remove all annotations")
                Spacer(minLength: 8)
                Button { model.copyText() } label: { Image(systemName: "text.viewfinder") }
                    .disabled(model.image == nil || model.isReadingText)
                    .help("Copy the text in this screenshot")
                    .accessibilityLabel("Copy text from screenshot")
                Button { model.copy() } label: { Label("Copy", systemImage: "doc.on.doc") }
                    .disabled(model.image == nil)
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                    .help("Copy the edited image (⇧⌘C)")
                Button {
                    model.save { url in
                        onDirtyChange(false)
                        onSave(url)
                    }
                } label: { Label("Save PNG", systemImage: "square.and.arrow.down") }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.image == nil)
                    .keyboardShortcut("s", modifiers: .command)
                    .help("Save the edited image (⌘S)")
            }
            HStack(spacing: 8) {
                if model.tool == .crop { cropControls } else { styleControls }
                Spacer(minLength: 0)
            }
            .frame(height: 24)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    @ViewBuilder private var cropControls: some View {
        Button("Done") { model.tool = .select }
        Button("Reset Crop") { model.setCrop(nil) }.disabled(model.crop == nil)
    }

    @ViewBuilder private var styleControls: some View {
        ForEach(AnnotationColor.palette) { color in
            Button { model.setColor(color) } label: {
                Circle()
                    .fill(color.swiftUIColor)
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.18), lineWidth: 1))
                    .frame(width: 17, height: 17)
                    .padding(3)
                    .overlay(Circle().strokeBorder(model.color == color ? Color.primary.opacity(0.7) : .clear, lineWidth: 1.5))
            }
            .buttonStyle(.plain)
            .help(color.localizedName)
            .accessibilityLabel("\(color.localizedName) ink")
            .accessibilityAddTraits(model.color == color ? .isSelected : [])
        }
        Divider().frame(height: 18).padding(.horizontal, 4)
        if model.tool == .text {
            TextField("Text to place", text: $model.textToPlace)
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 100, maxWidth: 250)
                .accessibilityLabel("Annotation text")
        }
        switch model.styledTool {
        case .text:
            Picker("Size", selection: Binding(get: { model.fontSize }, set: { model.setFontSize($0) })) {
                Text("Small").tag(CGFloat(28))
                Text("Medium").tag(CGFloat(52))
                Text("Large").tag(CGFloat(80))
                Text("Extra Large").tag(CGFloat(120))
                // Text that had to shrink to fit keeps its own size.
                if ![28, 52, 80, 120].contains(model.fontSize) { Text("Fitted").tag(model.fontSize) }
            }
            .fixedSize()
        case .redact:
            Picker("Style", selection: Binding(get: { model.solidRedaction }, set: { model.setSolidRedaction($0) })) {
                Text("Pixelate").tag(false)
                Text("Solid").tag(true)
            }
            .fixedSize()
        default:
            Picker("Stroke", selection: Binding(get: { model.strokeWidth }, set: { model.setStrokeWidth($0) })) {
                Text("Fine").tag(CGFloat(3))
                Text("Regular").tag(CGFloat(6))
                Text("Bold").tag(CGFloat(12))
                Text("Heavy").tag(CGFloat(20))
            }
            .fixedSize()
        }
    }
}

import AppKit
import SwiftUI

/// A small preview shown after a capture so the user can act on it without leaving
/// the app they are in. The window exists only while it is on screen.
@MainActor
final class CaptureThumbnail {
    private unowned let model: AppModel
    private var panel: NSPanel?
    private var dismissal: Task<Void, Never>?
    private static let duration: Duration = .seconds(8)

    init(model: AppModel) { self.model = model }

    func show(_ item: CaptureItem) {
        dismiss()
        let view = CaptureThumbnailView(item: item, model: model, isHovering: { [weak self] in $0 ? self?.dismissal?.cancel() : self?.scheduleDismissal() },
                                        close: { [weak self] in self?.dismiss() })
        let content = ClickThroughHostingView(rootView: view)
        content.setFrameSize(content.fittingSize)
        let panel = NSPanel(contentRect: content.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = String(localized: "Screenroom capture")
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.contentView = content
        let screens = NSScreen.screens
        let screen = CaptureGeometry.displayIndex(under: NSEvent.mouseLocation, frames: screens.map(\.frame)).map { screens[$0] } ?? NSScreen.main
        if let area = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: area.maxX - panel.frame.width - 20, y: area.minY + 20))
        }
        self.panel = panel
        // Never activate Screenroom here: the user's own app must keep focus.
        panel.orderFrontRegardless()
        scheduleDismissal()
    }

    func dismiss() {
        dismissal?.cancel()
        panel?.close()
        panel = nil
    }

    private func scheduleDismissal() {
        dismissal?.cancel()
        dismissal = Task { [weak self] in
            do { try await Task.sleep(for: Self.duration) } catch { return }
            self?.dismiss()
        }
    }

    private final class ClickThroughHostingView: NSHostingView<CaptureThumbnailView> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
}

private struct CaptureThumbnailView: View {
    let item: CaptureItem
    let model: AppModel
    let isHovering: (Bool) -> Void
    let close: () -> Void
    @State private var image: NSImage?
    @State private var copied = false

    var body: some View {
        VStack(spacing: 0) {
            Button { close(); model.openFromThumbnail(item) } label: {
                ZStack {
                    ScreenroomStyle.preview
                    if let image { Image(nsImage: image).resizable().scaledToFit().padding(6) }
                    if item.kind == .recording {
                        Image(systemName: "play.fill").foregroundStyle(.white).padding(11).background(.black.opacity(0.55), in: Circle())
                    }
                }
                .frame(width: 232, height: 138)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onDrag { model.dragProvider(for: item) }
            .help(item.kind == .screenshot ? "Click to annotate, or drag into another app" : "Click to play, or drag into another app")
            .accessibilityLabel("Open \(item.kind.title): \(item.title)")
            Divider()
            HStack(spacing: 4) {
                action(copied ? "checkmark" : "doc.on.doc", "Copy") {
                    model.copy([item])
                    copied = true
                }
                action(item.kind == .screenshot ? "pencil.tip.crop.circle" : "play.rectangle", item.kind == .screenshot ? "Annotate" : "Open") {
                    close()
                    model.openFromThumbnail(item)
                }
                action("folder", "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                action("trash", "Move to Trash") { close(); model.moveToTrash([item]) }
                Spacer(minLength: 0)
                action("xmark", "Close", perform: close)
            }
            .padding(6)
        }
        .frame(width: 232)
        .background(ScreenroomStyle.card)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(ScreenroomStyle.hairline, lineWidth: 1))
        .onHover(perform: isHovering)
        .task { image = await Thumbnails.image(for: item, edits: model.library.edits) }
    }

    private func action(_ symbol: String, _ title: LocalizedStringKey, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Image(systemName: symbol).font(.system(size: 13)).frame(width: 30, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
    }
}

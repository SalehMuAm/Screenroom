import AppKit
import SwiftUI

enum ScreenroomStyle {
    static let accent = dynamic(light: (0.79, 0.30, 0.21), dark: (0.90, 0.42, 0.32))
    static let ink = Color(red: 0.15, green: 0.17, blue: 0.17)
    static let canvas = dynamic(light: (0.965, 0.958, 0.943), dark: (0.125, 0.128, 0.130))
    static let sidebar = dynamic(light: (0.94, 0.936, 0.923), dark: (0.105, 0.108, 0.110))
    static let card = dynamic(light: (1, 1, 1), dark: (0.175, 0.180, 0.184))
    static let topBar = dynamic(light: (0.985, 0.981, 0.974), dark: (0.150, 0.154, 0.157))
    /// Sits behind capture previews.
    static let preview = dynamic(light: (0.88, 0.88, 0.86), dark: (0.235, 0.240, 0.243))
    static let hairline = Color.primary.opacity(0.1)

    /// Letter spacing for display text. Arabic letters join, so spacing would break words apart.
    static func tracking(_ value: CGFloat) -> CGFloat { joinsLetters ? 0 : value }
    private static let joinsLetters = Bundle.main.preferredLocalizations.first
        .map { Locale.Language(identifier: $0).script == .arabic } ?? false

    private static func dynamic(light: (CGFloat, CGFloat, CGFloat), dark: (CGFloat, CGFloat, CGFloat)) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let (red, green, blue) = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
        })
    }
}

struct WorkspaceView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(spacing: 0) {
                topBar
                Divider()
                if let item = model.selectedItem {
                    if item.kind == .screenshot {
                        ScreenshotEditor(item: item, store: model.library.edits, onSave: model.didSaveEdit, onDirtyChange: { model.editorIsDirty = $0 })
                            .id(item.id)
                    } else {
                        RecordingPreview(item: item, model: model)
                    }
                } else if model.page == .capture {
                    CapturePanel(model: model)
                } else {
                    LibraryView(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(ScreenroomStyle.canvas)
        }
        .tint(ScreenroomStyle.accent)
        .dropDestination(for: URL.self) { urls, _ in model.openDropped(urls) }
        .sheet(isPresented: $model.showingSettings) { SettingsSheet(model: model) }
        .alert("Screenroom", isPresented: Binding(
            get: { model.errorMessage != nil || model.library.persistenceError != nil },
            set: { if !$0 { model.errorMessage = nil; model.library.persistenceError = nil } }
        )) {
            Button("OK", role: .cancel) { model.errorMessage = nil; model.library.persistenceError = nil }
            if model.needsMicrophoneHelp {
                Button("Open Microphone Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
                    model.errorMessage = nil
                }
            } else if model.errorMessage != nil && model.capture.needsPermissionHelp {
                Button("Open Screen Recording Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
                    model.errorMessage = nil
                }
                Button("Quit Screenroom") {
                    model.errorMessage = nil
                    NSApp.terminate(nil)
                }
            }
        } message: {
            Text(model.errorMessage ?? model.library.persistenceError ?? "")
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "viewfinder")
                    .font(.system(size: 23, weight: .medium))
                    .foregroundStyle(ScreenroomStyle.accent)
                Text("Screenroom").font(.system(size: 18, weight: .semibold, design: .rounded))
            }
            .padding(.top, 42)
            .padding(.bottom, 35)
            .padding(.horizontal, 22)

            Text("WORKSPACE")
                .font(.system(size: 10, weight: .semibold))
                .tracking(ScreenroomStyle.tracking(1.6))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 24)
                .padding(.bottom, 10)

            navigationButton("Capture", symbol: "viewfinder", page: .capture)
            navigationButton("Library", symbol: "square.stack", page: .library)

            Spacer()

            if model.isRecording || model.capture.state == .stopping {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Circle().fill(.red).frame(width: 7, height: 7)
                        Text(model.isRecording ? "Recording" : "Saving…").font(.system(size: 12, weight: .medium))
                        Spacer()
                        if let start = model.capture.startedAt {
                            Text(start, style: .timer).font(.system(size: 12, design: .monospaced))
                        }
                    }
                    Button { model.capture.stopRecording() } label: {
                        Label("Stop & save", systemImage: "stop.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.isRecording)
                }
                .padding(14)
                .background(ScreenroomStyle.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                .padding(12)
            }

            VStack(alignment: .leading, spacing: 16) {
                Button { model.openImage() } label: {
                    Label("Open image…", systemImage: "folder").font(.system(size: 12))
                }
                .buttonStyle(.plain)
                .disabled(model.busy)
                Button { model.showingSettings = true } label: {
                    Label("Settings", systemImage: "slider.horizontal.3").font(.system(size: 12))
                }
                .buttonStyle(.plain)
                Divider()
                HStack(spacing: 6) {
                    Circle().fill(Color(red: 0.32, green: 0.48, blue: 0.37)).frame(width: 5, height: 5)
                    Text("Local. Private. Yours.").font(.system(size: 10))
                }.foregroundStyle(.secondary)
            }
            .padding(22)
        }
        .frame(width: 196)
        .background(ScreenroomStyle.sidebar)
    }

    private func navigationButton(_ title: LocalizedStringKey, symbol: String, page: WorkspacePage) -> some View {
        Button { navigate { model.selectedItem = nil; model.page = page; model.notice = nil } } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 15)).frame(width: 20)
                Text(title).font(.system(size: 13, weight: .medium))
                Spacer()
                if page == .library {
                    Text("\(model.library.items.count)").font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 13).padding(.vertical, 11)
            .background(model.page == page ? ScreenroomStyle.card : .clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
        .padding(.bottom, 4)
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            if model.selectedItem != nil {
                Button { navigate { model.selectedItem = nil } } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(.plain)
                    .help("Back to library")
                    .accessibilityLabel("Back to library")
                Text(model.selectedItem?.kind == .screenshot ? "Quick edit" : "Recording preview")
                    .font(.system(size: 13, weight: .medium))
            } else {
                Text(model.page == .capture ? "New capture" : "Your library").font(.system(size: 13, weight: .medium))
            }
            Spacer()
            if let notice = model.notice {
                Label(notice, systemImage: "checkmark.circle")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                Text("A little less friction. A lot more clarity.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            if let item = model.selectedItem {
                Button { NSWorkspace.shared.activateFileViewerSelecting([item.url]) } label: {
                    Image(systemName: "folder")
                }
                .help("Show in Finder").accessibilityLabel("Show in Finder")
            }
        }
        .padding(.horizontal, 24)
        .frame(height: 58)
        .background(ScreenroomStyle.topBar)
    }

    private func navigate(_ action: @escaping () -> Void) {
        guard model.confirmLeavingEditor() else { return }
        model.editorIsDirty = false
        action()
    }
}

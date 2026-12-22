import SwiftUI

@main
enum Launcher {
    static func main() {
        // macOS mirrors the layout only when the whole system runs in a right-to-left
        // language. This also covers choosing one for Screenroom alone. It lasts for
        // this launch and has no effect in left-to-right languages.
        let defaults = UserDefaults.standard
        var arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        arguments["AppleTextDirection"] = true
        defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
        ScreenroomApp.main()
    }
}

struct ScreenroomApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("Screenroom", id: "main") {
            WorkspaceView(model: model)
                .frame(minWidth: 920, minHeight: 640)
                .background(WindowAccessor { window in
                    model.mainWindow = window
                    window.title = "Screenroom"
                    window.isReleasedWhenClosed = false
                    RoomWindow.prepare(window)
                    window.setFrameAutosaveName("Screenroom.Main")
                    delegate.hideWindowIfLaunchedAtLogin(window)
                })
        }
        .defaultSize(width: 1100, height: 760)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Screenshot") { model.takeScreenshot() }
                    .disabled(!model.canTakeScreenshot)
                Button(model.isRecording ? "Stop Recording" : "New Recording") { model.toggleRecording() }
                    .disabled(model.isTakingScreenshot || model.capture.state == .stopping)
                Divider()
                Button("Open Image…") { model.openImage() }
                    .keyboardShortcut("o", modifiers: .command)
                    .disabled(model.busy)
                Button("Open Image from Clipboard") { model.pasteImage() }
                    .keyboardShortcut("v", modifiers: [.command, .shift])
                    .disabled(model.busy)
            }
            CommandGroup(before: .toolbar) {
                Button("Edit or Trim Capture") { model.editRequests.send() }
                    .keyboardShortcut("e", modifiers: .command)
                    .disabled(model.selectedItem == nil)
                Button("Back to Library") { model.closeCapture() }
                    .keyboardShortcut("l", modifiers: .command)
                    .disabled(model.selectedItem == nil)
                Toggle("Always Show Controls", isOn: Binding(get: { model.alwaysShowsControls }, set: { model.alwaysShowsControls = $0 }))
                    .keyboardShortcut("t", modifiers: [.command, .option])
                Divider()
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { model.showMainWindow(); model.showingSettings = true }
                    .keyboardShortcut(",", modifiers: .command)
            }
        }

        MenuBarExtra {
            MenuBarContent(model: model)
        } label: {
            // The menu bar icon exists however the app starts, so the parts that must
            // work without a window are connected here.
            MenuBarLabel(clock: model.clock) { openWindow in
                delegate.model = model
                model.openMainWindow = {
                    delegate.windowRequested()
                    openWindow(id: "main")
                }
            }
        }
    }
}

private struct MenuBarLabel: View {
    @ObservedObject var clock: RecordingClock
    let onReady: (OpenWindowAction) -> Void
    @Environment(\.openWindow) private var openWindow

    /// The menu bar redraws template symbols in its own color; opt out so this stays red.
    private static let recordingIcon: NSImage = {
        let symbol = NSImage(systemSymbolName: "record.circle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 15, weight: .semibold).applying(.init(paletteColors: [.white, .systemRed])))
        let image = symbol ?? NSImage()
        image.isTemplate = false
        return image
    }()

    var body: some View {
        icon.onAppear { onReady(openWindow) }
    }

    @ViewBuilder private var icon: some View {
        if let elapsed = clock.elapsed {
            HStack(spacing: 4) {
                Image(nsImage: Self.recordingIcon)
                Text(verbatim: elapsed).monospacedDigit()
            }
            .accessibilityLabel("Screenroom is recording")
        } else {
            Image(systemName: "rectangle.dashed").accessibilityLabel("Screenroom")
        }
    }
}

struct WindowAccessor: NSViewRepresentable {
    var onWindow: (NSWindow) -> Void
    func makeNSView(context: Context) -> NSView {
        let view = WindowReader()
        view.onWindow = onWindow
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
    private final class WindowReader: NSView {
        var onWindow: ((NSWindow) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { onWindow?(window) }
        }
    }
}

private struct MenuBarContent: View {
    @ObservedObject var model: AppModel
    var body: some View {
        if model.isRecording {
            Text("Recording in progress")
            Button("Stop & Save Recording    \(model.shortcuts[.recording].displayLabel)") { model.toggleRecording() }
            Divider()
        } else if model.capture.isBusy {
            Text(model.capture.state == .stopping ? "Saving recording…" : "Preparing capture…")
            if model.capture.state == .choosing {
                Button("Cancel Capture") { model.capture.cancelSelection() }
            }
            Divider()
        }
        Button("Take Screenshot    \(model.shortcuts[.screenshot].displayLabel)") { model.takeScreenshot() }.disabled(!model.canTakeScreenshot)
        Button("Start Recording    \(model.shortcuts[.recording].displayLabel)") { model.startRecording() }.disabled(model.busy)
        Divider()
        Button("Open Screenroom") { model.showMainWindow() }
        Button("Open Screenshots Folder") { model.revealFolder(for: .screenshot) }
        Button("Open Recordings Folder") { model.revealFolder(for: .recording) }
        Divider()
        Button("Quit Screenroom") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}

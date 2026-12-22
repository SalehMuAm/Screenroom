import AppKit
import SwiftUI

/// The window is always one of two places: the wall of captures, or the room showing one.
struct WorkspaceView: View {
    @ObservedObject var model: AppModel
    @State private var buttonsAreOnRight = false

    var body: some View {
        ZStack {
            if let item = model.selectedItem {
                RoomView(item: item, model: model).transition(.opacity)
            } else {
                HomeView(model: model).transition(.opacity)
            }
            Toast(text: model.notice) { model.notice = nil }
                .frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, Booth.height + 36)
        }
        .animation(.easeInOut(duration: 0.25), value: model.selectedItem == nil)
        .environment(\.windowButtonsAreOnRight, buttonsAreOnRight)
        .background(WindowAccessor { window in
            DispatchQueue.main.async { buttonsAreOnRight = RoomWindow.buttonsAreOnRight(in: window) }
        })
        // The title bar is part of the room, not a strip above it.
        .ignoresSafeArea()
        .tint(ScreenroomStyle.lamp)
        .preferredColorScheme(.dark)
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
}

@MainActor
enum RoomWindow {
    static func buttonsAreOnRight(in window: NSWindow) -> Bool {
        guard let button = window.standardWindowButton(.closeButton) else { return false }
        return button.convert(button.bounds, to: nil).midX > window.frame.width / 2
    }

    static func prepare(_ window: NSWindow) {
        // Alerts and menus should match the room.
        window.appearance = NSAppearance(named: .darkAqua)
        // An empty toolbar lowers the window's buttons to line up with the bar beside them.
        // In full screen it would only cover the top of the capture.
        window.toolbarStyle = .unified
        window.toolbar = NSToolbar()
        let center = NotificationCenter.default
        center.addObserver(forName: NSWindow.willEnterFullScreenNotification, object: window, queue: .main) { [weak window] _ in
            MainActor.assumeIsolated { window?.toolbar = nil }
        }
        center.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main) { [weak window] _ in
            MainActor.assumeIsolated { window?.toolbar = NSToolbar() }
        }
    }
}

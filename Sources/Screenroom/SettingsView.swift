import AppKit
import ServiceManagement
import SwiftUI

struct SettingsSheet: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                Text("Settings").font(ScreenroomStyle.display(34)).foregroundStyle(ScreenroomStyle.ink)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).buttonStyle(LampButtonStyle())
            }
            .padding(.horizontal, 4)
            Form {
                Section("General") { LoginItemToggle() }
                Section("After a capture") {
                    Picker("From a shortcut or the menu bar", selection: $model.afterCapture) {
                        Text("Show a thumbnail").tag(AfterCapture.thumbnail)
                        Text("Open Screenroom").tag(AfterCapture.openApp)
                    }
                    Toggle("Copy screenshots to the clipboard", isOn: $model.copiesScreenshots)
                    note("The thumbnail lets you copy, open, or drag a capture without leaving your app.")
                }
                Section("Viewing") {
                    Toggle("Always show controls", isOn: $model.alwaysShowsControls)
                    note("Otherwise only the capture is shown, and the controls appear when the pointer nears the top, side, or bottom.")
                }
                Section("Recording") {
                    Picker("Frame rate", selection: $model.framesPerSecond) {
                        Text("\(30) fps · smaller files").tag(30)
                        Text("\(60) fps · smoother motion").tag(60)
                    }
                    Picker("Countdown", selection: $model.countdown) {
                        Text("None").tag(0)
                        ForEach([3, 5, 10], id: \.self) { Text("\($0) seconds").tag($0) }
                    }
                    Toggle("Show mouse clicks", isOn: $model.showsClicks)
                    Toggle("Include system audio", isOn: $model.systemAudio)
                    note("Records sound from the selected apps or display.")
                    Toggle("Include microphone", isOn: $model.microphone)
                    MicrophonePicker(model: model).disabled(!model.microphone)
                    note("Records your voice. The microphone is only used while a recording is running.")
                }
                Section("Global shortcuts") {
                    ShortcutRow(title: "Take screenshot", action: .screenshot, model: model)
                    ShortcutRow(title: "Start / stop recording", action: .recording, model: model)
                    if !model.shortcuts.areDefault {
                        Button("Restore Default Shortcuts") { model.resetShortcuts() }
                    }
                    note("Available while Screenroom is running. Close its window to keep it in the menu bar.")
                    if !model.shortcutsAvailable {
                        Text("A shortcut is in use by another app. Choose a different one, or use the menu bar.")
                            .font(.caption).foregroundStyle(.orange)
                    }
                }
                Section("Saved on your Mac") {
                    FolderRow(title: "Screenshots", kind: .screenshot, model: model)
                    FolderRow(title: "Recordings", kind: .recording, model: model)
                    note("Captures you already have stay where they are.")
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .disabled(model.busy)
        }
        .padding(24)
        .frame(width: 540, height: 660)
        .background(ScreenroomStyle.wall)
        .tint(ScreenroomStyle.lamp)
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary)
    }
}

private struct LoginItemToggle: View {
    @State private var status = SMAppService.mainApp.status
    @State private var error: String?

    var body: some View {
        Toggle("Open at login", isOn: Binding(get: { status == .enabled || status == .requiresApproval }, set: update))
        if status == .requiresApproval {
            HStack {
                Text("Allow Screenroom in Login Items to finish.").font(.caption).foregroundStyle(.orange)
                Spacer()
                Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
            }
        }
        if let error { Text(error).font(.caption).foregroundStyle(.orange) }
    }

    private func update(_ enabled: Bool) {
        error = nil
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch { self.error = error.localizedDescription }
        status = SMAppService.mainApp.status
    }
}

private struct FolderRow: View {
    let title: LocalizedStringKey
    let kind: CaptureKind
    @ObservedObject var model: AppModel

    var body: some View {
        LabeledContent {
            HStack {
                if model.library.customFolder(for: kind) != nil {
                    Button("Reset") { model.library.setFolder(nil, for: kind); model.refreshRecordingStorage() }
                }
                Button("Change…") { model.chooseFolder(for: kind) }
                Button { model.revealFolder(for: kind) } label: { Image(systemName: "folder") }
                    .help("Show in Finder").accessibilityLabel("Show in Finder")
            }
        } label: {
            Text(title)
            Text(verbatim: path.leftToRight).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(path)
        }
    }

    private var path: String {
        let url = model.library.customFolder(for: kind) ?? (try? model.library.directory(for: kind))
        return (url?.path as NSString?)?.abbreviatingWithTildeInPath ?? ""
    }
}

private struct ShortcutRow: View {
    let title: LocalizedStringKey
    let action: ShortcutAction
    @ObservedObject var model: AppModel
    @State private var monitor: Any?
    @State private var problem: LocalizedStringKey?

    var body: some View {
        LabeledContent(title) {
            Button { monitor == nil ? listen() : stop() } label: {
                Text(monitor == nil ? "\(model.shortcuts[action].displayLabel)" : "Press new keys…").frame(minWidth: 110)
            }
            .help("Click, then press the keys you want. Press Esc to cancel.")
            .accessibilityHint("Click, then press the keys you want. Press Esc to cancel.")
        }
        .onDisappear(perform: stop)
        if let problem { Text(problem).font(.caption).foregroundStyle(.orange) }
    }

    private func listen() {
        problem = nil
        model.pauseShortcuts(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { event in
            // Clicking elsewhere cancels, and the click still does its job.
            guard event.type == .keyDown else { DispatchQueue.main.async(execute: stop); return event }
            if event.keyCode == 53, event.modifierFlags.intersection([.command, .option, .control]).isEmpty { stop(); return nil }
            guard let shortcut = KeyShortcut(keyCode: event.keyCode, flags: event.modifierFlags) else {
                problem = "Include Command, Control, or Option."
                return nil
            }
            if model.setShortcut(shortcut, for: action) { problem = nil; stop() }
            else { problem = "That shortcut is already in use. Try another one." }
            return nil
        }
    }

    private func stop() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        model.pauseShortcuts(false)
    }
}

struct MicrophonePicker: View {
    @ObservedObject var model: AppModel
    var body: some View {
        Picker("Microphone", selection: Binding(
            get: { model.activeMicrophone?.id ?? "" },
            set: { model.microphoneDeviceID = $0 }
        )) {
            if model.microphones.isEmpty { Text("No microphone connected").tag("") }
            ForEach(model.microphones) { Text($0.name).tag($0.id) }
        }
    }
}

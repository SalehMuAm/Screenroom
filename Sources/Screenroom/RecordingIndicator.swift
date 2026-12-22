import AppKit
import Combine
import SwiftUI

/// Floating recording controls. The main window is hidden while recording, so
/// this panel is what shows that a recording is running and how to end it.
@MainActor
final class RecordingIndicator {
    private let capture: CaptureService
    private var panel: NSPanel?
    private var subscription: AnyCancellable?

    init(capture: CaptureService) {
        self.capture = capture
        subscription = capture.$state.removeDuplicates().sink { [weak self] state in
            guard let self else { return }
            switch state {
            case .starting where self.capture.isRecordingOperation: show()
            case .recording, .stopping: break
            default: panel?.orderOut(nil)
            }
        }
    }

    /// Creates the panel's window before the capture filter is built. ScreenCaptureKit
    /// can only exclude Screenroom from a video if it already owns a window.
    func prepare() {
        guard panel == nil else { return }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 280, height: 48),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "Screenroom recording"
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isMovableByWindowBackground = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.contentView = ClickThroughHostingView(rootView: RecordingIndicatorView(capture: capture))
        self.panel = panel
    }

    private func show() {
        prepare()
        guard let panel else { return }
        let screen = NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == capture.recordingDisplayID
        } ?? NSScreen.main
        if let area = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: area.midX - panel.frame.width / 2, y: area.minY + 24))
        }
        // Never activate Screenroom here: the captured app must keep focus.
        panel.orderFrontRegardless()
    }

    /// Lets Stop work on the first click even though another app is active.
    private final class ClickThroughHostingView: NSHostingView<RecordingIndicatorView> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
}

private struct RecordingIndicatorView: View {
    @ObservedObject var capture: CaptureService

    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(.red).frame(width: 10, height: 10)
                .opacity(capture.state == .recording ? 1 : 0.45)
                .accessibilityHidden(true)
            if capture.state == .recording, let start = capture.startedAt {
                Text("REC").font(.system(size: 12, weight: .bold))
                Text(start, style: .timer).font(.system(size: 13, weight: .medium).monospacedDigit())
                    .lineLimit(1)
            } else {
                Text(capture.state == .stopping ? "Saving…" : "Starting…").font(.system(size: 13, weight: .medium))
            }
            if capture.recordsMicrophone {
                Image(systemName: "mic.fill").font(.system(size: 12))
                    .help("Microphone is being recorded")
                    .accessibilityLabel("Microphone is being recorded")
            }
            Spacer(minLength: 0)
            Button { capture.stopRecording() } label: {
                Label("Stop", systemImage: "stop.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .fixedSize()
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(.red, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(capture.state == .stopping)
            .help("Stop and save (⇧⌘7)")
            .accessibilityLabel("Stop and save recording")
        }
        .foregroundStyle(.white)
        .padding(.leading, 18).padding(.trailing, 9)
        .frame(width: 280, height: 48)
        .background(ScreenroomStyle.ink, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 1))
        .environment(\.colorScheme, .dark)
    }
}

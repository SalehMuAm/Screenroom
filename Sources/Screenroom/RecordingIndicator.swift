import AppKit
import Combine
import SwiftUI

/// Floating recording controls. The main window is hidden while recording, so
/// this panel is what shows that a recording is running and how to end it.
@MainActor
final class RecordingIndicator {
    private unowned let model: AppModel
    private var capture: CaptureService { model.capture }
    private var panel: NSPanel?
    private var subscriptions: Set<AnyCancellable> = []

    init(model: AppModel) {
        self.model = model
        // The state stays at choosing during a countdown, so follow it separately.
        model.capture.$countdownRemaining.map { $0 != nil }.removeDuplicates().sink { [weak self] isCounting in
            if isCounting { self?.show() }
        }.store(in: &subscriptions)
        model.capture.$state.removeDuplicates().sink { [weak self] state in
            guard let self else { return }
            switch state {
            case .starting where self.capture.isRecordingOperation: show()
            case .recording, .stopping: break
            default: panel?.orderOut(nil)
            }
        }.store(in: &subscriptions)
    }

    /// Creates the panel's window before the capture filter is built. ScreenCaptureKit
    /// can only exclude Screenroom from a video if it already owns a window.
    func prepare() {
        guard panel == nil else { return }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 240, height: 48),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = String(localized: "Screenroom is recording")
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isMovableByWindowBackground = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.contentView = ClickThroughHostingView(rootView: RecordingIndicatorView(capture: capture, model: model))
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

/// Ticks once a second for the menu bar, and only while a recording runs. It is separate
/// from AppModel so the rest of the interface is not redrawn every second.
@MainActor
final class RecordingClock: ObservableObject {
    @Published private(set) var elapsed: String?
    private var subscription: AnyCancellable?
    private var timer: AnyCancellable?

    init(capture: CaptureService) {
        subscription = capture.$startedAt.removeDuplicates().sink { [weak self] start in
            guard let self else { return }
            timer = nil
            elapsed = start.map { _ in Self.format(0) }
            guard let start else { return }
            timer = Timer.publish(every: 1, tolerance: 0.1, on: .main, in: .common).autoconnect().sink { [weak self] now in
                self?.elapsed = Self.format(now.timeIntervalSince(start))
            }
        }
    }

    nonisolated static func format(_ interval: TimeInterval) -> String {
        let seconds = max(0, Int(interval.rounded()))
        let (hours, minutes) = (seconds / 3600, seconds / 60 % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", locale: .current, hours, minutes, seconds % 60) : String(format: "%d:%02d", locale: .current, minutes, seconds % 60)
    }
}

private struct RecordingIndicatorView: View {
    @ObservedObject var capture: CaptureService
    let model: AppModel
    private var isCounting: Bool { capture.countdownRemaining != nil }

    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(ScreenroomStyle.recording).frame(width: 10, height: 10)
                .opacity(capture.state == .recording ? 1 : 0.45)
                .accessibilityHidden(true)
            if capture.state == .recording, let start = capture.startedAt {
                Text(start, style: .timer).font(ScreenroomStyle.display(24)).monospacedDigit()
                    .lineLimit(1)
            } else if let seconds = capture.countdownRemaining {
                Text("Starting in \(seconds)").font(.system(size: 13, weight: .medium).monospacedDigit())
                    .contentTransition(.numericText(countsDown: true))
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
                Label(isCounting ? "Cancel" : "Stop", systemImage: isCounting ? "xmark" : "stop.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .fixedSize()
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .foregroundStyle(ScreenroomStyle.onLamp)
                    .background(ScreenroomStyle.recording, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(capture.state == .stopping)
            .help(isCounting ? Text("Cancel") : Text("Stop and save (\(model.shortcuts[.recording].displayLabel))"))
            .accessibilityLabel(isCounting ? "Cancel recording" : "Stop and save recording")
        }
        .foregroundStyle(ScreenroomStyle.ink)
        .padding(.leading, 18).padding(.trailing, 9)
        .frame(width: 240, height: 48)
        .background(ScreenroomStyle.booth, in: Capsule())
        .overlay(Capsule().strokeBorder(ScreenroomStyle.hairline, lineWidth: 1))
        .environment(\.colorScheme, .dark)
    }
}

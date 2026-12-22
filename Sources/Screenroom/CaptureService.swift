import AppKit
import AVFoundation
import Combine
import ScreenCaptureKit
import UniformTypeIdentifiers
import ImageIO

enum CaptureState: Equatable {
    case idle, choosing, starting, recording, stopping
}

private enum CaptureError: LocalizedError {
    case busy, noDisplay, invalidSelection, cannotSaveImage, fileExists, recordingTimedOut, recordingTooShort

    var errorDescription: String? {
        switch self {
        case .busy: return String(localized: "Finish the current capture before starting another.")
        case .noDisplay: return String(localized: "That display is no longer available. Choose another display.")
        case .invalidSelection: return String(localized: "Select a larger area to capture.")
        case .cannotSaveImage: return String(localized: "The screenshot could not be saved.")
        case .fileExists: return String(localized: "A recording already exists at this destination. Choose a different filename.")
        case .recordingTimedOut: return String(localized: "macOS did not finish the recording in time. Any incomplete file has been kept in your capture folder.")
        case .recordingTooShort: return String(localized: "The recording ended before a video could be saved. Try recording for a little longer.")
        }
    }
}

/// Uses Apple's capture and hardware-backed file recording pipeline without copying frames into app memory.
@MainActor
final class CaptureService: NSObject, ObservableObject {
    @Published private(set) var state: CaptureState = .idle
    @Published private(set) var startedAt: Date?
    @Published private(set) var needsPermissionHelp = false
    @Published private(set) var recordsMicrophone = false
    /// Seconds left before a recording starts; nil when no countdown is running.
    @Published private(set) var countdownRemaining: Int?
    private(set) var isRecordingOperation = false
    private(set) var recordingDisplayID: CGDirectDisplayID?
    @Published var errorMessage: String?
    var onRecordingFinished: ((URL) -> Void)?
    /// Called for a playable file left behind by a recording that failed.
    var onRecordingRecovered: ((URL) -> Void)?
    /// The service that shares the system picker with this one. Screenshots use their own
    /// service so they can be taken while a recording runs.
    weak var peer: CaptureService?
    var isBusy: Bool { state != .idle }

    private var stream: SCStream?
    private var recordingOutput: SCRecordingOutput?
    private var streamOutput: RecordingStreamOutput?
    private var streamLifecycle: RecordingStreamLifecycle?
    private var recordingURL: URL?
    private var recentlyFinishedStreamID: ObjectIdentifier?
    private var operationID = UUID()
    private var captureTask: Task<Void, Never>?
    private var transitionTimeout: Task<Void, Never>?
    private var pickerContinuation: CheckedContinuation<SCContentFilter?, Error>?
    private var regionSelector: RegionSelector?
    private var pickerObserver: CapturePickerObserver?
    private let permission: ScreenCapturePermission

    private struct Selection {
        let filter: SCContentFilter
        var sourceRect: CGRect?
        var size: CGSize { sourceRect?.size ?? filter.contentRect.size }
    }

    init(permission: ScreenCapturePermission? = nil) {
        self.permission = permission ?? ScreenCapturePermission()
        super.init()
    }

    func ensurePermission(for source: CaptureSource, directDisplay: Bool = false) throws {
        needsPermissionHelp = false
        do {
            try permission.ensure(for: source, directDisplay: directDisplay)
        } catch {
            needsPermissionHelp = true
            throw error
        }
    }

    func takeScreenshot(source: CaptureSource) async throws -> URL? {
        guard !isBusy else { throw CaptureError.busy }
        let token = beginOperation()
        defer {
            if operationID == token { reset() }
        }
        guard let selection = try await selectContent(source: source, token: token) else { return nil }
        try Task.checkCancellation()
        guard operationID == token else { return nil }
        state = .starting
        let config = configuration(for: selection, recording: false)
        config.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: selection.filter, configuration: config)
        try Task.checkCancellation()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Screenroom-\(UUID().uuidString).png")
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw CaptureError.cannotSaveImage
        }
        CGImageDestinationAddImage(destination, image, ImageResolution(scale: CGFloat(selection.filter.pointPixelScale)).properties)
        guard CGImageDestinationFinalize(destination) else { throw CaptureError.cannotSaveImage }
        return url
    }

    /// Pass a microphone's `AVCaptureDevice.uniqueID` to record it; nil keeps the microphone off.
    func startRecording(source: CaptureSource, capturesSystemAudio: Bool, microphoneID: String? = nil,
                        framesPerSecond: Int, showsClicks: Bool = false, countdown: Int = 0, destination: URL,
                        prepare: @escaping @MainActor () async throws -> Void = {}) {
        guard !isBusy else { return }
        // Resolve the display at invocation, before the pointer can move during startup.
        let screens = NSScreen.screens
        let targetScreen = CaptureGeometry.displayIndex(under: NSEvent.mouseLocation, frames: screens.map(\.frame))
            .map { screens[$0] } ?? NSScreen.main
        let displayID = (targetScreen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
        let token = beginOperation()
        isRecordingOperation = true
        recordsMicrophone = microphoneID != nil
        recordingDisplayID = displayID
        captureTask = Task { [weak self] in
            guard let self else { return }
            do {
                // Reserve the operation before returning focus to the captured app.
                // A second shortcut must cancel this preparation, not start another stream.
                try await prepare()
                try Task.checkCancellation()
                guard operationID == token else { return }
                guard let selection = try await selectContent(source: source, token: token,
                                                              directDisplay: source == .display, displayID: displayID) else {
                    if operationID == token { reset() }
                    return
                }
                try Task.checkCancellation()
                guard operationID == token else { return }
                guard !FileManager.default.fileExists(atPath: destination.path) else { throw CaptureError.fileExists }
                try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try RecordingStorage.inspect(folder: destination.deletingLastPathComponent()).validateForRecording()
                try await runCountdown(from: countdown)
                guard operationID == token else { return }
                state = .starting
                let config = configuration(for: selection, recording: true)
                config.minimumFrameInterval = CMTime(value: 1, timescale: Int32(min(60, max(15, framesPerSecond))))
                config.capturesAudio = capturesSystemAudio
                config.excludesCurrentProcessAudio = true
                config.captureMicrophone = microphoneID != nil
                config.microphoneCaptureDeviceID = microphoneID
                config.showMouseClicks = showsClicks
                // macOS draws the click ring only in BGRA. The default format, 420v, is lighter.
                if showsClicks { config.pixelFormat = kCVPixelFormatType_32BGRA }
                config.sampleRate = 48_000
                config.channelCount = 2
                let outputConfig = SCRecordingOutputConfiguration()
                outputConfig.outputURL = destination
                outputConfig.videoCodecType = .h264
                outputConfig.outputFileType = .mp4
                let output = SCRecordingOutput(configuration: outputConfig, delegate: self)
                let newStream = SCStream(filter: selection.filter, configuration: config, delegate: self)
                let sampleOutput = RecordingStreamOutput()
                let lifecycle = RecordingStreamLifecycle()
                recordingURL = destination
                recordingOutput = output
                streamOutput = sampleOutput
                streamLifecycle = lifecycle
                stream = newStream
                // SCRecordingOutput writes the file. Drain the sample callbacks too so
                // ScreenCaptureKit does not report a missing stream output for every frame.
                try newStream.addStreamOutput(sampleOutput, type: .screen, sampleHandlerQueue: sampleOutput.queue)
                if capturesSystemAudio {
                    try newStream.addStreamOutput(sampleOutput, type: .audio, sampleHandlerQueue: sampleOutput.queue)
                }
                if microphoneID != nil {
                    try newStream.addStreamOutput(sampleOutput, type: .microphone, sampleHandlerQueue: sampleOutput.queue)
                }
                try newStream.addRecordingOutput(output)
                armTransitionTimeout(for: token)
                try await newStream.startCapture()
                lifecycle.didStart()
                guard operationID == token else {
                    if lifecycle.beginStop() { try? await newStream.stopCapture() }
                    return
                }
                if lifecycle.stopRequested { stopActiveStream() }
            } catch is CancellationError {
                if operationID == token, stream == nil { reset() }
            } catch {
                guard operationID == token else { return }
                errorMessage = recordingFailureMessage(error)
                let failedStream = stream
                let failedURL = failedStream == nil ? nil : recordingURL
                let shouldStop = streamLifecycle?.beginStop() ?? false
                // Delegate callbacks can run while stopCapture suspends. Retire this operation
                // first so a late cleanup can never reset a subsequent capture.
                reset()
                if shouldStop, let failedStream { try? await failedStream.stopCapture() }
                await recover(failedURL)
            }
        }
    }

    /// Stays in the choosing state, so the shortcut and Cancel both end it.
    private func runCountdown(from seconds: Int) async throws {
        guard seconds > 0 else { return }
        for remaining in stride(from: seconds, to: 0, by: -1) {
            countdownRemaining = remaining
            try await Task.sleep(for: .seconds(1))
        }
        countdownRemaining = nil
    }

    /// A failed recording can still leave a video behind. List it instead of making
    /// the user look for it, but only if it plays.
    private func recover(_ url: URL?) async {
        guard let url, FileManager.default.fileExists(atPath: url.path),
              (try? await AVURLAsset(url: url).load(.isPlayable)) == true else { return }
        onRecordingRecovered?(url)
    }

    func stopRecording() {
        if state == .choosing { cancelSelection(); return }
        guard state == .recording || state == .starting, stream != nil else { return }
        streamLifecycle?.requestStop()
        state = .stopping
        armTransitionTimeout(for: operationID)
        // Starting and stopping the same SCStream concurrently can leave a capture running.
        stopActiveStream()
    }

    private func stopActiveStream() {
        guard let currentStream = stream, let lifecycle = streamLifecycle, lifecycle.beginStop() else { return }
        let token = operationID
        Task { [weak self] in
            do {
                try await currentStream.stopCapture()
                lifecycle.didStop()
                // The file is still being finalized. Only the recording delegate may publish it.
            } catch {
                guard let self, operationID == token else { return }
                errorMessage = recordingFailureMessage(error)
                if let recordingOutput { try? currentStream.removeRecordingOutput(recordingOutput) }
                // Keep the finalization timeout active in case the delegate cannot complete.
            }
        }
    }

    func cancelSelection() {
        guard state == .choosing else { return }
        captureTask?.cancel()
        regionSelector?.cancel()
        finishPicker(with: .success(nil))
        reset()
    }

    private func beginOperation() -> UUID {
        recentlyFinishedStreamID = nil
        operationID = UUID()
        errorMessage = nil
        needsPermissionHelp = false
        state = .choosing
        return operationID
    }

    private func selectContent(source: CaptureSource, token: UUID, directDisplay: Bool = false,
                               displayID: CGDirectDisplayID? = nil) async throws -> Selection? {
        try ensurePermission(for: source, directDisplay: directDisplay)
        // Include hidden windows: Screenroom's are off screen at this point, and it must be
        // listed here to be excluded from the capture.
        if source == .display && directDisplay {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            try Task.checkCancellation()
            guard state == .choosing, operationID == token else { return nil }
            guard let display = content.displays.first(where: { $0.displayID == displayID })
                    ?? content.displays.first(where: { $0.displayID == CGMainDisplayID() })
                    ?? content.displays.first else { throw CaptureError.noDisplay }
            let ownApps = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
            let filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])
            filter.includeMenuBar = true
            recordingDisplayID = display.displayID
            return Selection(filter: filter)
        }
        if source == .region {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            try Task.checkCancellation()
            guard state == .choosing, operationID == token else { return nil }
            let selector = RegionSelector()
            regionSelector = selector
            let region = await selector.select()
            if regionSelector === selector { regionSelector = nil }
            guard let region else { return nil }
            try Task.checkCancellation()
            guard let display = content.displays.first(where: { $0.displayID == region.displayID }) else {
                throw CaptureError.noDisplay
            }
            let ownApps = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
            let filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])
            let rect = CaptureGeometry.sourceRect(selection: region.rect, displayHeight: region.displayHeight)
            guard rect.width >= 4, rect.height >= 4 else { throw CaptureError.invalidSelection }
            recordingDisplayID = region.displayID
            return Selection(filter: filter, sourceRect: rect)
        }
        guard let filter = try await chooseUsingSystemPicker(source: source, token: token) else { return nil }
        return Selection(filter: filter)
    }

    private func chooseUsingSystemPicker(source: CaptureSource, token: UUID) async throws -> SCContentFilter? {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled, operationID == token else { continuation.resume(returning: nil); return }
                pickerContinuation = continuation
                let picker = SCContentSharingPicker.shared
                var config = SCContentSharingPickerConfiguration()
                config.allowedPickerModes = source == .window ? [.singleWindow] : [.singleDisplay]
                config.allowsChangingSelectedContent = false
                if let bundleID = Bundle.main.bundleIdentifier { config.excludedBundleIDs = [bundleID] }
                picker.defaultConfiguration = config
                picker.maximumStreamCount = 2
                let observer = CapturePickerObserver { [weak self] result in
                    guard let self, operationID == token else { return }
                    finishPicker(with: result)
                }
                pickerObserver = observer
                picker.add(observer)
                picker.isActive = true
                picker.present(using: source == .window ? .window : .display)
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, operationID == token else { return }
                finishPicker(with: .success(nil))
            }
        }
    }

    private func configuration(for selection: Selection, recording: Bool) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        let scale = CGFloat(selection.filter.pointPixelScale)
        let dimensions = recording
            ? CaptureGeometry.recordingSize(points: selection.size, scale: scale)
            : CGSize(width: max(1, selection.size.width * scale), height: max(1, selection.size.height * scale))
        config.width = Int(dimensions.width)
        config.height = Int(dimensions.height)
        config.queueDepth = 3
        config.captureDynamicRange = .SDR
        config.captureResolution = .best
        config.preservesAspectRatio = true
        config.showsCursor = true
        config.ignoreShadowsSingleWindow = true
        // Video has no transparency. Screenshots keep a window's rounded corners clear.
        config.shouldBeOpaque = recording
        config.capturesAudio = false
        config.captureMicrophone = false
        config.excludesCurrentProcessAudio = true
        if let rect = selection.sourceRect { config.sourceRect = rect }
        return config
    }

    private func finishPicker(with result: Result<SCContentFilter?, Error>) {
        let continuation = pickerContinuation
        pickerContinuation = nil
        continuation?.resume(with: result)
    }

    private func armTransitionTimeout(for token: UUID) {
        transitionTimeout?.cancel()
        transitionTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(20)) } catch { return }
            guard let self, operationID == token, state == .starting || state == .stopping else { return }
            errorMessage = CaptureError.recordingTimedOut.localizedDescription
            let oldStream = stream
            let oldURL = recordingURL
            let shouldStop = streamLifecycle?.beginStop() ?? false
            reset()
            if shouldStop, let oldStream { try? await oldStream.stopCapture() }
            await recover(oldURL)
        }
    }

    private func reset() {
        transitionTimeout?.cancel()
        transitionTimeout = nil
        captureTask = nil
        stream = nil
        recordingOutput = nil
        streamOutput = nil
        streamLifecycle = nil
        recordingURL = nil
        startedAt = nil
        countdownRemaining = nil
        isRecordingOperation = false
        recordsMicrophone = false
        recordingDisplayID = nil
        operationID = UUID()
        if let pickerObserver {
            if peer?.pickerObserver == nil { SCContentSharingPicker.shared.isActive = false }
            SCContentSharingPicker.shared.remove(pickerObserver)
            self.pickerObserver = nil
        }
        state = .idle
    }

    func dismissPermissionHelp() {
        if needsPermissionHelp { needsPermissionHelp = false }
    }

    /// Stopping before the first frame makes ScreenCaptureKit report an internal
    /// sample-buffer failure. Explain that in terms of what the user did.
    private func recordingFailureMessage(_ error: Error) -> String {
        let message = friendlyMessage(error)
        guard streamLifecycle?.stopRequested == true, startedAt == nil, !needsPermissionHelp else { return message }
        return CaptureError.recordingTooShort.localizedDescription
    }

    func friendlyMessage(_ error: Error) -> String {
        if let permissionError = error as? ScreenCapturePermissionError {
            needsPermissionHelp = true
            return permissionError.localizedDescription
        }
        let nsError = error as NSError
        if nsError.domain == SCStreamErrorDomain && nsError.code == SCStreamError.Code.systemStoppedStream.rawValue {
            return String(localized: "macOS stopped the recording. Low disk space can cause this. Free up storage before recording again; any completed portion of the video has been kept.")
        }
        if nsError.domain == SCStreamErrorDomain && nsError.code == SCStreamError.Code.userDeclined.rawValue {
            needsPermissionHelp = true
            return String(localized: "macOS could not authorize this capture. Enable Screenroom in System Settings → Privacy & Security → Screen & System Audio Recording, then quit Screenroom and reopen it from Applications. If it is already enabled, quit and reopen Screenroom before trying again.")
        }
        return error.localizedDescription
    }
}

private final class CapturePickerObserver: NSObject, SCContentSharingPickerObserver {
    let completion: @MainActor (Result<SCContentFilter?, Error>) -> Void

    init(completion: @escaping @MainActor (Result<SCContentFilter?, Error>) -> Void) {
        self.completion = completion
    }

    func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor in completion(.success(nil)) }
    }

    func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        Task { @MainActor in completion(.success(filter)) }
    }

    func contentSharingPickerStartDidFailWithError(_ error: Error) {
        Task { @MainActor in completion(.failure(error)) }
    }
}

extension CaptureService: SCRecordingOutputDelegate {
    nonisolated func recordingOutputDidStartRecording(_ output: SCRecordingOutput) {
        Task { @MainActor [weak self] in
            guard let self, recordingOutput === output, state == .starting else { return }
            transitionTimeout?.cancel()
            transitionTimeout = nil
            startedAt = Date()
            state = .recording
        }
    }

    nonisolated func recordingOutputDidFinishRecording(_ output: SCRecordingOutput) {
        Task { @MainActor [weak self] in
            guard let self, recordingOutput === output, let url = recordingURL else { return }
            // This app only finishes a file by stopping its stream. The file callback
            // may arrive before a Control Center stop callback, so do not stop again.
            streamLifecycle?.didStop()
            let finishedStreamID = stream.map(ObjectIdentifier.init)
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            reset()
            // File finalization can precede the system-stop error. Keep only its
            // identity so a late error is surfaced without retaining capture buffers.
            recentlyFinishedStreamID = finishedStreamID
            if size > 0 { onRecordingFinished?(url) }
            else { errorMessage = CaptureError.recordingTooShort.localizedDescription }
        }
    }

    nonisolated func recordingOutput(_ output: SCRecordingOutput, didFailWithError error: Error) {
        Task { @MainActor [weak self] in
            guard let self, recordingOutput === output else { return }
            errorMessage = recordingFailureMessage(error)
            let oldStream = stream
            let oldURL = recordingURL
            let shouldStop = streamLifecycle?.beginStop() ?? false
            reset()
            if shouldStop, let oldStream { try? await oldStream.stopCapture() }
            await recover(oldURL)
        }
    }
}

extension CaptureService: SCStreamDelegate {
    nonisolated func stream(_ stoppedStream: SCStream, didStopWithError error: Error) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let nsError = error as NSError
            let userStopped = nsError.domain == SCStreamErrorDomain && nsError.code == SCStreamError.Code.userStopped.rawValue
            guard stream === stoppedStream else {
                guard state == .idle, recentlyFinishedStreamID == ObjectIdentifier(stoppedStream) else { return }
                recentlyFinishedStreamID = nil
                if !userStopped { errorMessage = String(localized: "Recording stopped: \(friendlyMessage(error))") }
                return
            }
            streamLifecycle?.didStop()
            if !userStopped {
                errorMessage = String(localized: "Recording stopped: \(friendlyMessage(error))")
            }
            state = .stopping
            // Keep output alive until the system has finalized it, including Control Center stops.
            armTransitionTimeout(for: operationID)
        }
    }
}

/// ScreenCaptureKit still delivers raw samples alongside its file recording output.
/// Release them immediately; the system owns encoding, audio muxing and file I/O.
private final class RecordingStreamOutput: NSObject, SCStreamOutput {
    let queue = DispatchQueue(label: "app.screenroom.recording-samples", qos: .userInitiated)

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of outputType: SCStreamOutputType) {}
}

private struct SelectedRegion {
    let displayID: CGDirectDisplayID
    let displayHeight: CGFloat
    let rect: CGRect
}

@MainActor
private final class RegionSelector {
    private var windows: [NSWindow] = []
    private var continuation: CheckedContinuation<SelectedRegion?, Never>?
    private var keyMonitor: Any?

    func select() async -> SelectedRegion? {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else { continuation.resume(returning: nil); return }
                self.continuation = continuation
                for screen in NSScreen.screens {
                    guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { continue }
                    // Taking app focus here switches away from a browser's full-screen
                    // Space (or Stage Manager set) before ScreenCaptureKit sees it.
                    let window = RegionOverlayWindow(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
                    window.backgroundColor = .clear
                    window.isOpaque = false
                    window.hasShadow = false
                    window.hidesOnDeactivate = false
                    window.animationBehavior = .none
                    window.level = .screenSaver
                    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .canJoinAllApplications]
                    window.isReleasedWhenClosed = false
                    let view = RegionSelectionView(frame: CGRect(origin: .zero, size: screen.frame.size))
                    view.onSelection = { [weak self] rect in
                        self?.finish(SelectedRegion(displayID: number.uint32Value, displayHeight: screen.frame.height, rect: rect))
                    }
                    view.onCancel = { [weak self] in self?.cancel() }
                    window.contentView = view
                    window.makeKeyAndOrderFront(nil)
                    window.makeFirstResponder(view)
                    windows.append(window)
                }
                guard !windows.isEmpty else { finish(nil); return }
                keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                    if event.keyCode == 53 { self?.cancel(); return nil }
                    return event
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancel() }
        }
    }

    func cancel() { finish(nil) }

    private func finish(_ region: SelectedRegion?) {
        guard let continuation else { return }
        self.continuation = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        windows.forEach { $0.orderOut(nil); $0.close() }
        windows.removeAll()
        continuation.resume(returning: region)
    }
}

private final class RegionOverlayWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private final class RegionSelectionView: NSView {
    var onSelection: ((CGRect) -> Void)?
    var onCancel: (() -> Void)?
    private var anchor: NSPoint?
    private var selectedRect: NSRect?
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    override func mouseDown(with event: NSEvent) {
        anchor = convert(event.locationInWindow, from: nil)
        selectedRect = nil
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let anchor else { return }
        let point = convert(event.locationInWindow, from: nil)
        selectedRect = NSRect(x: min(anchor.x, point.x), y: min(anchor.y, point.y),
                              width: abs(point.x - anchor.x), height: abs(point.y - anchor.y)).intersection(bounds)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        mouseDragged(with: event)
        guard let selectedRect, selectedRect.width >= 4, selectedRect.height >= 4 else {
            anchor = nil
            self.selectedRect = nil
            needsDisplay = true
            return
        }
        onSelection?(selectedRect.integral)
    }

    override func cancelOperation(_ sender: Any?) { onCancel?() }

    override func draw(_ dirtyRect: NSRect) {
        let shade = NSBezierPath(rect: bounds)
        if let selectedRect { shade.append(NSBezierPath(rect: selectedRect)); shade.windingRule = .evenOdd }
        NSColor.black.withAlphaComponent(0.38).setFill()
        shade.fill()
        if let selectedRect {
            NSColor.white.setStroke()
            let outline = NSBezierPath(rect: selectedRect.insetBy(dx: 0.5, dy: 0.5))
            outline.lineWidth = 1
            outline.stroke()
        }
        let message = selectedRect.map { String(localized: "\(pixelSizeText(Int($0.width), Int($0.height)))  ·  Release to capture") }
            ?? String(localized: "Drag to select an area  ·  Esc to cancel")
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 15, weight: .medium), .foregroundColor: NSColor.white]
        let size = (message as NSString).size(withAttributes: attributes)
        let labelRect = NSRect(x: (bounds.width - size.width) / 2, y: bounds.height - 90, width: size.width, height: size.height)
        NSColor.black.withAlphaComponent(0.7).setFill()
        NSBezierPath(roundedRect: labelRect.insetBy(dx: -18, dy: -12), xRadius: 12, yRadius: 12).fill()
        (message as NSString).draw(in: labelRect, withAttributes: attributes)
    }
}

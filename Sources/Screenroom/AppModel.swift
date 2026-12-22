import AppKit
import AVFoundation
import Combine
import SwiftUI
import UniformTypeIdentifiers

/// What happens after a capture started from a shortcut or the menu bar.
enum AfterCapture: String { case thumbnail, openApp }

/// Where the user was when a capture began. Defaults to Screenroom's own window.
private struct CaptureOrigin {
    var wasUsingApp = true
    var windowWasVisible = true
}

@MainActor
final class AppModel: ObservableObject {
    let capture = CaptureService()
    /// Separate from `capture` so a screenshot can be taken while a recording runs.
    let screenshots = CaptureService()
    let library: CaptureLibrary
    @Published var selectedItem: CaptureItem?
    @Published var mode: CaptureKind = .screenshot
    @Published private var sourcePreferences = CaptureSourcePreferences()
    var source: CaptureSource {
        get { sourcePreferences.source(for: mode) }
        set { sourcePreferences.select(newValue, for: mode) }
    }
    @Published var errorMessage: String? {
        // Permission buttons belong to the message that needed them, not to later errors.
        didSet { if errorMessage == nil { capture.dismissPermissionHelp() } }
    }
    @Published var notice: String?
    @Published var isTakingScreenshot = false
    @Published var showingSettings = false
    @Published var editorIsDirty = false
    @Published private(set) var recordingStorage = RecordingStorage(availableBytes: nil)
    @AppStorage("systemAudio") var systemAudio = false
    @AppStorage("microphone") var microphone = false
    /// Empty until the user picks one; see `Microphones.resolve`.
    @AppStorage("microphoneDeviceID") var microphoneDeviceID = ""
    @Published private(set) var microphones: [MicrophoneDevice] = []
    @Published private var isRequestingMicrophone = false
    @AppStorage("framesPerSecond") var framesPerSecond = 30
    @AppStorage("recordingCountdown") var countdown = 0
    @AppStorage("showsClicks") var showsClicks = false
    @AppStorage("afterCapture") var afterCapture = AfterCapture.thumbnail
    @AppStorage("copiesScreenshots") var copiesScreenshots = false
    /// Keeps the viewer's controls in place instead of hiding them until they are needed.
    @AppStorage("alwaysShowsControls") var alwaysShowsControls = false
    /// Asks the open capture to start editing, from the menu bar.
    let editRequests = PassthroughSubject<Void, Never>()
    @Published private(set) var shortcuts = ShortcutPreferences()
    weak var mainWindow: NSWindow?
    /// Creates the main window. macOS does not make one when the app starts in the background.
    var openMainWindow: (() -> Void)?
    private var subscriptions: Set<AnyCancellable> = []
    private var hotKeys: HotKeyManager?
    private let capturePresentation = CapturePresentation()
    private lazy var recordingIndicator = RecordingIndicator(model: self)
    private(set) lazy var clock = RecordingClock(capture: capture)
    private lazy var thumbnail = CaptureThumbnail(model: self)
    private var recordingOrigin = CaptureOrigin()
    private var recordingWasDelivered = false

    init(library: CaptureLibrary? = nil, registerHotKeys: Bool = true) {
        self.library = library ?? CaptureLibrary()
        refreshRecordingStorage()
        refreshMicrophones()
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            NotificationCenter.default.publisher(for: name).receive(on: DispatchQueue.main).sink { [weak self] _ in
                self?.refreshMicrophones()
            }.store(in: &subscriptions)
        }
        capture.peer = screenshots
        screenshots.peer = capture
        capture.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &subscriptions)
        screenshots.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &subscriptions)
        self.library.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &subscriptions)
        capture.$errorMessage.compactMap { $0 }.sink { [weak self] message in
            Task { @MainActor in
                guard let self, !self.capture.isBusy else { return }
                self.errorMessage = message
                if self.selectedItem?.kind == .recording {
                    self.notice = String(localized: "Recording ended early · video saved")
                }
                self.showMainWindow()
            }
        }.store(in: &subscriptions)
        capture.$state.dropFirst().sink { [weak self] state in
            if state == .idle {
                Task { @MainActor in
                    guard let self, self.capture.state == .idle else { return }
                    self.refreshRecordingStorage()
                    // Errors can arrive while the video is still being finalized.
                    // Surface them once idle instead of silently reporting success.
                    if let message = self.capture.errorMessage {
                        self.errorMessage = message
                        self.showMainWindow()
                    } else if !self.recordingWasDelivered {
                        // Cancelled: go back to whatever the user was doing.
                        self.restore(self.recordingOrigin)
                    }
                }
            }
        }.store(in: &subscriptions)
        capture.onRecordingFinished = { [weak self] url in
            guard let self else { return }
            let item = self.library.add(url: url, kind: .recording)
            self.recordingWasDelivered = true
            guard self.opensApp(after: self.recordingOrigin) else {
                self.restore(self.recordingOrigin)
                self.thumbnail.show(item)
                return
            }
            // The user may have reopened a screenshot while recording. Keep
            // that editor mounted, including edits awaiting a SwiftUI update.
            let opens = self.selectedItem == nil
            if opens { self.selectedItem = item }
            // A recording that opens speaks for itself.
            if self.capture.errorMessage != nil { self.notice = String(localized: "Recording ended early · video saved") }
            else if !opens { self.notice = String(localized: "Recording saved to library") }
            self.showMainWindow()
        }
        capture.onRecordingRecovered = { [weak self] url in
            self?.library.add(url: url, kind: .recording)
        }
        if registerHotKeys {
            hotKeys = HotKeyManager(shortcuts: shortcuts, onScreenshot: { [weak self] in
                self?.takeScreenshot()
            }, onRecording: { [weak self] in
                self?.toggleRecording()
            })
        }
    }

    var busy: Bool { isTakingScreenshot || isRequestingMicrophone || capture.isBusy }
    /// Screenshots also work during a recording, once it is under way.
    var canTakeScreenshot: Bool { !isTakingScreenshot && !isRequestingMicrophone && (!capture.isBusy || isRecording) }
    var isRecording: Bool { capture.state == .recording }
    private static let microphoneHelp = String(localized: "Screenroom does not have microphone access. Enable it in System Settings → Privacy & Security → Microphone, or turn off Microphone to record without it.")
    var needsMicrophoneHelp: Bool { errorMessage == Self.microphoneHelp }
    var activeMicrophone: MicrophoneDevice? {
        Microphones.resolve(preferredID: microphoneDeviceID, connected: microphones)
    }
    var shortcutsAvailable: Bool { hotKeys?.allRegistered == true }

    /// Returns false when macOS or the other Screenroom action already uses the shortcut.
    func setShortcut(_ shortcut: KeyShortcut, for action: ShortcutAction) -> Bool {
        guard shortcuts.canUse(shortcut, for: action) else { return false }
        shortcuts.set(shortcut, for: action)
        hotKeys?.register(shortcuts)
        return true
    }

    func resetShortcuts() {
        shortcuts.reset()
        hotKeys?.register(shortcuts)
    }

    /// Lets a shortcut be typed into Settings without also running it.
    func pauseShortcuts(_ paused: Bool) {
        if paused { hotKeys?.unregisterAll() } else { hotKeys?.register(shortcuts) }
        objectWillChange.send()
    }

    func confirmLeavingEditor() -> Bool {
        guard editorIsDirty else { return true }
        showMainWindow()
        let alert = NSAlert()
        alert.messageText = String(localized: "Leave your unsaved annotations?")
        alert.informativeText = String(localized: "Your original screenshot is saved. Export the edited image before leaving to keep your annotations.")
        alert.addButton(withTitle: String(localized: "Keep Editing"))
        alert.addButton(withTitle: String(localized: "Discard Annotations"))
        return alert.runModal() == .alertSecondButtonReturn
    }

    func showMainWindow() {
        guard mainWindow != nil || openMainWindow != nil else { return }
        NSApplication.shared.activate(ignoringOtherApps: true)
        if let mainWindow { mainWindow.makeKeyAndOrderFront(nil) } else { openMainWindow?() }
    }

    // MARK: Returning from a capture

    private var currentOrigin: CaptureOrigin {
        let visible = mainWindow?.isVisible == true
        return CaptureOrigin(wasUsingApp: visible && NSApplication.shared.isActive, windowWasVisible: visible)
    }

    private func opensApp(after origin: CaptureOrigin) -> Bool { origin.wasUsingApp || afterCapture == .openApp }

    /// Puts the window back without taking focus from the app the user was working in.
    private func restore(_ origin: CaptureOrigin) {
        if origin.wasUsingApp { showMainWindow() }
        else if origin.windowWasVisible { mainWindow?.orderBack(nil) }
    }

    private func hideForCapture() async throws {
        try await capturePresentation.prepareForCapture(hiding: mainWindow?.isVisible == true ? mainWindow : nil)
    }

    func takeScreenshot() {
        guard canTakeScreenshot, mainWindow?.attachedSheet == nil, NSApp.modalWindow == nil else { return }
        let chosenSource = sourcePreferences.screenshot
        guard verifyCaptureAccess(for: chosenSource) else { return }
        let origin = currentOrigin
        let opensEditor = opensApp(after: origin)
        // Edits save themselves, so this asks only when that has failed.
        if opensEditor && !confirmLeavingEditor() { return }
        thumbnail.dismiss()
        errorMessage = nil
        notice = nil
        isTakingScreenshot = true
        Task {
            defer { isTakingScreenshot = false }
            do {
                try await hideForCapture()
                guard let url = try await screenshots.takeScreenshot(source: chosenSource) else { restore(origin); return }
                defer { try? FileManager.default.removeItem(at: url) }
                let item = try library.storeScreenshot(from: url)
                if copiesScreenshots { copyImage(item) }
                guard opensEditor else {
                    restore(origin)
                    thumbnail.show(item)
                    return
                }
                mode = .screenshot
                present(item)
                showMainWindow()
            } catch {
                errorMessage = capture.friendlyMessage(error)
                showMainWindow()
            }
        }
    }

    func startRecording() {
        guard !busy, mainWindow?.attachedSheet == nil, NSApp.modalWindow == nil else { return }
        let chosenSource = sourcePreferences.recording
        // Ask about unsaved annotations last: once, and only if recording can start.
        guard verifyCaptureAccess(for: chosenSource, directDisplay: chosenSource == .display) else { return }
        if microphone && !verifyMicrophoneAccess() { return }
        do {
            let destination = try library.newDestination(for: .recording)
            refreshRecordingStorage()
            try recordingStorage.validateForRecording()
            let origin = currentOrigin
            if opensApp(after: origin) {
                guard confirmLeavingEditor() else { return }
                mode = .recording
                editorIsDirty = false
                selectedItem = nil
            }
            recordingOrigin = origin
            recordingWasDelivered = false
            thumbnail.dismiss()
            errorMessage = nil
            notice = nil
            recordingIndicator.prepare()
            capture.startRecording(source: chosenSource, capturesSystemAudio: systemAudio,
                                   microphoneID: microphone ? activeMicrophone?.id : nil,
                                   framesPerSecond: framesPerSecond, showsClicks: showsClicks,
                                   countdown: countdown, destination: destination) { [self] in
                try await hideForCapture()
            }
        } catch {
            errorMessage = error.localizedDescription
            showMainWindow()
        }
    }

    func toggleRecording() {
        switch capture.state {
        case .idle: if !isTakingScreenshot { startRecording() }
        case .choosing: capture.cancelSelection()
        case .starting, .recording: capture.stopRecording()
        case .stopping: break
        }
    }

    func refreshRecordingStorage() {
        if let folder = try? library.directory(for: .recording) {
            recordingStorage = RecordingStorage.inspect(folder: folder)
        }
    }

    func openImage() {
        guard !busy, mainWindow?.attachedSheet == nil, NSApp.modalWindow == nil else { return }
        let panel = NSOpenPanel()
        panel.title = String(localized: "Open an image to annotate")
        panel.allowedContentTypes = Self.imageTypes
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openImage(at: url)
    }

    func openImage(at url: URL) {
        // Selecting the same file keeps the existing editor and its dirty
        // state; its stable library ID would otherwise keep discarded edits.
        if selectedItem?.kind == .screenshot,
           selectedItem?.url.standardizedFileURL == url.standardizedFileURL {
            return
        }
        guard confirmLeavingEditor() else { return }
        present(library.add(url: url, kind: .screenshot))
    }

    static let imageTypes: [UTType] = [.png, .jpeg, .tiff, .heic]

    private func isImage(_ url: URL) -> Bool {
        guard url.isFileURL, let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return Self.imageTypes.contains { type.conforms(to: $0) }
    }

    /// Opens the first image dropped on the window.
    func openDropped(_ urls: [URL]) -> Bool {
        guard !busy, let url = urls.first(where: isImage) else { return false }
        openImage(at: url)
        return true
    }

    /// Opens a copied image file, or saves copied image data as a new screenshot.
    func pasteImage(from pasteboard: NSPasteboard = .general) {
        guard !busy, mainWindow?.attachedSheet == nil else { return }
        showMainWindow()
        if let url = (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?.first(where: isImage) {
            openImage(at: url)
            return
        }
        guard let image = NSImage(pasteboard: pasteboard), let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
            errorMessage = String(localized: "There is no image on the clipboard. Copy one, then try again.")
            return
        }
        guard confirmLeavingEditor() else { return }
        do { present(try library.storeScreenshot(png)) }
        catch { errorMessage = error.localizedDescription }
    }

    private func verifyCaptureAccess(for source: CaptureSource, directDisplay: Bool = false) -> Bool {
        do {
            // Request while the main window is visible; keep the current editor
            // intact if macOS needs the user to grant access or relaunch first.
            try capture.ensurePermission(for: source, directDisplay: directDisplay)
            return true
        } catch {
            errorMessage = capture.friendlyMessage(error)
            showMainWindow()
            return false
        }
    }

    /// Returns true when recording may proceed with the microphone. The first use asks
    /// macOS for access and then starts the recording if the user allows it.
    private func verifyMicrophoneAccess() -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            refreshMicrophones()
            guard activeMicrophone != nil else {
                errorMessage = String(localized: "No microphone is connected. Connect one, or turn off Microphone to record without it.")
                showMainWindow()
                return false
            }
            return true
        case .notDetermined:
            isRequestingMicrophone = true
            Task {
                let granted = await AVCaptureDevice.requestAccess(for: .audio)
                isRequestingMicrophone = false
                if granted { startRecording() } else { showMicrophoneHelp() }
            }
            return false
        default:
            showMicrophoneHelp()
            return false
        }
    }

    private func showMicrophoneHelp() {
        errorMessage = Self.microphoneHelp
        showMainWindow()
    }

    func refreshMicrophones() {
        let connected = Microphones.connected()
        if connected != microphones { microphones = connected }
    }

    func revealFolder(for kind: CaptureKind) {
        do { NSWorkspace.shared.open(try library.directory(for: kind)) }
        catch { errorMessage = error.localizedDescription }
    }

    func open(_ item: CaptureItem) {
        guard item.exists else {
            errorMessage = String(localized: "This file was moved or deleted. You can remove its entry from the library.")
            return
        }
        present(item)
    }

    private func present(_ item: CaptureItem) {
        editorIsDirty = false
        selectedItem = item
    }

    // MARK: Viewer

    /// Switches the viewer to another capture.
    func show(_ item: CaptureItem) {
        guard item.id != selectedItem?.id, confirmLeavingEditor() else { return }
        notice = nil
        open(item)
    }

    /// Newer captures come first, so a step of 1 goes back in time.
    func showNeighbor(of item: CaptureItem, step: Int) {
        guard let index = library.items.firstIndex(where: { $0.id == item.id }) else { return }
        var next = index + step
        while library.items.indices.contains(next) {
            if library.items[next].exists { show(library.items[next]); return }
            next += step
        }
    }

    func closeCapture() {
        guard selectedItem != nil, confirmLeavingEditor() else { return }
        editorIsDirty = false
        notice = nil
        selectedItem = nil
    }

    /// Escape leaves full screen first, as it does in other players.
    func leaveFullScreenOrCapture() {
        if let mainWindow, mainWindow.styleMask.contains(.fullScreen) { mainWindow.toggleFullScreen(nil) } else { closeCapture() }
    }

    /// The close, minimize, and zoom buttons hide with the rest of the viewer's controls.
    func showWindowButtons(_ visible: Bool) {
        guard let bar = mainWindow?.standardWindowButton(.closeButton)?.superview else { return }
        NSAnimationContext.runAnimationGroup { $0.duration = 0.2; bar.animator().alphaValue = visible ? 1 : 0 }
    }

    func revealInFinder(_ item: CaptureItem) { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }

    func openInQuickTime(_ item: CaptureItem) {
        NSWorkspace.shared.open([item.url], withApplicationAt: URL(fileURLWithPath: "/System/Applications/QuickTime Player.app"),
                                configuration: NSWorkspace.OpenConfiguration())
    }

    /// Opens a capture from outside the main window.
    func openFromThumbnail(_ item: CaptureItem) {
        guard confirmLeavingEditor() else { return }
        notice = nil
        open(item)
        showMainWindow()
    }

    // MARK: Library actions

    /// Copies a screenshot as it looks in the editor, including crops and redactions.
    @discardableResult
    func copyImage(_ item: CaptureItem) -> Bool {
        do {
            let data = try library.edits.pngData(for: item)
            NSPasteboard.general.clearContents()
            guard NSPasteboard.general.setData(data, forType: .png) else { throw AnnotationEditorError.clipboardFailed }
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func copy(_ items: [CaptureItem]) {
        if items.count == 1, let item = items.first, item.kind == .screenshot {
            if copyImage(item) { notice = String(localized: "Copied to clipboard") }
            return
        }
        do {
            let urls = try items.filter(\.exists).map { try library.edits.shareableURL(for: $0) as NSURL }
            guard !urls.isEmpty else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects(urls)
            notice = String(localized: "Copied to clipboard")
        } catch { errorMessage = error.localizedDescription }
    }

    /// Never falls back to the original: it may contain details the user redacted.
    func dragProvider(for item: CaptureItem) -> NSItemProvider {
        (try? library.edits.shareableURL(for: item)).flatMap { NSItemProvider(contentsOf: $0) } ?? NSItemProvider()
    }

    func moveToTrash(_ items: [CaptureItem]) {
        do {
            try library.moveToTrash(items)
            notice = String(localized: "Moved to Trash")
        } catch { errorMessage = error.localizedDescription }
    }

    func rename(_ item: CaptureItem, to name: String) {
        do {
            let renamed = try library.rename(item, to: name)
            if selectedItem?.id == item.id { selectedItem = renamed }
        } catch { errorMessage = error.localizedDescription }
    }

    func trim(_ item: CaptureItem, to range: CMTimeRange) async {
        do {
            let destination = try library.newDestination(for: .recording)
            try await RecordingTrimmer.export(item.url, range: range, to: destination)
            let trimmed = library.add(url: destination, kind: .recording)
            if selectedItem?.id == item.id { selectedItem = trimmed }
            notice = String(localized: "Trimmed copy saved. The original is unchanged.")
        } catch { errorMessage = error.localizedDescription }
    }

    func chooseFolder(for kind: CaptureKind) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = String(localized: "Choose")
        panel.directoryURL = try? library.directory(for: kind)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard FileManager.default.isWritableFile(atPath: url.path) else {
            errorMessage = String(localized: "Screenroom can't save to that folder. Choose another one.")
            return
        }
        library.setFolder(url, for: kind)
        refreshRecordingStorage()
    }

    func didSaveEdit(_ url: URL) {
        library.add(url: url, kind: .screenshot)
        notice = String(localized: "Edited screenshot saved")
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?
    private(set) var launchedAtLogin = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        let event = NSAppleEventManager.shared().currentAppleEvent
        launchedAtLogin = event?.eventID == AEEventID(kAEOpenApplication)
            && event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
        EditStore.removeTemporaryFiles()
    }

    /// The user asked for the window, so a login launch must no longer hide it.
    func windowRequested() { launchedAtLogin = false }

    /// Opening at login should leave only the menu bar icon.
    func hideWindowIfLaunchedAtLogin(_ window: NSWindow) {
        guard launchedAtLogin else { return }
        launchedAtLogin = false
        DispatchQueue.main.async { window.orderOut(nil) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        model?.showMainWindow()
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model else { return .terminateNow }
        for service in [model.capture, model.screenshots] where service.state == .choosing {
            service.cancelSelection()
            return .terminateCancel
        }
        guard model.busy else { return model.confirmLeavingEditor() ? .terminateNow : .terminateCancel }
        model.showMainWindow()
        // A starting recording can begin while this alert is open. Decide what the
        // first button means now, so "Keep Screenroom Open" can never stop it.
        let offersStop = model.isRecording
        let alert = NSAlert()
        alert.messageText = offersStop ? String(localized: "Finish your recording first") : String(localized: "A capture is in progress")
        alert.informativeText = offersStop
            ? String(localized: "Stop the recording and let Screenroom save your video before quitting.")
            : String(localized: "Finish or cancel the current capture before quitting Screenroom.")
        if offersStop { alert.addButton(withTitle: String(localized: "Stop Recording")) }
        alert.addButton(withTitle: String(localized: "Keep Screenroom Open"))
        if alert.runModal() == .alertFirstButtonReturn && offersStop && model.isRecording {
            model.capture.stopRecording()
        }
        return .terminateCancel
    }
}

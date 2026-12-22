import AppKit
import AVFoundation
import Carbon
import SwiftUI

/// Plays one recording. The playhead lives in its own object so that only the
/// timeline is redrawn as it moves.
@MainActor
final class Projector: ObservableObject {
    @MainActor
    final class Playhead: ObservableObject { @Published var time: Double = 0 }

    let player: AVPlayer
    let playhead = Playhead()
    @Published private(set) var isPlaying = false
    @Published private(set) var duration: Double = 0
    /// Nil until the file has been read.
    @Published private(set) var hasAudio: Bool?
    @Published private(set) var frames: [NSImage] = []
    @Published private(set) var failed = false
    @Published var isMuted = false { didSet { player.isMuted = isMuted } }
    /// The part being kept while trimming. Playback stays inside it.
    @Published var range: ClosedRange<Double>? { didSet { player.currentItem?.forwardPlaybackEndTime = range.map { Self.time($0.upperBound) } ?? .invalid } }

    static let shortestTrim = 0.2
    private let asset: AVURLAsset
    private var timeObserver: Any?
    private var observers: [NSObjectProtocol] = []
    private var rateObservation: NSKeyValueObservation?
    private var pendingSeek: Double?
    private var isSeeking = false

    init(url: URL) {
        asset = AVURLAsset(url: url)
        player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
        player.actionAtItemEnd = .pause
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, !self.isSeeking, time.isNumeric else { return }
                self.playhead.time = time.seconds
            }
        }
        rateObservation = player.observe(\.timeControlStatus) { [weak self] _, _ in
            Task { @MainActor in
                guard let self else { return }
                self.isPlaying = self.player.timeControlStatus != .paused
            }
        }
    }

    func load() async {
        do {
            let length = try await asset.load(.duration)
            duration = length.isNumeric ? length.seconds : 0
            guard try await !asset.loadTracks(withMediaType: .video).isEmpty else { failed = true; return }
            hasAudio = try await !asset.loadTracks(withMediaType: .audio).isEmpty
        } catch { if !Task.isCancelled { failed = true } }
    }

    /// Small stills for the timeline.
    func loadFrames(count: Int = 14) async {
        guard frames.isEmpty, duration > 0 else { return }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 200, height: 120)
        generator.requestedTimeToleranceBefore = .positiveInfinity
        generator.requestedTimeToleranceAfter = .positiveInfinity
        var loaded: [NSImage] = []
        for index in 0..<count {
            guard !Task.isCancelled else { return }
            if let still = try? await generator.image(at: Self.time(duration * (Double(index) + 0.5) / Double(count))) {
                loaded.append(NSImage(cgImage: still.image, size: .zero))
            }
        }
        frames = loaded
    }

    func toggle() {
        if isPlaying { player.pause() } else { play() }
    }

    /// Starts again from the beginning when the end has been reached.
    func play() {
        let start = range?.lowerBound ?? 0, end = range?.upperBound ?? duration
        guard duration > 0, playhead.time < start || playhead.time >= end - 0.05 else { player.play(); return }
        player.seek(to: Self.time(start), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            Task { @MainActor in if finished { self?.player.play() } }
        }
    }

    func stop() { player.pause() }

    /// Moves at the speed of the drag: a new position waits for the last seek to finish.
    func seek(to value: Double) {
        let time = min(max(value, 0), duration)
        playhead.time = time
        pendingSeek = time
        if !isSeeking { seekToPending() }
    }

    private func seekToPending() {
        guard let time = pendingSeek else { isSeeking = false; return }
        pendingSeek = nil
        isSeeking = true
        player.seek(to: Self.time(time), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in self?.seekToPending() }
        }
    }

    func skip(_ seconds: Double) { seek(to: playhead.time + seconds) }

    func step(_ frames: Int) {
        player.pause()
        player.currentItem?.step(byCount: frames)
    }

    // MARK: Trimming

    func beginTrimming() {
        player.pause()
        range = 0...max(duration, Self.shortestTrim)
    }
    func endTrimming() { range = nil }

    /// Moves one end of the kept part and shows the frame there.
    func setStart(_ value: Double) {
        guard let range else { return }
        let start = min(max(value, 0), range.upperBound - Self.shortestTrim)
        self.range = max(start, 0)...range.upperBound
        player.pause()
        seek(to: max(start, 0))
    }

    func setEnd(_ value: Double) {
        guard let range else { return }
        let end = max(min(value, duration), range.lowerBound + Self.shortestTrim)
        self.range = range.lowerBound...end
        player.pause()
        seek(to: end)
    }

    /// Nil when nothing would be cut off.
    var trimmedRange: CMTimeRange? {
        guard let range, range.lowerBound > 0 || range.upperBound < duration else { return nil }
        return CMTimeRange(start: Self.time(range.lowerBound), end: Self.time(range.upperBound))
    }

    private static func time(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 60_000) }

    deinit {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        player.pause()
    }
}

struct RecordingPlayer: View {
    let item: CaptureItem
    @ObservedObject var app: AppModel
    @ObservedObject var lights: HouseLights
    let showsControls: Bool
    @StateObject private var projector: Projector
    @State private var details: String?
    @State private var isSaving = false

    init(item: CaptureItem, app: AppModel, lights: HouseLights, showsControls: Bool) {
        self.item = item
        self.app = app
        self.lights = lights
        self.showsControls = showsControls
        _projector = StateObject(wrappedValue: Projector(url: item.url))
    }

    private var isTrimming: Bool { projector.range != nil }
    private func shows(_ edge: RoomEdge) -> Bool { isTrimming || showsControls || lights.edges.contains(edge) }

    var body: some View {
        ZStack {
            if projector.failed {
                ContentUnavailableView("Unable to Open Recording", systemImage: "video.slash",
                                       description: Text("The file may be damaged. Try opening it in QuickTime."))
            } else {
                VideoStage(projector: projector, title: item.caption, perform: perform)
                    .padding(.top, isTrimming ? EdgeReveal.topHeight + 20 : showsControls ? EdgeReveal.topHeight : 0)
                    .padding(.bottom, isTrimming ? EdgeReveal.bottomHeight + 20 : showsControls ? EdgeReveal.bottomHeight : 0)
                    .padding(.leading, isTrimming ? 28 : showsControls ? EdgeReveal.sideWidth : 0)
                    .padding(.trailing, isTrimming ? 28 : 0)
                    .animation(.spring(duration: 0.4, bounce: 0), value: isTrimming)
            }
            topBar.edgePanel(.top, isShown: shows(.top)).frame(maxHeight: .infinity, alignment: .top)
            Filmstrip(projector: projector, playhead: projector.playhead, toggleFullScreen: { app.mainWindow?.toggleFullScreen(nil) })
                .edgePanel(.bottom, isShown: !projector.failed && shows(.bottom))
                .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .task {
            await projector.load()
            if !projector.failed { projector.play() }
            details = await Thumbnails.details(for: item)
            await projector.loadFrames()
        }
        .onChange(of: isTrimming) { _, trimming in lights.isWorking = trimming }
        .onChange(of: projector.isPlaying, initial: true) { _, playing in lights.hidesIdlePointer = playing }
        .onReceive(app.editRequests) { perform(.trim) }
        .onDisappear {
            projector.stop()
            lights.isWorking = false
            lights.hidesIdlePointer = false
        }
    }

    @ViewBuilder private var topBar: some View {
        if let range = projector.range {
            HStack(spacing: 8) {
                Text("Trim").font(ScreenroomStyle.display(24))
                Text(verbatim: "\(RecordingClock.format(range.upperBound - range.lowerBound)) / \(RecordingClock.format(projector.duration))".leftToRight)
                    .font(.system(size: 13)).monospacedDigit().foregroundStyle(ScreenroomStyle.quietInk)
                    .padding(.leading, 4)
                Spacer(minLength: 12)
                Button("Cancel") { projector.endTrimming() }.buttonStyle(QuietButtonStyle()).disabled(isSaving)
                Button(isSaving ? "Trimming…" : "Save trimmed copy") { save() }
                    .buttonStyle(LampButtonStyle())
                    .disabled(isSaving || projector.trimmedRange == nil)
                    .help("Save a shorter copy. The original is kept.")
            }
            .roomBar()
        } else {
            RoomBar(title: item.caption, detail: details, back: app.closeCapture) {
                Button { app.copy([item]) } label: { Image(systemName: "doc.on.doc") }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                    .help("Copy").accessibilityLabel("Copy")
                ShareLink(item: item.url) { Image(systemName: "square.and.arrow.up") }
                    .help("Share").accessibilityLabel("Share")
                Button { app.revealInFinder(item) } label: { Image(systemName: "folder") }
                    .help(Text("Show in Finder")).accessibilityLabel("Show in Finder")
                Button { app.openInQuickTime(item) } label: { Image(systemName: "play.rectangle") }
                    .help("Open in QuickTime").accessibilityLabel("Open in QuickTime")
                Button("Trim") { perform(.trim) }
                    .buttonStyle(LampButtonStyle())
                    .disabled(projector.duration <= Projector.shortestTrim)
                    .help("Save a shorter copy. The original is kept.")
                    .padding(.leading, 6)
            }
            .buttonStyle(QuietButtonStyle())
        }
    }

    private func save() {
        guard let range = projector.trimmedRange else { return }
        projector.stop()
        isSaving = true
        Task {
            await app.trim(item, to: range)
            isSaving = false
        }
    }

    private func perform(_ action: VideoAction) {
        switch action {
        case .toggle: projector.toggle()
        case .skip(let seconds): projector.skip(seconds)
        case .frame(let count): projector.step(count)
        case .mute: if projector.hasAudio == true { projector.isMuted.toggle() }
        case .fullScreen: app.mainWindow?.toggleFullScreen(nil)
        case .trim: if !isTrimming, projector.duration > Projector.shortestTrim { projector.beginTrimming() }
        case .start: projector.setStart(projector.playhead.time)
        case .end: projector.setEnd(projector.playhead.time)
        case .neighbor(let step): if !isTrimming { app.showNeighbor(of: item, step: step) }
        case .leave:
            if isSaving { return }
            if isTrimming { projector.endTrimming() } else { app.leaveFullScreenOrCapture() }
        }
    }
}

enum VideoAction {
    case toggle, skip(Double), frame(Int), mute, fullScreen, trim, start, end, neighbor(Int), leave

    /// Letters come from the key's position, so they also work on keyboards that are not Latin.
    init?(keyCode: Int) {
        switch keyCode {
        case kVK_Space, kVK_ANSI_K: self = .toggle
        case kVK_LeftArrow: self = .skip(-5)
        case kVK_RightArrow: self = .skip(5)
        case kVK_ANSI_Comma: self = .frame(-1)
        case kVK_ANSI_Period: self = .frame(1)
        case kVK_UpArrow: self = .neighbor(-1)
        case kVK_DownArrow: self = .neighbor(1)
        case kVK_ANSI_M: self = .mute
        case kVK_ANSI_F: self = .fullScreen
        case kVK_ANSI_T, kVK_Return: self = .trim
        case kVK_ANSI_I: self = .start
        case kVK_ANSI_O: self = .end
        case kVK_Escape: self = .leave
        default: return nil
        }
    }
}

/// The video and nothing else. Click to play or pause; drag to move the window.
private struct VideoStage: NSViewRepresentable {
    let projector: Projector
    let title: String
    let perform: (VideoAction) -> Void

    func makeNSView(context: Context) -> StageView { StageView(player: projector.player) }
    func updateNSView(_ view: StageView, context: Context) {
        view.perform = perform
        view.setAccessibilityLabel(title)
    }

    final class StageView: NSView {
        var perform: ((VideoAction) -> Void)?
        private let playerLayer: AVPlayerLayer
        private var isPressed = false

        init(player: AVPlayer) {
            playerLayer = AVPlayerLayer(player: player)
            super.init(frame: .zero)
            wantsLayer = true
            playerLayer.videoGravity = .resizeAspect
            layer?.addSublayer(playerLayer)
            setAccessibilityElement(true)
            setAccessibilityRole(.button)
            setAccessibilityHelp(String(localized: "Press Space to play or pause. Use the arrow keys to skip, and T to trim."))
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override var acceptsFirstResponder: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.makeFirstResponder(self)
        }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            playerLayer.frame = bounds
            CATransaction.commit()
        }

        override func accessibilityPerformPress() -> Bool { perform?(.toggle); return true }

        override func mouseDown(with event: NSEvent) {
            window?.makeFirstResponder(self)
            isPressed = true
        }
        override func mouseDragged(with event: NSEvent) {
            guard isPressed else { return }
            isPressed = false
            window?.performDrag(with: event)
        }
        override func mouseUp(with event: NSEvent) {
            guard isPressed else { return }
            isPressed = false
            perform?(.toggle)
            if event.clickCount == 2 { perform?(.fullScreen) }
        }

        override func keyDown(with event: NSEvent) {
            guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
                  let action = VideoAction(keyCode: Int(event.keyCode)) else { super.keyDown(with: event); return }
            perform?(action)
        }
    }
}

/// The recording laid out as a strip of its own frames. It is the scrubber while
/// watching, and grows handles for trimming.
private struct Filmstrip: View {
    @ObservedObject var projector: Projector
    @ObservedObject var playhead: Projector.Playhead
    let toggleFullScreen: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button { projector.toggle() } label: {
                Image(systemName: projector.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 17)).frame(width: 22)
            }
            .help(projector.isPlaying ? "Pause" : "Play").accessibilityLabel(projector.isPlaying ? "Pause" : "Play")
            clock(playhead.time)
            strip.environment(\.layoutDirection, .leftToRight)
            clock(projector.duration)
            Button { projector.isMuted.toggle() } label: {
                Image(systemName: projector.hasAudio == false || projector.isMuted ? "speaker.slash" : "speaker.wave.2").frame(width: 20)
            }
            .disabled(projector.hasAudio != true)
            .help(audioHelp).accessibilityLabel(audioHelp)
            Button(action: toggleFullScreen) { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                .help("Full screen").accessibilityLabel("Full screen")
        }
        .buttonStyle(QuietButtonStyle())
        .padding(.horizontal, 14)
        .frame(height: EdgeReveal.bottomHeight)
        .background(ScreenroomStyle.wallBottom)
        .overlay(alignment: .top) { ScreenroomStyle.hairline.frame(height: 1) }
    }

    private var audioHelp: LocalizedStringKey {
        if projector.hasAudio == false { return "No audio track" }
        return projector.isMuted ? "Unmute" : "Mute"
    }

    private func clock(_ time: Double) -> some View {
        Text(verbatim: RecordingClock.format(time.rounded(.down)))
            .font(.system(size: 13, weight: .medium)).monospacedDigit().foregroundStyle(ScreenroomStyle.ink)
            .fixedSize()
    }

    private var strip: some View {
        GeometryReader { area in
            let width = area.size.width, length = max(projector.duration, 0.001)
            let x = { (time: Double) in width * min(max(time / length, 0), 1) }
            ZStack(alignment: .leading) {
                HStack(spacing: 0) {
                    ForEach(Array(projector.frames.enumerated()), id: \.offset) { _, frame in
                        Image(nsImage: frame).resizable().scaledToFill()
                            .frame(width: width / CGFloat(projector.frames.count), height: area.size.height).clipped()
                    }
                }
                .frame(width: width, height: area.size.height)
                .background(ScreenroomStyle.booth)
                if let range = projector.range {
                    ScreenroomStyle.booth.opacity(0.8).frame(width: x(range.lowerBound))
                    ScreenroomStyle.booth.opacity(0.8).frame(width: width - x(range.upperBound)).offset(x: x(range.upperBound))
                } else {
                    // What is still to come is dimmer than what has been shown.
                    ScreenroomStyle.booth.opacity(0.5).frame(width: width - x(playhead.time)).offset(x: x(playhead.time))
                }
                Capsule().fill(ScreenroomStyle.lamp).frame(width: 3, height: area.size.height + 8)
                    .offset(x: x(playhead.time) - 1.5)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { projector.seek(to: $0.location.x / width * length) })
            // Scrubbing works on the first click, even when coming from another app.
            .allowsWindowActivationEvents(true)
            .accessibilityElement()
            .accessibilityLabel("Position")
            .accessibilityValue(Text(verbatim: RecordingClock.format(playhead.time)))
            .accessibilityAdjustableAction { projector.skip($0 == .increment ? 5 : -5) }
            .overlay(alignment: .leading) {
                if let range = projector.range {
                    ZStack(alignment: .leading) {
                        VStack {
                            ScreenroomStyle.lamp.frame(height: 2)
                            Spacer(minLength: 0)
                            ScreenroomStyle.lamp.frame(height: 2)
                        }
                        .frame(width: max(x(range.upperBound) - x(range.lowerBound), 0)).offset(x: x(range.lowerBound))
                        .allowsHitTesting(false)
                        handle("Trim start", at: x(range.lowerBound) - 12, value: range.lowerBound, width: width, length: length, set: projector.setStart)
                        handle("Trim end", at: x(range.upperBound), value: range.upperBound, width: width, length: length, set: projector.setEnd)
                    }
                    .coordinateSpace(.named("strip"))
                }
            }
        }
        .frame(height: 40)
        // Trim handles sit just outside the frames they enclose.
        .padding(.horizontal, projector.range == nil ? 0 : 12)
    }

    private func handle(_ label: LocalizedStringKey, at x: CGFloat, value: Double, width: CGFloat, length: Double,
                        set: @escaping (Double) -> Void) -> some View {
        RoundedRectangle(cornerRadius: 3, style: .continuous).fill(ScreenroomStyle.lamp)
            .overlay { Capsule().fill(ScreenroomStyle.onLamp).frame(width: 2, height: 14) }
            .frame(width: 12, height: 40)
            .contentShape(Rectangle().inset(by: -5))
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("strip")).onChanged { set($0.location.x / width * length) })
            .allowsWindowActivationEvents(true)
            .offset(x: x)
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityValue(Text(verbatim: RecordingClock.format(value)))
            .accessibilityAdjustableAction { set(value + ($0 == .increment ? 0.5 : -0.5)) }
    }
}

import AppKit
import SwiftUI

/// Shows one capture. At first there is only the picture or the video. The controls
/// wait at the edges and come out when the pointer goes there.
struct RoomView: View {
    let item: CaptureItem
    @ObservedObject var model: AppModel
    @StateObject private var lights = HouseLights()
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    /// Nobody should have to find controls they cannot see with a pointer they do not use.
    private var isPinned: Bool { model.alwaysShowsControls || voiceOver }

    var body: some View {
        ZStack {
            room
            Group {
                if item.kind == .screenshot {
                    ScreenshotEditor(item: item, app: model, lights: lights, showsControls: isPinned)
                } else {
                    RecordingPlayer(item: item, app: model, lights: lights, showsControls: isPinned)
                }
            }
            .id(item.id)
            // A tool panel replaces the reel while editing.
            OwnFrame { Reel(current: item, model: model) }
                .frame(width: EdgeReveal.sideWidth)
                .edgePanel(.side, isShown: !lights.isWorking && shows(.side))
                // Between the bars, never over them.
                .padding(.top, shows(.top) ? EdgeReveal.topHeight : 0)
                .padding(.bottom, shows(.bottom) ? (item.kind == .recording ? EdgeReveal.bottomHeight : EdgeReveal.statusHeight) : 0)
                .animation(.spring(duration: 0.32, bounce: 0), value: lights.edges)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        // Behind everything: it hears the pointer wherever it is and never takes a click.
        .background(PointerTracker(lights: lights))
        .onChange(of: showsWindowButtons, initial: true) { _, visible in model.showWindowButtons(visible) }
        .onDisappear { model.showWindowButtons(true) }
    }

    private func shows(_ edge: RoomEdge) -> Bool { isPinned || lights.edges.contains(edge) }
    private var showsWindowButtons: Bool { lights.isWorking || shows(.top) }

    /// The walls: dark during the show, dimly lit when the pointer reaches for them,
    /// and fully lit for work.
    private var room: some View {
        let isUp = lights.isWorking || isPinned || !lights.edges.isEmpty
        return ZStack {
            ScreenroomStyle.wall
            ScreenroomStyle.dark.opacity(lights.isWorking ? 0 : isUp ? 0.45 : 1)
        }
        .animation(.easeInOut(duration: 0.45), value: isUp)
        .animation(.easeInOut(duration: 0.45), value: lights.isWorking)
        .accessibilityHidden(true)
    }
}

/// The bar along the top: the way back, what is showing, and what can be done with it.
struct RoomBar<Actions: View>: View {
    let title: String
    let detail: String?
    let back: () -> Void
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(spacing: 4) {
            Button(action: back) {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.backward")
                    Text("Library")
                }
            }
            .buttonStyle(QuietButtonStyle())
            .help("Back to library")
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Text(verbatim: title).font(.system(size: 13, weight: .semibold)).truncationMode(.middle)
                if let detail {
                    Text(verbatim: detail).font(.system(size: 12)).monospacedDigit()
                        .foregroundStyle(ScreenroomStyle.quietInk).layoutPriority(1)
                }
            }
            .lineLimit(1)
            .padding(.leading, 8)
            Spacer(minLength: 12)
            actions
        }
        .roomBar()
    }
}

extension View {
    /// Leaves room for the window's own buttons, which sit in the same strip.
    func roomBar() -> some View {
        foregroundStyle(ScreenroomStyle.ink)
            .modifier(WindowButtonSpace())
            .frame(height: EdgeReveal.topHeight)
            .background(ScreenroomStyle.wallTop)
            .overlay(alignment: .bottom) { ScreenroomStyle.hairline.frame(height: 1) }
    }
}

/// The window's buttons follow the language of the system, not of the app, so they can be
/// at either end of the bar.
struct WindowButtonSpace: ViewModifier {
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.windowButtonsAreOnRight) private var buttonsAreOnRight

    func body(content: Content) -> some View {
        let atStart = buttonsAreOnRight == (layoutDirection == .rightToLeft)
        content.padding(.leading, atStart ? 92 : 14).padding(.trailing, atStart ? 12 : 92)
    }
}

extension EnvironmentValues {
    @Entry var windowButtonsAreOnRight = false
}

/// Keeps a scrolling view inside its own frame. Otherwise it reaches under the title bar,
/// where it covers the top bar and takes its clicks.
struct OwnFrame<Content: View>: NSViewRepresentable {
    @ViewBuilder let content: Content

    func makeNSView(context: Context) -> NSHostingView<AnyView> {
        let view = NSHostingView(rootView: root(context))
        view.safeAreaRegions = []
        view.sizingOptions = []
        view.clipsToBounds = true
        return view
    }
    func updateNSView(_ view: NSHostingView<AnyView>, context: Context) { view.rootView = root(context) }
    private func root(_ context: Context) -> AnyView {
        AnyView(content.environment(\.self, context.environment))
    }
}

/// The other captures, as a strip of frames down the side.
private struct Reel: View {
    let current: CaptureItem
    @ObservedObject var model: AppModel

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: 14) {
                    ForEach(model.library.items) { item in
                        ReelFrame(item: item, isCurrent: item.id == current.id, edits: model.library.edits) { model.show(item) }
                            .id(item.id)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 18)
            }
            .onAppear { reader.scrollTo(current.id, anchor: .center) }
            .onChange(of: current.id) { _, id in withAnimation(.spring(duration: 0.35, bounce: 0)) { reader.scrollTo(id, anchor: .center) } }
        }
        .frame(width: EdgeReveal.sideWidth)
        .background(ScreenroomStyle.wall)
        .overlay(alignment: .trailing) { ScreenroomStyle.hairline.frame(width: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Other captures")
    }
}

private struct ReelFrame: View {
    let item: CaptureItem
    let isCurrent: Bool
    let edits: EditStore
    let open: () -> Void
    @State private var image: NSImage?
    @State private var isHovering = false

    var body: some View {
        Button(action: open) {
            VStack(spacing: 6) {
                PictureLight(isOn: isCurrent, width: 28)
                Group {
                    if let image {
                        Image(nsImage: image).resizable().scaledToFit()
                    } else {
                        ScreenroomStyle.booth.overlay { Image(systemName: item.kind.symbol).foregroundStyle(ScreenroomStyle.quietInk) }
                            .frame(height: 78)
                    }
                }
                .frame(maxHeight: 118)
                .brightness(isCurrent || isHovering ? 0 : -0.16)
                .overlay(alignment: .bottomLeading) { if item.kind == .recording { PlayMark().padding(5) } }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(item.title)
        .accessibilityLabel("Open \(item.kind.title): \(item.caption)")
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .task(id: item.url) { image = await Thumbnails.image(for: item, edits: edits) }
    }
}

/// The small lamp above a picture. It is on for the one you are looking at.
struct PictureLight: View {
    let isOn: Bool
    var width: CGFloat = 44

    var body: some View {
        Capsule().fill(ScreenroomStyle.lamp)
            .frame(width: isOn ? width : width * 0.4, height: 3)
            .opacity(isOn ? 1 : 0)
            .animation(.spring(duration: 0.25, bounce: 0), value: isOn)
            .accessibilityHidden(true)
    }
}

/// Marks a recording, with its length when known.
struct PlayMark: View {
    var length: String?

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "play.fill").font(.system(size: 8))
            if let length { Text(verbatim: length).font(.system(size: 11, weight: .semibold)).monospacedDigit() }
        }
        .foregroundStyle(ScreenroomStyle.ink)
        .padding(.horizontal, 6).frame(height: 18)
        .background(ScreenroomStyle.booth.opacity(0.88), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        .accessibilityHidden(true)
    }
}

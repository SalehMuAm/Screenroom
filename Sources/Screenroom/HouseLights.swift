import AppKit
import SwiftUI

/// The parts of the viewer that wait out of sight until the pointer comes near them.
enum RoomEdge: CaseIterable { case top, side, bottom }

enum EdgeReveal {
    /// How close the pointer must come before an edge appears.
    static let reach: CGFloat = 56
    static let topHeight: CGFloat = 52
    static let sideWidth: CGFloat = 164
    static let bottomHeight: CGFloat = 68
    /// Screenshots have less to say at the bottom than recordings.
    static let statusHeight: CGFloat = 36

    private static func depth(_ edge: RoomEdge) -> CGFloat {
        switch edge {
        case .top: return topHeight
        case .side: return sideWidth
        case .bottom: return bottomHeight
        }
    }

    /// The edges to show for a pointer position measured from the top left corner. An
    /// edge that is already showing stays until the pointer is clear of it.
    static func edges(near point: CGPoint, in size: CGSize, showing: Set<RoomEdge>, rightToLeft: Bool) -> Set<RoomEdge> {
        guard CGRect(origin: .zero, size: size).contains(point) else { return [] }
        return Set(RoomEdge.allCases.filter { edge in
            let distance: CGFloat
            switch edge {
            case .top: distance = point.y
            case .side: distance = rightToLeft ? size.width - point.x : point.x
            case .bottom: distance = size.height - point.y
            }
            return distance <= (showing.contains(edge) ? depth(edge) + 16 : reach)
        })
    }
}

/// Decides when the viewer's controls are visible. The lights stay down, with only the
/// capture on screen, until the pointer moves near an edge.
@MainActor
final class HouseLights: ObservableObject {
    @Published private(set) var edges: Set<RoomEdge> = []
    /// Editing and trimming need their tools in place all the time.
    @Published var isWorking = false
    /// Hides a resting pointer, as video players do.
    var hidesIdlePointer = false
    private var hiding: Task<Void, Never>?
    private var idling: Task<Void, Never>?

    func pointerMoved(to point: CGPoint, in size: CGSize, rightToLeft: Bool) {
        update(EdgeReveal.edges(near: point, in: size, showing: edges, rightToLeft: rightToLeft))
        idling?.cancel()
        guard hidesIdlePointer, edges.isEmpty, !isWorking else { return }
        idling = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            guard let self, hidesIdlePointer, edges.isEmpty, !isWorking else { return }
            NSCursor.setHiddenUntilMouseMoves(true)
        }
    }

    func pointerLeft() {
        idling?.cancel()
        update([])
    }

    /// Edges appear at once. They leave after a moment, so a pointer that slips off
    /// for an instant does not make them flicker.
    private func update(_ wanted: Set<RoomEdge>) {
        hiding?.cancel()
        if !wanted.isSubset(of: edges) { edges.formUnion(wanted) }
        guard wanted != edges else { return }
        hiding = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            self?.edges = wanted
        }
    }
}

/// Reports the pointer without getting in the way of clicks.
struct PointerTracker: NSViewRepresentable {
    let lights: HouseLights
    @Environment(\.layoutDirection) private var layoutDirection

    func makeNSView(context: Context) -> TrackingView { TrackingView() }
    func updateNSView(_ view: TrackingView, context: Context) {
        view.lights = lights
        view.rightToLeft = layoutDirection == .rightToLeft
    }

    final class TrackingView: NSView {
        weak var lights: HouseLights?
        var rightToLeft = false
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        }
        override func mouseMoved(with event: NSEvent) {
            lights?.pointerMoved(to: convert(event.locationInWindow, from: nil), in: bounds.size, rightToLeft: rightToLeft)
        }
        override func mouseExited(with event: NSEvent) { lights?.pointerLeft() }
    }
}

private struct EdgePanel: ViewModifier {
    let edge: RoomEdge
    let isShown: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var offset: CGSize {
        guard !isShown, !reduceMotion else { return .zero }
        switch edge {
        case .top: return CGSize(width: 0, height: -EdgeReveal.topHeight)
        case .side: return CGSize(width: -EdgeReveal.sideWidth, height: 0) // Offsets mirror by themselves.
        case .bottom: return CGSize(width: 0, height: EdgeReveal.bottomHeight)
        }
    }

    func body(content: Content) -> some View {
        // The panel stays in place while hidden, so its keyboard shortcuts keep working.
        content
            .offset(offset)
            .opacity(isShown ? 1 : 0)
            .allowsHitTesting(isShown)
            .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.32, bounce: 0), value: isShown)
    }
}

extension View {
    func edgePanel(_ edge: RoomEdge, isShown: Bool) -> some View { modifier(EdgePanel(edge: edge, isShown: isShown)) }
}

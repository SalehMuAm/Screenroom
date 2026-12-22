import AppKit
import Carbon
import SwiftUI

struct AnnotationCanvas: NSViewRepresentable {
    @ObservedObject var model: AnnotationEditorModel
    var leave: () -> Void = {}
    var showNeighbor: (Int) -> Void = { _ in }

    func makeNSView(context: Context) -> AnnotationCanvasView { AnnotationCanvasView(model: model) }
    func updateNSView(_ view: AnnotationCanvasView, context: Context) {
        view.model = model
        view.leave = leave
        view.showNeighbor = showNeighbor
        // A ring around the whole picture would frame what should stand alone.
        view.focusRingType = model.isEditing ? .default : .none
        view.keepImageInView()
        view.window?.invalidateCursorRects(for: view)
    }
}

@MainActor
final class AnnotationCanvasView: NSView, NSUserInterfaceValidations {
    var model: AnnotationEditorModel
    var leave: () -> Void = {}
    var showNeighbor: (Int) -> Void = { _ in }
    private var draft: ScreenshotAnnotation?
    private var draftCrop: CGRect?
    private var dragStart: CGPoint?
    private var movingOriginal: ScreenshotAnnotation?
    private var resizingHandle: Int?
    private var cropAction: CropAction?
    private var beforeMove: [ScreenshotAnnotation]?

    private enum CropAction { case draw, move(CGRect), resize(anchor: CGPoint) }

    init(model: AnnotationEditorModel) {
        self.model = model
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(String(localized: "Screenshot annotation canvas"))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var acceptsFirstResponder: Bool { true }
    override var undoManager: UndoManager? { model.history }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { bounds.fill() }

    /// Keys work as soon as the screenshot is on screen.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
    }

    override func accessibilityHelp() -> String? {
        model.isEditing
            ? String(localized: "Press Return to add the chosen annotation. Use the bracket keys to select one, arrow keys to move it, and Option with arrow keys to resize it.")
            : String(localized: "Press Return to edit this screenshot.")
    }

    override func accessibilityValue() -> Any? {
        let count = String(localized: "Annotations: \(model.annotations.count)")
        guard let selection = model.selection else { return count }
        return "\(count). " + String(localized: "Selected: \(selection.tool.title)")
    }

    @objc func undo(_ sender: Any?) { model.history.undo() }
    @objc func redo(_ sender: Any?) { model.history.redo() }
    @objc func copy(_ sender: Any?) { model.copy() }

    func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        switch item.action {
        case #selector(undo(_:)): return model.history.canUndo
        case #selector(redo(_:)): return model.history.canRedo
        case #selector(copy(_:)): return model.image != nil
        default: return true
        }
    }

    // MARK: Geometry

    private var visibleArea: CGRect { model.visibleArea }
    private var imageRect: CGRect {
        // Small captures are not blown up until they blur. Zoom goes further.
        let fitted = AnnotationGeometry.fittedRect(imageSize: visibleArea.size, in: bounds, inset: model.isEditing ? 28 : 0, maxScale: 2)
        guard model.zoom > 1 else { return fitted }
        let size = CGSize(width: fitted.width * model.zoom, height: fitted.height * model.zoom)
        return CGRect(x: bounds.midX - size.width / 2 + model.pan.width, y: bounds.midY - size.height / 2 + model.pan.height,
                      width: size.width, height: size.height)
    }
    private var scale: CGFloat { imageRect.width / max(visibleArea.width, 1) }
    private var tolerance: CGFloat { 7 / max(scale, 0.01) }

    private func imagePoint(from location: CGPoint) -> CGPoint {
        let point = AnnotationGeometry.imagePoint(from: location, imageRect: imageRect, imageSize: visibleArea.size)
        return CGPoint(x: point.x + visibleArea.minX, y: point.y + visibleArea.minY)
    }
    private func point(for event: NSEvent) -> CGPoint { imagePoint(from: convert(event.locationInWindow, from: nil)) }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(imageRect.intersection(bounds), cursor: !model.isEditing ? (model.zoom > 1 ? .openHand : .arrow) : model.tool == .select ? .arrow : .crosshair)
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let image = model.image, let context = NSGraphicsContext.current?.cgContext, scale > 0 else { return }
        context.saveGState()
        if model.isEditing {
            context.setShadow(offset: CGSize(width: 0, height: -3), blur: 16, color: NSColor.black.withAlphaComponent(0.35).cgColor)
        }
        // Transparent window corners show this instead of looking like part of the image.
        context.setFillColor(NSColor(white: 0.2, alpha: 1).cgColor)
        context.fill(imageRect)
        context.restoreGState()
        context.saveGState()
        context.translateBy(x: imageRect.minX, y: imageRect.minY)
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -visibleArea.minX, y: -visibleArea.minY)
        context.saveGState()
        context.clip(to: visibleArea)
        context.draw(image, in: CGRect(origin: .zero, size: model.imageSize))
        AnnotationRenderer.draw(model.annotations, over: image, in: context)
        if let draft { AnnotationRenderer.draw([draft], over: image, in: context) }
        context.restoreGState()
        // Handles may sit on the very edge of the picture, so they are not clipped to it.
        if model.isEditing {
            if model.tool == .select, let selected = model.selection { drawSelection(selected, in: context) }
            if model.tool == .crop { drawCrop(in: context) }
        }
        context.restoreGState()
    }

    private func drawSelection(_ selected: ScreenshotAnnotation, in context: CGContext) {
        context.setStrokeColor(NSColor.controlAccentColor.cgColor)
        context.setLineWidth(1.5 / scale)
        if selected.tool != .arrow && selected.tool != .line {
            context.setLineDash(phase: 0, lengths: [5 / scale, 4 / scale])
            let inset = selected.handles.isEmpty ? -5 / scale : 0
            context.stroke(selected.bounds.insetBy(dx: inset, dy: inset))
            context.setLineDash(phase: 0, lengths: [])
        }
        drawHandles(selected.handles, in: context)
    }

    private func drawHandles(_ points: [CGPoint], in context: CGContext) {
        context.setStrokeColor(NSColor.controlAccentColor.cgColor)
        context.setFillColor(NSColor.white.cgColor)
        context.setLineWidth(1.5 / scale)
        for point in points {
            let handle = CGRect(origin: point, size: .zero).insetBy(dx: -4.5 / scale, dy: -4.5 / scale)
            context.fillEllipse(in: handle)
            context.strokeEllipse(in: handle)
        }
    }

    private func drawCrop(in context: CGContext) {
        let crop = draftCrop ?? model.crop ?? visibleArea
        context.saveGState()
        context.addRect(visibleArea)
        context.addRect(crop)
        context.setFillColor(NSColor.black.withAlphaComponent(0.55).cgColor)
        context.fillPath(using: .evenOdd)
        context.restoreGState()
        context.setStrokeColor(NSColor.white.cgColor)
        context.setLineWidth(1 / scale)
        context.stroke(crop)
        drawHandles(AnnotationGeometry.corners(of: crop), in: context)
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        guard model.isEditing else {
            window?.makeFirstResponder(self)
            if event.clickCount == 2 { model.beginEditing() }
            return
        }
        let location = convert(event.locationInWindow, from: nil)
        // Handles sit on the image edge, so accept presses slightly outside it.
        guard model.image != nil, imageRect.insetBy(dx: -8, dy: -8).contains(location) else { return }
        window?.makeFirstResponder(self)
        let point = point(for: event)
        dragStart = point
        switch model.tool {
        case .select: beginSelection(at: point, clicks: event.clickCount)
        case .text: placeText(at: point)
        case .step:
            let step = model.newAnnotation(.step, points: [point])
            model.append(step.translated(by: .zero, inside: model.imageSize))
        case .crop: beginCrop(at: point)
        default: draft = model.newAnnotation(model.tool, points: [point])
        }
        needsDisplay = true
    }

    private func beginSelection(at point: CGPoint, clicks: Int) {
        if let selected = model.selection, let handle = nearestIndex(to: point, in: selected.handles) {
            resizingHandle = handle
            movingOriginal = selected
            beforeMove = model.annotations
            return
        }
        let hit = AnnotationGeometry.annotation(at: point, in: model.annotations, tolerance: tolerance)
        model.select(hit)
        movingOriginal = hit
        beforeMove = hit == nil ? nil : model.annotations
        if clicks == 2, let hit, hit.tool == .text {
            movingOriginal = nil
            beforeMove = nil
            editText(hit)
        }
    }

    private func beginCrop(at point: CGPoint) {
        let current = model.crop ?? visibleArea
        let corners = AnnotationGeometry.corners(of: current)
        if let corner = nearestIndex(to: point, in: corners) {
            cropAction = .resize(anchor: corners[(corner + 2) % 4])
        } else if model.crop != nil, current.contains(point) {
            cropAction = .move(current)
        } else {
            cropAction = .draw
        }
    }

    private func nearestIndex(to point: CGPoint, in points: [CGPoint]) -> Int? {
        points.firstIndex { hypot($0.x - point.x, $0.y - point.y) <= tolerance * 1.4 }
    }

    override func mouseDragged(with event: NSEvent) {
        guard model.isEditing else {
            // While viewing, dragging moves the zoomed picture, or the window.
            if model.zoom > 1 { pan(by: CGSize(width: event.deltaX, height: -event.deltaY)) } else { window?.performDrag(with: event) }
            return
        }
        guard let dragStart else { return }
        var point = point(for: event)
        let shift = event.modifierFlags.contains(.shift)
        if let cropAction {
            switch cropAction {
            case .draw: draftCrop = AnnotationGeometry.rect(from: dragStart, to: point)
            case .resize(let anchor): draftCrop = AnnotationGeometry.rect(from: anchor, to: point)
            case .move(let original): draftCrop = moved(original, by: CGSize(width: point.x - dragStart.x, height: point.y - dragStart.y))
            }
        } else if let original = movingOriginal, let index = model.annotations.firstIndex(where: { $0.id == original.id }) {
            if let resizingHandle {
                if shift { point = constrained(point, from: original, handle: resizingHandle) }
                model.annotations[index] = original.movingHandle(resizingHandle, to: point)
            } else {
                model.annotations[index] = original.translated(by: CGSize(width: point.x - dragStart.x, height: point.y - dragStart.y), inside: model.imageSize)
            }
        } else if var draft {
            if draft.tool == .pen || draft.tool == .highlight {
                if draft.tool == .highlight, shift {
                    draft.points = [dragStart, CGPoint(x: point.x, y: dragStart.y)]
                } else {
                    if let last = draft.points.last, hypot(last.x - point.x, last.y - point.y) < 0.75 / max(scale, 0.01) { return }
                    draft.points.append(point)
                }
            } else {
                if shift { point = clamped(AnnotationGeometry.constrainedEnd(start: dragStart, end: point, tool: draft.tool)) }
                draft.points = [dragStart, point]
            }
            self.draft = draft
        }
        needsDisplay = true
    }

    private func constrained(_ point: CGPoint, from original: ScreenshotAnnotation, handle: Int) -> CGPoint {
        let handles = original.handles
        let anchor = handles.count == 2 ? handles[1 - handle] : handles[(handle + 2) % 4]
        return clamped(AnnotationGeometry.constrainedEnd(start: anchor, end: point, tool: original.tool))
    }

    private func clamped(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(max(point.x, 0), model.imageSize.width), y: min(max(point.y, 0), model.imageSize.height))
    }

    private func moved(_ rect: CGRect, by delta: CGSize) -> CGRect {
        CGRect(x: min(max(rect.minX + delta.width, 0), model.imageSize.width - rect.width),
               y: min(max(rect.minY + delta.height, 0), model.imageSize.height - rect.height), width: rect.width, height: rect.height)
    }

    override func mouseUp(with event: NSEvent) {
        if let draft {
            let isFreehand = draft.tool == .pen || draft.tool == .highlight
            if isFreehand || (draft.points.count > 1 && hypot(draft.points[0].x - draft.points[1].x, draft.points[0].y - draft.points[1].y) > 1) {
                model.append(draft)
            }
        }
        // A click or a tiny drag must not replace a crop that is already set.
        if let draftCrop, draftCrop.width >= 8, draftCrop.height >= 8 { model.setCrop(draftCrop) }
        if let beforeMove, beforeMove != model.annotations {
            model.registerUndo(beforeMove, action: resizingHandle == nil ? String(localized: "Move Annotation") : String(localized: "Resize Annotation"))
        }
        endDrag()
    }

    private func endDrag() {
        draft = nil
        draftCrop = nil
        cropAction = nil
        dragStart = nil
        movingOriginal = nil
        resizingHandle = nil
        beforeMove = nil
        needsDisplay = true
    }

    // MARK: Zoom

    override func magnify(with event: NSEvent) {
        zoom(to: model.zoom * (1 + event.magnification), around: convert(event.locationInWindow, from: nil))
    }

    override func smartMagnify(with event: NSEvent) {
        zoom(to: model.zoom > 1 ? 1 : 3, around: convert(event.locationInWindow, from: nil))
    }

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            zoom(to: model.zoom * (1 + event.scrollingDeltaY * 0.01), around: convert(event.locationInWindow, from: nil))
        } else if model.zoom > 1 {
            let step: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 10
            pan(by: CGSize(width: event.scrollingDeltaX * step, height: -event.scrollingDeltaY * step))
        } else {
            super.scrollWheel(with: event)
        }
    }

    /// Keeps the pixel under the pointer in place.
    private func zoom(to value: CGFloat, around location: CGPoint) {
        let before = imageRect
        guard before.width > 0 else { return }
        let relative = CGPoint(x: (location.x - before.minX) / before.width, y: (location.y - before.minY) / before.height)
        model.setZoom(value)
        let after = imageRect
        pan(by: CGSize(width: location.x - (after.minX + relative.x * after.width), height: location.y - (after.minY + relative.y * after.height)))
    }

    /// Zooming out from the toolbar can leave the old offset too large.
    func keepImageInView() { pan(by: .zero) }

    private func pan(by delta: CGSize) {
        let size = imageRect.size
        // Stop at the edges so the image cannot be lost off screen.
        let limitX = max(0, (size.width - bounds.width) / 2 + 28), limitY = max(0, (size.height - bounds.height) / 2 + 28)
        model.pan = model.zoom <= 1 ? .zero : CGSize(width: min(max(model.pan.width + delta.width, -limitX), limitX),
                                                    height: min(max(model.pan.height + delta.height, -limitY), limitY))
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    // MARK: Keyboard

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard model.isEditing else { viewingKeyDown(with: event, flags: flags); return }
        switch Int(event.keyCode) {
        case kVK_Escape:
            if let beforeMove { model.annotations = beforeMove }
            // Escape backs out one step at a time: the drag, the crop, the selection, then editing.
            let wasIdle = dragStart == nil && model.tool != .crop && model.selectedID == nil
            if dragStart == nil && model.tool == .crop { model.tool = .select }
            endDrag()
            model.selectedID = nil
            if wasIdle { model.finishEditing() }
        case kVK_Delete, kVK_ForwardDelete: model.deleteSelection()
        case kVK_Return, kVK_ANSI_KeypadEnter: insertAtCenter()
        case kVK_ANSI_LeftBracket where flags.isEmpty: selectNext(-1)
        case kVK_ANSI_RightBracket where flags.isEmpty: selectNext(1)
        case kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow: nudge(Int(event.keyCode), flags: flags)
        default:
            guard flags.isEmpty, let tool = Self.tool(for: event) else { super.keyDown(with: event); return }
            model.tool = tool
        }
        needsDisplay = true
    }

    /// Before editing, a tool's letter starts editing with that tool in hand.
    private func viewingKeyDown(with event: NSEvent, flags: NSEvent.ModifierFlags) {
        switch Int(event.keyCode) {
        case kVK_Escape: leave()
        case kVK_Return, kVK_ANSI_KeypadEnter: model.beginEditing()
        case kVK_UpArrow, kVK_LeftArrow: showNeighbor(-1)
        case kVK_DownArrow, kVK_RightArrow: showNeighbor(1)
        default:
            guard flags.isEmpty, let tool = Self.tool(for: event) else { super.keyDown(with: event); return }
            model.beginEditing(with: tool)
        }
    }

    /// Letters come from the key's position when the keyboard layout is not Latin.
    private static func tool(for event: NSEvent) -> AnnotationTool? {
        guard let character = event.charactersIgnoringModifiers?.lowercased().first else { return nil }
        if character.isASCII { return AnnotationTool.allCases.first { $0.key == character } }
        let positions: [Int: AnnotationTool] = [
            kVK_ANSI_V: .select, kVK_ANSI_P: .pen, kVK_ANSI_H: .highlight, kVK_ANSI_A: .arrow, kVK_ANSI_L: .line,
            kVK_ANSI_R: .rectangle, kVK_ANSI_O: .ellipse, kVK_ANSI_T: .text, kVK_ANSI_N: .step, kVK_ANSI_B: .redact, kVK_ANSI_C: .crop
        ]
        return positions[Int(event.keyCode)]
    }

    /// Lets every tool be used without a pointer.
    private func insertAtCenter() {
        let area = visibleArea
        let center = CGPoint(x: area.midX, y: area.midY)
        let box = area.insetBy(dx: area.width * 0.35, dy: area.height * 0.35)
        switch model.tool {
        case .select:
            if let selected = model.selection, selected.tool == .text { editText(selected) }
        case .crop: model.tool = .select
        case .text: placeText(at: center)
        case .step: model.append(model.newAnnotation(.step, points: [center]))
        case .pen, .highlight, .line:
            model.append(model.newAnnotation(model.tool, points: [CGPoint(x: box.minX, y: box.midY), CGPoint(x: box.maxX, y: box.midY)]))
            model.tool = .select
        case .arrow, .rectangle, .ellipse, .redact:
            model.append(model.newAnnotation(model.tool, points: [CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.maxY)]))
            model.tool = .select
        }
    }

    private func selectNext(_ step: Int) {
        guard !model.annotations.isEmpty else { return }
        model.tool = .select
        let current = model.annotations.firstIndex { $0.id == model.selectedID }
        let count = model.annotations.count
        model.select(model.annotations[current.map { ($0 + step + count) % count } ?? (step > 0 ? 0 : count - 1)])
        NSAccessibility.post(element: self, notification: .valueChanged)
    }

    private func nudge(_ key: Int, flags: NSEvent.ModifierFlags) {
        let distance: CGFloat = flags.contains(.shift) ? 10 : 1
        let delta: CGSize
        switch key {
        case kVK_LeftArrow: delta = CGSize(width: -distance, height: 0)
        case kVK_RightArrow: delta = CGSize(width: distance, height: 0)
        case kVK_UpArrow: delta = CGSize(width: 0, height: distance)
        default: delta = CGSize(width: 0, height: -distance)
        }
        if model.tool == .crop {
            let crop = model.crop ?? visibleArea
            if flags.contains(.option) {
                // The top-left corner stays put; right and down arrows make the crop larger.
                let height = min(max(8, crop.height - delta.height), crop.maxY)
                model.setCrop(CGRect(x: crop.minX, y: crop.maxY - height,
                                     width: min(max(8, crop.width + delta.width), model.imageSize.width - crop.minX), height: height))
            } else { model.setCrop(moved(crop, by: delta)) }
        } else if let selected = model.selection {
            if flags.contains(.option), let last = selected.points.last, selected.tool.isTwoPoint {
                var resized = selected
                resized.points[resized.points.count - 1] = clamped(CGPoint(x: last.x + delta.width, y: last.y + delta.height))
                model.replace(resized, action: String(localized: "Resize Annotation"))
            } else {
                model.replace(selected.translated(by: delta, inside: model.imageSize), action: String(localized: "Move Annotation"))
            }
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, event.modifierFlags.contains(.command) else {
            return super.performKeyEquivalent(with: event)
        }
        // With Command applied, non-Latin layouts such as Arabic report Latin letters.
        let key = event.characters(byApplyingModifiers: .command)?.lowercased()
        if key == "z" {
            event.modifierFlags.contains(.shift) ? model.history.redo() : model.history.undo()
            needsDisplay = true
            return true
        }
        if key == "c" {
            model.copy()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    // MARK: Text

    private func placeText(at point: CGPoint) {
        let value = model.textToPlace.trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.isEmpty { model.append(model.newText(value, at: point)); return }
        askForText(title: String(localized: "Add Text"), detail: String(localized: "Enter the text to place on your screenshot."), initial: "") { [weak self] text in
            guard let self else { return }
            model.textToPlace = text
            model.append(model.newText(text, at: point))
        }
    }

    private func editText(_ annotation: ScreenshotAnnotation) {
        askForText(title: String(localized: "Edit Text"), detail: String(localized: "Change the text of this annotation."), initial: annotation.text) { [weak self] text in
            guard let self, let point = annotation.points.first else { return }
            model.replace(model.newText(text, at: point, id: annotation.id, color: annotation.color, fontSize: annotation.fontSize),
                          action: String(localized: "Edit Text"))
        }
    }

    private func askForText(title: String, detail: String, initial: String, completion: @escaping (String) -> Void) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: title)
        alert.addButton(withTitle: String(localized: "Cancel"))
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.stringValue = initial
        field.placeholderString = String(localized: "Your text")
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { completion(text) }
        }
    }
}

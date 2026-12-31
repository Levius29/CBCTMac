#if os(macOS)
import SwiftUI
import AppKit

struct PointerEvent {
    var point: CGPoint
    var delta: CGSize = .zero
    /// 0 sinistro, 1 destro, 2 centrale.
    var button = 0
    var option = false
    var clicks = 1
}

enum PointerAction {
    case down(PointerEvent), drag(PointerEvent), up(PointerEvent)
    case scroll(steps: Int, zoomDelta: CGFloat)
    case magnify(CGFloat)
}

/// SwiftUI non dà rotella e tasto destro: li raccoglie una NSView trasparente.
struct MouseSurface: NSViewRepresentable {
    let action: (PointerAction) -> Void
    func makeNSView(context: Context) -> Surface { let view = Surface(); view.action = action; return view }
    func updateNSView(_ view: Surface, context: Context) { view.action = action }

    final class Surface: NSView {
        var action: ((PointerAction) -> Void)?
        private var scrolled: CGFloat = 0
        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        private func pointer(_ event: NSEvent, button: Int) -> PointerEvent {
            PointerEvent(point: convert(event.locationInWindow, from: nil),
                         delta: CGSize(width: event.deltaX, height: event.deltaY),
                         button: button, option: event.modifierFlags.contains(.option), clicks: event.clickCount)
        }
        override func mouseDown(with event: NSEvent) { action?(.down(pointer(event, button: 0))) }
        override func mouseDragged(with event: NSEvent) { action?(.drag(pointer(event, button: 0))) }
        override func mouseUp(with event: NSEvent) { action?(.up(pointer(event, button: 0))) }
        override func rightMouseDown(with event: NSEvent) { action?(.down(pointer(event, button: 1))) }
        override func rightMouseDragged(with event: NSEvent) { action?(.drag(pointer(event, button: 1))) }
        override func rightMouseUp(with event: NSEvent) { action?(.up(pointer(event, button: 1))) }
        override func otherMouseDown(with event: NSEvent) { action?(.down(pointer(event, button: 2))) }
        override func otherMouseDragged(with event: NSEvent) { action?(.drag(pointer(event, button: 2))) }
        override func otherMouseUp(with event: NSEvent) { action?(.up(pointer(event, button: 2))) }
        override func magnify(with event: NSEvent) { action?(.magnify(event.magnification)) }
        override func scrollWheel(with event: NSEvent) {
            if event.modifierFlags.contains(.command) {
                // Uno scatto della rotella vale circa 1, contro le decine di punti del trackpad.
                action?(.scroll(steps: 0, zoomDelta: event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 10)))
                return
            }
            // Il trackpad manda tanti piccoli scatti: se ne fa uno ogni 8 punti.
            let unit: CGFloat = event.hasPreciseScrollingDeltas ? 8 : 1
            scrolled += event.scrollingDeltaY
            var steps = Int(scrolled / unit)
            if !event.hasPreciseScrollingDeltas, steps == 0, event.scrollingDeltaY != 0 {
                steps = event.scrollingDeltaY > 0 ? 1 : -1
                scrolled = 0
            } else {
                scrolled -= CGFloat(steps) * unit
            }
            if steps != 0 { action?(.scroll(steps: steps, zoomDelta: 0)) }
        }
    }
}
#endif

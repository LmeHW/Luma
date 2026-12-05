import AppKit
import SwiftUI

struct WidgetResizeHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { GripView() }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class GripView: NSView {
        private var startingFrame: NSRect?
        private var startingPointer = NSPoint.zero

        override init(frame: NSRect = .zero) {
            super.init(frame: frame)
            toolTip = "拖动调整窗口大小"
        }

        required init?(coder: NSCoder) { nil }

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .frameResize(position: .bottomRight, directions: .all))
        }

        override func draw(_ dirtyRect: NSRect) {
            NSColor.secondaryLabelColor.withAlphaComponent(0.55).setStroke()
            let lines = NSBezierPath()
            lines.lineWidth = 1.1
            lines.lineCapStyle = .round
            // Leave the mark just inside the panel's corner radius.
            for span in [10.0, 5.0] {
                lines.move(to: NSPoint(x: bounds.maxX - 8 - span, y: 8))
                lines.line(to: NSPoint(x: bounds.maxX - 8, y: 8 + span))
            }
            lines.stroke()
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            needsDisplay = true
        }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            window.makeKeyAndOrderFront(nil)
            startingFrame = window.frame
            startingPointer = window.convertPoint(toScreen: event.locationInWindow)
        }

        override func mouseDragged(with event: NSEvent) {
            guard let window, let frame = startingFrame else { return }
            let pointer = window.convertPoint(toScreen: event.locationInWindow)
            let width = max(window.minSize.width, frame.width + pointer.x - startingPointer.x)
            let height = max(window.minSize.height, frame.height - pointer.y + startingPointer.y)
            window.setFrame(
                NSRect(x: frame.minX, y: frame.maxY - height, width: width, height: height),
                display: true
            )
        }

        override func mouseUp(with event: NSEvent) {
            startingFrame = nil
        }
    }
}

#if os(macOS)
import AppKit

public enum MenuIcon {
    /// A tiny Thea: outlined when she is off, solid when she is listening, half of each when the call is on another device.
    public static func image(_ state: AppModel.Icon) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            let solid = state == .live || state == .muted, head = NSRect(x: 5.4, y: state == .muted ? 9.2 : 10.2, width: 7.2, height: 7.2), body = NSRect(x: 3.6, y: 0.6, width: 10.8, height: 9)
            NSColor.black.withAlphaComponent(state == .offline ? 0.4 : 1).set()
            for rect in [body, head] { let solid = solid || (state == .elsewhere && rect == head), shape = NSBezierPath(ovalIn: solid ? rect : rect.insetBy(dx: 0.65, dy: 0.65)); if solid { shape.fill() } else { shape.lineWidth = 1.3; shape.stroke() } }
            if solid || state == .elsewhere { NSGraphicsContext.current?.compositingOperation = .destinationOut }
            for x in [7.3, 9.6] { NSBezierPath(ovalIn: NSRect(x: x, y: head.midY - (state == .muted ? 0.45 : 1.1), width: 1.3, height: state == .muted ? 0.9 : 2.2)).fill() }
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            if state == .attention { NSBezierPath(ovalIn: NSRect(x: 13.4, y: 12.8, width: 4.4, height: 4.4)).fill() }
            if state == .muted { let slash = NSBezierPath(); slash.move(to: NSPoint(x: 2, y: 17)); slash.line(to: NSPoint(x: 16.5, y: 1.5)); slash.lineCapStyle = .round; NSGraphicsContext.current?.compositingOperation = .destinationOut; slash.lineWidth = 3.4; slash.stroke(); NSGraphicsContext.current?.compositingOperation = .sourceOver; slash.lineWidth = 1.5; slash.stroke() }
            return true
        }
        image.isTemplate = true; return image
    }
}
#endif

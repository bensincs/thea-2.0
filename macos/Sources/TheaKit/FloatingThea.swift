#if os(macOS)
import AppKit
import Combine
import SwiftUI

/// Thea on the desktop, above other windows. Click to talk or mute, drag to move.
@MainActor public final class FloatingThea {
    public static let shownKey = "floating", sizeKey = "floating.size", defaultSize = 180.0
    private let model: AppModel, openWindow: () -> Void, defaults: UserDefaults
    private var panel: NSPanel?, watching: AnyCancellable?

    public init(model: AppModel, defaults: UserDefaults = .standard, openWindow: @escaping () -> Void) {
        self.model = model; self.defaults = defaults; self.openWindow = openWindow
        watching = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: RunLoop.main).sink { [weak self] _ in self?.sync() }
        sync()
    }
    public var isShown: Bool { panel?.isVisible == true }
    /// Follows the settings, wherever they were changed.
    public func sync() {
        guard defaults.bool(forKey: Self.shownKey) else { panel?.orderOut(nil); panel = nil; return }
        let height = min(420, max(90, defaults.object(forKey: Self.sizeKey) as? Double ?? Self.defaultSize)), size = NSSize(width: (height * 240 / 270).rounded(), height: height.rounded())
        let window = panel ?? make(size)
        guard window.frame.size != size || !window.isVisible else { return }
        // Grow from her feet, and never end up somewhere unreachable.
        var frame = NSRect(x: window.frame.midX - size.width / 2, y: window.frame.minY, width: size.width, height: size.height)
        if let area = (window.screen ?? NSScreen.screens.first { $0.frame.intersects(frame) } ?? NSScreen.main)?.visibleFrame { frame = Self.keep(frame, inside: area) }
        window.setFrame(frame, display: true); window.orderFrontRegardless()
    }
    nonisolated static func keep(_ frame: NSRect, inside area: NSRect) -> NSRect { NSRect(x: max(area.minX, min(area.maxX - frame.width, frame.minX)), y: max(area.minY, min(area.maxY - frame.height, frame.minY)), width: frame.width, height: frame.height) }

    private func make(_ size: NSSize) -> NSPanel {
        let created = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        created.isOpaque = false; created.backgroundColor = .clear; created.hasShadow = false; created.hidesOnDeactivate = false; created.isReleasedWhenClosed = false
        created.level = .floating; created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let holder = Handle(frame: NSRect(origin: .zero, size: size)); holder.autoresizingMask = [.width, .height]
        let picture = NSHostingView(rootView: FloatingPicture(model: model)); picture.frame = holder.bounds; picture.autoresizingMask = [.width, .height]
        holder.addSubview(picture); holder.clicked = { [weak self] in self?.model.talk() }; holder.menuFor = { [weak self] in self?.menu() }
        created.contentView = holder
        if !created.setFrameUsingName("floating"), let area = NSScreen.main?.visibleFrame { created.setFrameOrigin(NSPoint(x: area.maxX - size.width - 24, y: area.minY + 12)) }
        created.setFrameAutosaveName("floating")
        panel = created; return created
    }
    private func menu() -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ action: @escaping () -> Void) { let item = ActionItem(title: title, run: action); menu.addItem(item) }
        if model.inCall { add(model.muted ? "Unmute" : "Mute") { [model] in model.talk() }; add("End call") { [model] in model.hangUp() } } else if let elsewhere = model.elsewhere { let item = ActionItem(title: elsewhere.meeting == true ? "In a meeting on another device" : "Continue on this Mac") { [model] in model.moveHere() }; menu.autoenablesItems = false; item.isEnabled = model.canMoveHere; menu.addItem(item) } else { add("Talk to Thea") { [model] in model.talk() } }
        menu.addItem(.separator()); add("Open Thea", openWindow); add("Hide from screen") { [defaults] in defaults.set(false, forKey: Self.shownKey) }
        return menu
    }
    private final class ActionItem: NSMenuItem {
        private let run: () -> Void
        init(title: String, run: @escaping () -> Void) { self.run = run; super.init(title: title, action: #selector(fire), keyEquivalent: ""); target = self }
        required init(coder: NSCoder) { fatalError() }
        @objc private func fire() { run() }
    }
    /// Tells a click from a drag, and leaves the empty corners to whatever is behind.
    struct Press {
        let mouse, window: NSPoint; private(set) var dragging = false
        init(mouse: NSPoint, window: NSPoint) { self.mouse = mouse; self.window = window }
        /// Where the window belongs, once the mouse has clearly moved.
        mutating func moved(to now: NSPoint) -> NSPoint? {
            if hypot(now.x - mouse.x, now.y - mouse.y) > 4 { dragging = true }
            return dragging ? NSPoint(x: window.x + now.x - mouse.x, y: window.y + now.y - mouse.y) : nil
        }
    }
    private final class Handle: NSView {
        var clicked: () -> Void = {}, menuFor: () -> NSMenu? = { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { let p = convert(point, from: superview), x = (p.x / bounds.width - 0.5) / 0.34, y = (p.y / bounds.height - 0.46) / 0.46; return x * x + y * y <= 1 ? self : nil }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            press = Press(mouse: NSEvent.mouseLocation, window: window.frame.origin)
        }
        // Moved by hand: AppKit's own window drag returns at once, which made every drag look like a click.
        override func mouseDragged(with event: NSEvent) {
            guard press != nil else { return }
            if let origin = press!.moved(to: NSEvent.mouseLocation) { window?.setFrameOrigin(origin) }
        }
        override func mouseUp(with event: NSEvent) { if press?.dragging == false { clicked() }; press = nil }
        private var press: Press?
        override func menu(for event: NSEvent) -> NSMenu? { menuFor() }
        override func isAccessibilityElement() -> Bool { true }
        override func accessibilityRole() -> NSAccessibility.Role? { .button }
        override func accessibilityLabel() -> String? { "Thea. Click to talk or mute." }
        override func accessibilityPerformPress() -> Bool { clicked(); return true }
    }
}
private struct FloatingPicture: View { @ObservedObject var model: AppModel; var body: some View { TheaView(mood: model.mood, speech: model.speech).help(model.label) } }
#endif

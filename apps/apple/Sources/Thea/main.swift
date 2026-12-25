// One app: a menu bar app on the Mac, and just the conversation on iPhone and iPad.
#if os(macOS)
import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI
import TheaKit
import UserNotifications

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, UNUserNotificationCenterDelegate {
    private let model = AppModel()
    private var item: NSStatusItem!
    private let popover = NSPopover()
    private var window: NSWindow?
    private var hotKeys: [EventHotKeyRef?] = []
    private var watching: AnyCancellable?, floating: FloatingThea?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Theme.apply(); AppIcon.follow()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.target = self; item.button?.action = #selector(toggle)
        popover.behavior = .transient
        let content = NSHostingController(rootView: Popover(model: model, openWindow: { [weak self] in self?.openWindow() }, quit: { NSApp.terminate(nil) }))
        content.sizingOptions = .preferredContentSize
        popover.contentViewController = content
        watching = model.objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in self?.drawIcon() }
        drawIcon(); registerHotKey()

        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        model.notify = { notice in
            let content = UNMutableNotificationContent()
            content.title = notice.title; content.body = String(notice.body.prefix(240)); content.sound = .default
            center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
        // Clicking her or pressing the shortcut shows the choice; it never takes the call by itself.
        model.onElsewhere = { [weak self] in self?.showPopover() }
        model.start(); Newer.shared.start { [model] in !model.inCall && model.state != .connecting && !model.audio.usedByApp && !model.camera.watched }; model.audio.start(); model.camera.start()
        floating = FloatingThea(model: model) { [weak self] in self?.openWindow() }
    }
    private var shown: AppModel.Icon?
    private func drawIcon() {
        item.button?.toolTip = "Thea · " + model.label
        guard shown != model.icon else { return }
        shown = model.icon
        item.button?.image = MenuIcon.image(model.icon); item.button?.image?.accessibilityDescription = "Thea: " + model.label
    }
    @objc private func toggle() {
        if popover.isShown { popover.performClose(nil); return }
        showPopover()
    }
    private func showPopover() {
        guard !popover.isShown, let button = item.button else { return }
        // It would otherwise copy the menu bar, which follows the wallpaper rather than the theme.
        popover.appearance = NSApp.effectiveAppearance
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        NSApp.activate(); popover.contentViewController?.view.window?.makeKey()
    }
    /// A closed window keeps nothing running.
    func windowWillClose(_ notification: Notification) { guard notification.object as? NSWindow === window else { return }; window?.contentViewController = nil; window = nil }
    private func openWindow() {
        popover.performClose(nil)
        if window == nil {
            let created = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 920, height: 700), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            created.title = "Thea"; created.titlebarAppearsTransparent = true; created.titleVisibility = .hidden; created.isReleasedWhenClosed = false; created.center()
            created.contentViewController = NSHostingController(rootView: MainWindow(model: model)); created.setContentSize(NSSize(width: 920, height: 700)); created.center()
            created.delegate = self; window = created
        }
        NSApp.activate(); window?.makeKeyAndOrderFront(nil)
    }
    /// Control-Option-T starts a call, then mutes and unmutes. Control-Option-M hides Thea from a meeting.
    /// Needs no Accessibility permission.
    private func registerHotKey() {
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            var key = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
            let pressed = key.id
            let delegate = Unmanaged<AppDelegate>.fromOpaque(context!).takeUnretainedValue()
            MainActor.assumeIsolated { if pressed == 2 { delegate.model.audio.othersHearThea.toggle() } else { delegate.model.talk() } }
            return noErr
        }, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), nil)
        for (id, code) in [(UInt32(1), kVK_ANSI_T), (2, kVK_ANSI_M)] {
            var key: EventHotKeyRef?
            RegisterEventHotKey(UInt32(code), UInt32(controlKey | optionKey), EventHotKeyID(signature: 0x54484541, id: id), GetApplicationEventTarget(), 0, &key)
            hotKeys.append(key)
        }
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.voice.session != nil else { return .terminateNow }
        Task { await model.voice.stop(); sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .sound] }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async { await MainActor.run { openWindow() } }
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
#else
import SwiftUI
import TheaKit

struct PhoneApp: App { var body: some Scene { WindowGroup { PhoneView() } } }
PhoneApp.main()
#endif

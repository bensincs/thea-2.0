import Combine
import SwiftUI
import TheaFigure

#if os(macOS)
/// Keeps the app's own icon in her colour, light or dark with the theme.
@MainActor public final class AppIcon {
    private static var watching: Set<AnyCancellable> = [], paused = false
    private static let key = "icon"
    private static var app: String? { let path = Bundle.main.bundlePath; return path.hasSuffix(".app") && FileManager.default.isWritableFile(atPath: path) ? path : nil }
    public static func follow() {
        Publishers.Merge(Appearance.shared.$look.map { _ in () }, NSApplication.shared.publisher(for: \.effectiveAppearance).map { _ in () }).debounce(for: .seconds(1), scheduler: RunLoop.main).sink { MainActor.assumeIsolated { draw() } }.store(in: &watching)
    }
    private static func draw() {
        let look = Appearance.shared.look, dark = NSApplication.shared.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua, name = look.valid.color + (dark ? " dark" : " light"), icon = image(look, dark: dark)
        NSApplication.shared.applicationIconImage = icon
        guard !paused, let app, UserDefaults.standard.string(forKey: key) != name || !FileManager.default.fileExists(atPath: app + "/Icon\r") else { return }
        if NSWorkspace.shared.setIcon(icon, forFile: app) { UserDefaults.standard.set(name, forKey: key) }
    }
    static func image(_ look: Look, dark: Bool) -> NSImage {
        let made = NSImage(size: NSSize(width: 512, height: 512)); for side in [32, 64, 128, 256, 512, 1024] { if let picture = Figure.appIcon(side, look: look, style: dark ? .dark : .light) { let rep = NSBitmapImageRep(cgImage: picture); rep.size = NSSize(width: side / 2, height: side / 2); made.addRepresentation(rep) } }; return made
    }
    /// macOS checks the app most strictly while it installs the camera, and an icon of its own fails that check.
    static func pause() { paused = true; if let app, FileManager.default.fileExists(atPath: app + "/Icon\r") { NSWorkspace.shared.setIcon(nil, forFile: app) } }
    static func resume() { paused = false; draw() }
}
#else
/// iPhones choose from icons built into the app; each has its own light, dark and tinted version.
@MainActor enum AppIcon {
    static func match(_ look: Look) {
        let app = UIApplication.shared, wanted = look.nearest == Look.colors[0].0 ? nil : "AppIcon-" + look.nearest
        guard app.supportsAlternateIcons, app.alternateIconName != wanted else { return }
        app.setAlternateIconName(wanted) { if let error = $0 { NSLog("The icon was not changed: \(error.localizedDescription)") } }
    }
}
#endif

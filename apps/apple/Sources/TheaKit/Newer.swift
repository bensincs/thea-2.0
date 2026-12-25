#if os(macOS)
import AppKit
import Sparkle
import SwiftUI

/// Keeps the downloaded app up to date, with Sparkle. It downloads by itself, and only restarts when nobody would notice.
@MainActor public final class Newer: NSObject, ObservableObject, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    public static let shared = Newer()
    /// A newer version than this one, once there is one.
    @Published public private(set) var version: String?
    /// Downloaded, and waiting for a quiet moment.
    @Published public private(set) var waiting = false
    private var controller: SPUStandardUpdaterController?, install: (() -> Void)?, watching: Timer?, asked = false
    /// Not in a call, and no other app is using her microphone or camera.
    private var free: () -> Bool = { true }
    public static var current: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }
    /// Only the downloaded app knows where downloads are. One built from source is updated with Git.
    public static var included: Bool { Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil }
    public func start(free: @escaping () -> Bool) {
        guard controller == nil, Self.included else { return }
        self.free = free; controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: self)
    }
    public var automatic: Bool {
        get { controller?.updater.automaticallyDownloadsUpdates ?? false }
        set { objectWillChange.send(); controller?.updater.automaticallyDownloadsUpdates = newValue }
    }
    /// Someone pressed Update, so only a call or a meeting holds it back.
    public func updateNow() { asked = true; if install != nil { finish() } else { NSApp.activate(); controller?.checkForUpdates(nil) } }
    public func look() { controller?.updater.checkForUpdateInformation() }
    private func hold(_ block: @escaping () -> Void) {
        install = block; waiting = true; watching?.invalidate()
        watching = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.finish() } }; finish()
    }
    private func finish() { guard let install, free(), asked || !NSApp.isActive else { return }; watching?.invalidate(); self.install = nil; waiting = false; install() }

    // With automatic updates off, the sidebar and Updates page say so instead of a window in the middle of something.
    public nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }
    public nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool { false }
    public func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) { version = item.displayVersionString }
    public func updaterDidNotFindUpdate(_ updater: SPUUpdater) { version = nil }
    public func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock block: @escaping () -> Void) -> Bool { version = item.displayVersionString; hold(block); return true }
    public func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem, untilInvokingBlock block: @escaping () -> Void) -> Bool { guard !free() else { return false }; asked = true; hold(block); return true }
}

/// What the server says about its own updates.
public struct ServerUpdates: Decodable, Equatable {
    public struct Step: Decodable, Equatable { public let version, state: String; public let message: String?; public var active: Bool { !["done", "failed"].contains(state) } }
    public let version: String?; public let latest, problem: String?; public let automatic: Bool?; public let step: Step?
}
struct NewerNotice: View {
    @ObservedObject var model: AppModel
    let open: () -> Void
    @ObservedObject private var newer = Newer.shared
    private var words: String? { model.updates?.step?.active == true ? "Updating the server…" : newer.version != nil || model.updates?.latest != nil ? "An update is ready" : nil }
    var body: some View {
        if let words { Button(action: open) { Text(words).font(.system(size: 12, weight: .semibold)).frame(maxWidth: .infinity, alignment: .leading).padding(10).background(accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle()) }.buttonStyle(.plain).padding(.top, 8) }
    }
}
/// Every part of Thea, its version, and how to bring it up to date.
struct VersionsBlock: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var newer = Newer.shared
    @ObservedObject private var audio: DeviceAudio
    init(model: AppModel) { self.model = model; audio = model.audio }
    private var server: ServerUpdates? { model.updates }
    private var step: ServerUpdates.Step? { server?.step }
    private var several: Bool { newer.version != nil && server?.latest != nil && step?.active != true }
    var body: some View {
        if let text = model.mismatch { Caution(text) }
        Block("Versions") {
            Row("Mac app", appWords) { if newer.waiting { Button("Restart now", action: newer.updateNow).disabled(model.inCall) } else if newer.version != nil, !several { Button("Update", action: newer.updateNow).buttonStyle(.borderedProminent) } }
            Row("Server", serverWords) { if step?.active == true { ProgressView().controlSize(.small) } else if server?.latest != nil, !several { Button(step?.state == "failed" ? "Try again" : "Update") { model.act("/api/updates/start") }.buttonStyle(.borderedProminent) } }
            if step?.state == "failed", step?.version == server?.latest, let text = step?.message { Caution(text) } else if let text = server?.problem { Caution(text) }
            if audio.outdated { Row("Audio devices", "The new version changes Thea Mic and Thea Speaker. Needs your password, and sound stops for a moment.") { Button("Update") { audio.install() }.disabled(model.inCall || audio.usedByApp) } }
            if several { Row("Everything", "The server first, then this app.") { Button("Update everything", action: model.updateEverything).buttonStyle(.borderedProminent) } }
            SwitchRow("Update automatically", "The server at night, a day after a release. This app when you are not using it.", Binding(get: { server?.automatic ?? newer.automatic }, set: { newer.automatic = $0; if server?.automatic != nil { model.act("/api/updates/automatic", ["on": $0]) } })).disabled(server?.automatic == nil && !Newer.included)
        } accessory: { Button("Check now") { newer.look(); model.act("/api/updates/check") }.disabled(step?.active == true) }
        .task { while !Task.isCancelled { await model.loadUpdates(); try? await Task.sleep(for: .seconds(step?.active == true ? 2 : 15)) } }
    }
    private var appWords: String {
        if !Newer.included { return "\(Newer.current), built from source. Update it with Git." }
        if newer.waiting { return "\(Newer.current). \(newer.version ?? "A new version") is ready, and starts when you are not using her." }
        return newer.version.map { "\(Newer.current). \($0) is available." } ?? "\(Newer.current), up to date."
    }
    private var serverWords: String {
        guard let server else { return model.online ? "An older version. On the server, run: thea update" : "Not connected." }
        let now = server.version ?? "Unknown version"
        switch step?.active == true ? step?.state : nil {
        case "preparing": return "\(now). Downloading and testing \(step!.version)…"
        case "waiting": return "\(now). \(step!.version) is ready, and starts when nobody is talking to her."
        case "switching": return "Restarting with \(step!.version)…"
        default: return server.latest.map { "\(now). \($0) is available." } ?? (server.automatic == nil ? "\(now). Updated by hand." : "\(now), up to date.")
        }
    }
}
#endif

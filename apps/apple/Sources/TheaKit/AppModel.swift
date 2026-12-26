#if os(macOS)
import AppKit
#endif
import Combine
import Foundation
import TheaFigure
import WebRTC

public struct Notice: Equatable { public let title, body: String }

@MainActor public final class AppModel: ObservableObject {
    @Published public internal(set) var online = false
    @Published public internal(set) var turns: [Turn] = []
    @Published public internal(set) var jobs: [Job] = []
    @Published public internal(set) var approvals: [Approval] = []
    @Published public internal(set) var brain: Brain?
    @Published public internal(set) var autonomy: Autonomy?
    @Published public internal(set) var releases: Releases?
    /// The kind of conversation the app and server have. It matches API in the server's version.ts.
    static let api = 1
    /// Set when the app and her server are too far apart to work together.
    @Published public internal(set) var mismatch: String?
    #if os(macOS)
    @Published public internal(set) var accounts: Accounts?
    @Published public internal(set) var updates: ServerUpdates?
    #endif
    @Published public internal(set) var whatsapp: WhatsAppStatus?
    @Published public internal(set) var identity: Identity?
    @Published public internal(set) var reminders: Reminders?
    @Published public internal(set) var config: ServerConfig?
    @Published public internal(set) var backup: BackupStatus?
    /// Her look and banner. Remembered here too, so she never flashes violet before connecting.
    @Published public private(set) var style = Style()
    private var savingStyle: Task<Void, Never>?
    @Published public internal(set) var state = VoiceState.off
    @Published public internal(set) var message: String?
    @Published public internal(set) var muted = false
    /// The one call Thea can have, wherever it is.
    @Published public internal(set) var call: VoiceStatus?
    /// What to do when someone tries to talk here while the call is elsewhere. It never moves by itself.
    public var onElsewhere: () -> Void = {}
    @Published public internal(set) var share = ShareStatus()
    @Published public internal(set) var cooldown = 0
    @Published public internal(set) var actionError: String?
    @Published public internal(set) var connectionError: String?
    @Published public var pairing = false

    /// Shown as a macOS notification by the app.
    public var notify: (Notice) -> Void = { _ in }
    public let api: API
    public let voice: VoiceClient
    #if os(macOS)
    public let audio: DeviceAudio
    public private(set) lazy var camera = TheaCamera(speech: speech, defaults: defaults)
    #endif
    public let speech = SpeechLevel()
    public let tailnet: Tailnet
    @Published public private(set) var searching = false
    @Published public private(set) var server: URL
    @Published public private(set) var meeting = false
    /// Thea's whiteboard, the same on every device, and whether it is in the camera picture.
    @Published public private(set) var whiteboard = WhiteboardView() { didSet { showWhiteboard() } }
    public func setWhiteboardOnCamera(_ on: Bool) { whiteboard.on = on; act("/api/whiteboard", ["on": on]) }
    public func wipeWhiteboard() { act("/api/whiteboard", ["clear": true]) }
    #if os(macOS)
    /// Saves the last sketch as a file Excalidraw can open and edit.
    public func saveSketch() {
        Task {
            do {
                let data = try await api.data("/api/whiteboard/sketch"), panel = NSSavePanel(); panel.nameFieldStringValue = "Thea sketch.excalidraw"; panel.canCreateDirectories = true
                NSApp.activate(); if panel.runModal() == .OK, let url = panel.url { try data.write(to: url) }
            } catch { actionError = error.localizedDescription }
        }
    }
    #endif
    public func savePicture(_ picture: CGImage) {
        #if os(macOS)
        let panel = NSSavePanel(); panel.nameFieldStringValue = "Thea whiteboard.png"; panel.canCreateDirectories = true; NSApp.activate()
        if panel.runModal() == .OK, let url = panel.url { do { try NSBitmapImageRep(cgImage: picture).representation(using: .png, properties: [:])?.write(to: url) } catch { actionError = error.localizedDescription } }
        #endif
    }
    private func showWhiteboard() {
        #if os(macOS)
        // Empty is still a whiteboard, so it can be hung on the wall before anything is on it.
        camera.annotation = whiteboard.on ? whiteboard.content ?? Annotation(html: "") : nil
        #endif
    }
    private var following: AnyCancellable?, watching: AnyCancellable?
    private let defaults: UserDefaults
    private var listening: Task<Void, Never>?
    private var loop: Task<Void, Never>?
    private var cooling: Task<Void, Never>?
    var attentionDelay = Duration.seconds(30)

    #if os(macOS)
    public init(api: API? = nil, voice: VoiceClient? = nil, audio: DeviceAudio? = nil, defaults: UserDefaults = .standard) {
        let tailnet = Tailnet(defaults: defaults), api = api ?? API(base: Server.saved(defaults), tailnet: tailnet)
        self.tailnet = tailnet; self.api = api; self.defaults = defaults; server = api.base
        self.voice = voice ?? VoiceClient(api: api)
        self.audio = audio ?? DeviceAudio(defaults: defaults)
        follow()
    }
    #else
    public init(defaults: UserDefaults = .standard) {
        tailnet = Tailnet(defaults: defaults); api = API(base: Server.saved(defaults), tailnet: tailnet); self.defaults = defaults; server = api.base
        voice = VoiceClient(api: api)
        follow()
    }
    #endif
    private var joining: AnyCancellable?
    private func follow() {
        if let kept = defaults.data(forKey: "style").flatMap({ try? JSONDecoder().decode(Style.self, from: $0) }) { show(kept) }
        joining = tailnet.$status.removeDuplicates().sink { [weak self] status in Task { @MainActor in self?.joined(status) } }
        #if os(macOS)
        self.voice.alternateFactory = { [weak self] in self?.audio.callFactory() }
        self.voice.sound = { [weak self] in self?.audio.takeSound() }
        // Another app picking up Thea's devices means a meeting; it can still be switched it by hand.
        watching = objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in guard let self, self.camera.mood != self.moodHere else { return }; self.camera.mood = self.moodHere }
        following = self.audio.$usedByApp.removeDuplicates().sink { [weak self] used in guard let self, self.audio.enabled else { return }; self.setMeeting(used) }
        self.audio.inCall = { [weak self] in self?.voice.session != nil }
        #endif
        self.voice.onState = { [weak self] in self?.state = $0; self?.message = $1; self?.measureSpeech() }
        self.voice.onMute = { [weak self] in self?.muted = $0 }
        self.voice.onShare = { [weak self] in self?.share = $0 }
        self.voice.onCooldown = { [weak self] in self?.cool($0) }
    }

    /// The call, when another device has it.
    public var elsewhere: VoiceStatus? {
        guard online, voice.session == nil, let call, let session = call.session, !voice.own.contains(session), call.state != .off, call.state != .error else { return nil }
        return call
    }
    public var canMoveHere: Bool { elsewhere != nil && elsewhere?.meeting != true && elsewhere?.state != .connecting && cooldown == 0 && state != .connecting }
    public func moveHere() { guard canMoveHere else { return }; Task { await voice.connect(moving: true) } }
    /// One line about the call on the other device.
    public var elsewhereHint: String {
        guard let elsewhere else { return "" }
        if elsewhere.meeting == true { return "She is in a meeting there. End that call before talking here." }
        if cooldown > 0 { return "You can move the call here in \(cooldown)s." }
        if state == .error, let message, !message.hasPrefix("Moved") { return message }
        return elsewhere.muted == true ? "Muted there. The microphone here is not in use." : "The microphone here is not in use."
    }
    public var inCall: Bool { ![.off, .error, .connecting].contains(state) }
    public var needsYou: [Job] { jobs.filter { $0.column == .needsYou } }
    public var running: [Job] { jobs.filter { $0.column == .running } }
    public var label: String {
        if !online { return "Reconnecting" }
        if let elsewhere { return elsewhere.device == nil ? "Live on another device" : "Live on your \(elsewhere.place)" }
        if cooldown > 0, voice.session == nil { return "Ready in \(cooldown)s" }
        if muted { return "Muted" }
        switch state { case .off: return "Ready"; case .connecting: return "Connecting"; case .listening: return "Listening"; case .working: return "Working"; case .speaking: return "Speaking"; case .error: return "Not connected" }
    }
    /// Awake here too while the call is on another device.
    public var mood: Mood {
        guard let elsewhere, !cheering else { return moodHere }
        switch elsewhere.state { case .connecting, .working: return .thinking; case .speaking: return .talking; default: return elsewhere.muted == true ? .asleep : .listening }
    }
    /// Asleep means she cannot hear anything here. Her webcam follows this, so she never looks attentive in the wrong room.
    var moodHere: Mood {
        if !online || !(inCall || state == .connecting) || muted { return cheering ? .happy : .asleep }
        if cheering { return .happy }
        switch state { case .connecting, .working: return .thinking; case .speaking: return .talking; default: return brain?.state == "working" && !meeting ? .thinking : .listening }
    }
    @Published private(set) var cheering = false
    private func cheer() {
        // Never bounce around on camera in the middle of someone's meeting.
        guard !meeting else { return }
        cheering = true; Task { [weak self] in try? await Task.sleep(for: .seconds(2.6)); self?.cheering = false }
    }
    public enum Icon: Equatable { case offline, idle, live, muted, attention, elsewhere }
    public var icon: Icon { !online ? .offline : inCall ? (muted ? .muted : .live) : elsewhere != nil ? .elsewhere : needsYou.isEmpty ? .idle : .attention }

    /// After signing in, moves to the Thea found on that network. Later launches keep whatever address is set.
    private func joined(_ status: Tailnet.Status) {
        guard defaults.bool(forKey: Self.looking), status.state == "running", let servers = status.servers, !servers.isEmpty, !searching, voice.session == nil else { return }
        searching = true
        Task {
            // Her machine may still be starting, so keep trying until she answers.
            while defaults.bool(forKey: Self.looking), tailnet.running, voice.session == nil {
                if let found = await Server.find(tailnet.status.servers ?? servers, tailnet: tailnet), voice.session == nil, (try? await use(server: found)) != nil { defaults.set(false, forKey: Self.looking); break }
                try? await Task.sleep(for: .seconds(3))
            }
            searching = false
        }
    }
    private static let looking = "tailscale.looking"
    public func signInToTailscale() { defaults.set(true, forKey: Self.looking); tailnet.start(); joined(tailnet.status) }
    public func start() {
        tailnet.resume()
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                do {
                    let boot = try await self.api.bootstrap()
                    self.apply(boot.snapshot)
                    let theirs = boot.api ?? 1; self.mismatch = theirs == Self.api ? nil : theirs < Self.api ? "Her server is too old for this app. Update the server." : "This app is too old for her server. Update the app."
                    // macOS withholds the stream response until its first byte, up to 15 seconds.
                    // Bootstrap already proved the connection, and the cursor replays anything missed.
                    self.online = true; self.connectionError = nil
                    Task { await self.refresh() }
                    try await self.api.events(after: boot.cursor) { self.receive($0) }
                } catch { self.connectionError = error.localizedDescription }
                self.online = false
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
    /// Checks the new server first, so a typo never drops a working connection.
    public func use(server url: URL) async throws {
        try await Server.check(url, tailnet: tailnet)
        await voice.stop()
        let old = loop; loop = nil; old?.cancel(); await old?.value
        api.point(to: url); server = url; defaults.set(url.absoluteString, forKey: Server.key)
        call = nil; turns = []; jobs = []; approvals = []; brain = nil; autonomy = nil; releases = nil; whatsapp = nil; identity = nil; reminders = nil; config = nil; backup = nil; pairing = false; actionError = nil
        #if os(macOS)
        accounts = nil; updates = nil
        #endif
        start()
    }
    /// A phone drops connections while it sleeps, so check at once when it wakes.
    public func reconnect() {
        tailnet.wake()
        guard voice.session == nil, let old = loop else { return }
        loop = nil; old.cancel()
        Task { await old.value; start() }
    }
    /// Follows Thea's voice only during a call.
    private func measureSpeech() {
        guard inCall else {
            #if os(macOS)
            if voice.session == nil { camera.say(nil) }
            #endif
            listening?.cancel(); listening = nil; speech.value = 0; return }
        guard listening == nil else { return }
        listening = Task { [weak self] in
            while !Task.isCancelled { guard let self else { return }; let level = await self.voice.speechLevel(); if Task.isCancelled { return }; if level != self.speech.value { self.speech.value = level }; try? await Task.sleep(for: .milliseconds(80)) }
        }
    }
    func apply(_ snapshot: Snapshot) {
        if let style = snapshot.style { received(style) }
        if let view = snapshot.whiteboard, view != whiteboard { whiteboard = view }
        call = snapshot.voice; turns = snapshot.turns; brain = snapshot.brain; approvals = snapshot.approvals ?? []; jobs = snapshot.jobs ?? []; autonomy = snapshot.autonomy
    }
    /// Only what she says aloud in this Mac's own call. The same feed carries WhatsApp and calls on other devices.
    nonisolated static func canCaption(_ turn: Turn, call: String?) -> Bool { call != nil && turn.session == call && turn.speaker == "assistant" }
    func receive(_ update: ServerUpdate) {
        switch update {
        case .turn(let turn):
            #if os(macOS)
            if Self.canCaption(turn, call: voice.session) { camera.say(turn.text) }
            #endif
            if let index = turns.firstIndex(where: { $0.id == turn.id }) { turns[index] = turn } else { turns = (turns + [turn]).suffix(50) }
        case .job(let job):
            let before = jobs.first { $0.id == job.id }
            if let index = jobs.firstIndex(where: { $0.id == job.id }) { jobs[index] = job } else { jobs.insert(job, at: 0) }
            considerNotice(before, job)
        case .brain(let value): brain = value
        case .autonomy(let value): autonomy = value
        case .approval(let value): approvals = approvals.filter { $0.id != value.id } + (value.status == "pending" ? [value] : [])
        case .voice(let status):
            call = status
            guard let session = voice.session, status.session == session else { return }
            if status.reconnect == true { Task { await voice.rotate() }; return }
            if status.state == .error || status.state == .off { Task { await voice.stop(status.message) } } else { state = status.state; message = status.message }
        case .reminder(let due): notify(Notice(title: "Thea", body: due.text))
        case .style(let next): received(next)
        case .whiteboard(let view): if view != whiteboard { whiteboard = view }
        case .other: break
        }
    }
    private var considering: [String: Task<Void, Never>] = [:]
    private func considerNotice(_ before: Job?, _ job: Job) {
        guard before?.state != job.state else { return }
        // It has moved on, so whatever was waiting to be said about it no longer matters.
        considering.removeValue(forKey: job.id)?.cancel()
        if job.state == "done" { cheer(); notify(Notice(title: "Finished: " + job.title, body: job.result ?? job.update)) }
        guard job.column == .needsYou else { return }
        // Thea answers most of these herself, so only interrupt if it is still waiting.
        considering[job.id] = Task { [weak self, attentionDelay] in
            try? await Task.sleep(for: attentionDelay)
            guard !Task.isCancelled, let self, let now = self.jobs.first(where: { $0.id == job.id }), now.state == job.state else { return }
            self.notify(Notice(title: (now.state == "failed" ? "Failed: " : "Needs you: ") + now.title, body: now.openQuestion?.text ?? now.error ?? now.update))
        }
    }
    private func cool(_ seconds: Int) {
        cooldown = seconds; cooling?.cancel()
        cooling = Task { [weak self] in
            while let self, self.cooldown > 0 { try? await Task.sleep(for: .seconds(1)); if Task.isCancelled { return }; self.cooldown -= 1 }
        }
    }

    public func setMeeting(_ on: Bool) { guard meeting != on else { return }; meeting = on; voice.setMeeting(on) }
    public func talk() {
        guard online else { return }
        if elsewhere != nil { onElsewhere(); return }
        if voice.connected { voice.toggleMute(); return }
        // A second press while connecting must not cancel and waste the one session per minute.
        guard voice.session == nil, cooldown == 0 else { return }
        Task { await voice.connect() }
    }
    /// Set by the Action Button, Siri or a shortcut. Waits for the connection, then starts a call.
    /// If the call is on another device, the screen offers to move it instead.
    public func talkWhenReady() {
        waitingToTalk?.cancel()
        waitingToTalk = Task { [weak self] in
            for _ in 0..<150 {
                guard let self, !Task.isCancelled, !self.inCall, self.state != .connecting else { return }
                if self.online { if self.elsewhere == nil { self.talk() }; return }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }
    private var waitingToTalk: Task<Void, Never>?
    public func hangUp() { Task { await voice.stop() } }
    public func toggleShare(_ source: ShareSource) { Task { await voice.toggleShare(source) } }
    #if os(iOS)
    public func flipCamera() { Task { await voice.flipCamera() } }
    #endif

    public func act(_ path: String, _ body: [String: Any] = [:]) {
        actionError = nil
        Task { do { try await api.post(path, body); await refresh() } catch { actionError = error.localizedDescription } }
    }
    public func act(on job: Job, _ action: String, answer: String = "") {
        var body: [String: Any] = ["revision": job.updated, "answer": answer]
        if let question = job.question { body["questionId"] = question.id }
        act("/api/jobs/\(job.id)/\(action)", body)
    }
    /// True once the server has saved the change.
    public func save(_ body: [String: Any], to path: String) async -> Bool {
        actionError = nil
        do { try await api.post(path, body); await refresh(); return true } catch { actionError = error.localizedDescription; return false }
    }
    private func show(_ next: Style) {
        guard style != next || Appearance.shared.look != next.look.valid else { return }
        style = next; Appearance.shared.look = next.look.valid; defaults.set(try? JSONEncoder().encode(next), forKey: "style")
        #if os(macOS)
        camera.banner = next.banner
        #endif
    }
    /// News from the server, unless something is being changed here right now.
    func received(_ next: Style) { if savingStyle == nil { show(next) } }
    /// Shows at once and saves when the slider or typing settles.
    public func restyle(_ change: (inout Style) -> Void) {
        var next = style; change(&next); guard next != style else { return }; show(next); savingStyle?.cancel()
        savingStyle = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450)); guard let self, !Task.isCancelled else { return }
            let look = self.style.look.valid, banner = self.style.banner, words = banner.text.trimmingCharacters(in: .whitespacesAndNewlines)
            var body: [String: Any] = ["color": banner.color, "size": banner.size, "shape": banner.shape.rawValue, "icon": banner.icon]; if !words.isEmpty { body["text"] = words }
            do { try await self.api.post("/api/style", ["look": ["color": look.color, "head": look.head], "banner": body]) } catch { if !Task.isCancelled { self.actionError = "Her new look is not saved yet: " + error.localizedDescription } }
            if !Task.isCancelled { self.savingStyle = nil }
        }
    }
    /// Lets the probe picture the menu during a call without making one.
    public func previewCall(_ on: Bool, meeting quiet: Bool = true, as state: VoiceState = .listening, muted: Bool = false, level: Float = 0) { self.state = on ? state : .off; meeting = on && quiet; self.muted = muted; speech.value = level }
    public func clearError() { if actionError != nil { actionError = nil } }
    /// Returns the recovery key, which nothing else ever sees again.
    public func setUpBackups(_ account: String) async throws -> String {
        let reply = try await api.post("/api/backup/setup", ["account": account], timeout: 300); await refresh()
        guard let key = reply["key"] as? String else { throw FeedError("The server did not return a recovery key.") }
        return key
    }
    public func loadConfig() async { if online, let value: ServerConfig = try? await api.get("/api/settings") { config = value } }
    /// Nil once the server has tried it and saved it; otherwise what was wrong.
    public func configure(_ change: [String: Any]) async -> String? {
        do { try await api.post("/api/settings", change, timeout: 90); await loadConfig(); return nil } catch { await loadConfig(); return error.localizedDescription }
    }
    #if os(macOS)
    func loadUpdates() async { if online, let value: ServerUpdates = try? await api.get("/api/updates"), value != updates { updates = value } }
    /// The server first, because an app may need the newer one. A server that fails leaves the app alone.
    func updateEverything() {
        Task {
            do { try await api.post("/api/updates/start") } catch { actionError = error.localizedDescription; return }
            repeat { try? await Task.sleep(for: .seconds(2)); await loadUpdates() } while updates?.step?.active == true || !online
            if updates?.step?.state == "done" { Newer.shared.updateNow() }
        }
    }
    #endif
    /// WhatsApp and self-updates have no event stream.
    public func refresh() async {
        guard online else { return }
        if let value: WhatsAppStatus = try? await api.get("/api/whatsapp" + (pairing ? "?pair=1" : "")) { whatsapp = value }
        if let value: BackupStatus = try? await api.get("/api/backup"), value != backup { backup = value }
        if let value: Reminders = try? await api.get("/api/reminders"), value != reminders { reminders = value }
        if let value: Identity = try? await api.get("/api/identity"), value != identity { identity = value }
        if let value: Releases = try? await api.get("/api/releases") { releases = value }
        #if os(macOS)
        await loadUpdates()
        #endif
    }
}

#if os(macOS)
import SwiftUI
import TheaFigure
import WebRTC

struct VideoPreview: NSViewRepresentable {
    let track: RTCVideoTrack
    func makeCoordinator() -> Holder { Holder() }
    final class Holder { var track: RTCVideoTrack? }
    func makeNSView(context: Context) -> RTCMTLNSVideoView { RTCMTLNSVideoView(frame: .zero) }
    func updateNSView(_ view: RTCMTLNSVideoView, context: Context) {
        guard context.coordinator.track !== track else { return }
        context.coordinator.track?.remove(view); track.add(view); context.coordinator.track = track
    }
    static func dismantleNSView(_ view: RTCMTLNSVideoView, coordinator: Holder) { coordinator.track?.remove(view) }
}

public struct Popover: View {
    @ObservedObject var model: AppModel
    let openWindow: () -> Void, quit: () -> Void
    public init(model: AppModel, openWindow: @escaping () -> Void, quit: @escaping () -> Void) { self.model = model; self.openWindow = openWindow; self.quit = quit }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Text("Thea").font(.system(size: 15, weight: .semibold))
                Circle().fill(model.online ? .green : .gray).frame(width: 6, height: 6)
                Text(model.online ? "Connected" : "Reconnecting").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if model.brain?.state == "working" { Button("Stop work") { model.act("/api/brain/stop") }.buttonStyle(.plain).font(.caption).foregroundStyle(.orange) }
            }.padding(.horizontal, 16).padding(.top, 14)

            Button(action: model.talk) { TheaView(mood: model.mood, speech: model.speech).frame(width: 142, height: 160).contentShape(Rectangle()) }
                .buttonStyle(.plain).disabled(!model.online || (model.cooldown > 0 && !model.inCall))
                .accessibilityLabel(model.elsewhere != nil ? model.label : model.inCall ? (model.muted ? "Unmute microphone" : "Mute microphone") : "Start talking").padding(.top, 6)
            Text(model.label).font(.system(size: 16, weight: .medium)).padding(.top, 4).monospacedDigit()
            Text(hint).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.top, 3).padding(.horizontal, 24)

            if model.elsewhere != nil { Button("Continue on this Mac", action: model.moveHere).buttonStyle(.borderedProminent).tint(violet.opacity(0.6)).disabled(!model.canMoveHere).padding(.top, 12).accessibilityHint("Ends the call on the other device") }
            HStack(spacing: 14) {
                CallButton(title: model.muted ? "Unmute" : "Mute", symbol: model.muted ? "mic.slash.fill" : "mic.fill", active: model.muted, action: model.talk)
                CallButton(title: "Camera", symbol: "video.fill", active: model.share.source == .camera) { model.toggleShare(.camera) }.disabled(model.share.busy)
                CallButton(title: "Screen", symbol: "rectangle.on.rectangle", active: model.share.source == .screen) { model.toggleShare(.screen) }.disabled(model.share.busy)
                CallButton(title: "End", symbol: "phone.down.fill", tint: Color(red: 1, green: 0.55, blue: 0.55), action: model.hangUp)
            }.disabled(!model.inCall).padding(.vertical, 14)

            Toggle(isOn: Binding(get: { model.meeting }, set: { model.setMeeting($0) })) {
                VStack(alignment: .leading, spacing: 1) { Text("Meeting mode").font(.system(size: 12, weight: .medium)); Text(model.meeting ? "Quiet unless named. Only you can make her act." : "Thea answers normally.").font(.system(size: 10)).foregroundStyle(.secondary) }.frame(maxWidth: .infinity, alignment: .leading)
            }.toggleStyle(.switch).controlSize(.mini).padding(.horizontal, 16).padding(.bottom, 12)
            DeviceStrip(audio: model.audio)
            if let track = model.share.track, let source = model.share.source {
                VideoPreview(track: track).frame(height: 150).clipShape(RoundedRectangle(cornerRadius: 10))
                    .scaleEffect(x: source == .camera ? -1 : 1).padding(.horizontal, 16).padding(.bottom, 12).accessibilityLabel("Your \(source.rawValue) preview")
            }
            Divider().opacity(0.5)
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if model.turns.isEmpty { Text("Your conversation will appear here.").foregroundStyle(.secondary) }
                        ForEach(model.turns.suffix(8)) { turn in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(turn.speaker == "user" ? "You" : "Thea").font(.system(size: 10, weight: .semibold)).foregroundStyle(turn.speaker == "user" ? .secondary : violet)
                                Text(turn.text.trimmingCharacters(in: .whitespacesAndNewlines) + (turn.complete ? "" : " …")).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            }.id(turn.id)
                        }
                    }.font(.system(size: 12)).frame(maxWidth: .infinity, alignment: .leading).padding(16)
                }.frame(height: 168)
                .onAppear { scroll.scrollTo(model.turns.last?.id, anchor: .bottom) }
                .onChange(of: model.turns) { scroll.scrollTo(model.turns.last?.id, anchor: .bottom) }
            }
            if !model.needsYou.isEmpty || !model.running.isEmpty {
                Divider().opacity(0.5)
                VStack(spacing: 8) { ForEach((model.needsYou + model.running).prefix(3)) { JobRow(job: $0, model: model, compact: true) } }.padding(12)
            }
            if let error = model.actionError { Text(error).font(.caption).foregroundStyle(.orange).padding(.horizontal, 16).padding(.bottom, 8) }
            Divider().opacity(0.5)
            HStack {
                Button("Open Thea", action: openWindow)
                Spacer()
                Text("⌃⌥T to talk")
                Spacer()
                Button("Quit", action: quit)
            }.buttonStyle(.plain).font(.caption).foregroundStyle(.secondary).padding(.horizontal, 16).padding(.vertical, 11)
        }.frame(width: 340).background(ink).foregroundStyle(.white).preferredColorScheme(.dark)
    }
    private var hint: String {
        if !model.online { return model.server == API.defaultBase ? "Check that Rex is connected and forwarding port 4310." : "Cannot reach \(model.server.host ?? "the server"). Check Settings." }
        if model.elsewhere != nil { return model.elsewhereHint }
        if let text = model.message ?? model.share.message { return text }
        if model.cooldown > 0, !model.inCall { return "Foundry allows one new call a minute." }
        if model.inCall, model.meeting, !model.muted { return "Listening quietly. Say “Thea” to ask her." }
        return model.inCall ? "Click Thea to \(model.muted ? "unmute" : "mute")" : model.state == .connecting ? "This takes a few seconds" : "Click to talk"
    }
}

struct JobRow: View {
    let job: Job
    @ObservedObject var model: AppModel
    var compact = false
    @State private var open = false
    @State private var answer = ""
    private var color: Color { switch job.column { case .needsYou: .orange; case .running: violet; case .ready: .gray; case .done: .green } }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { open.toggle() } label: {
                HStack(alignment: .top, spacing: 9) {
                    Circle().fill(color).frame(width: 7, height: 7).padding(.top, 4)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(job.title).font(.system(size: 12, weight: .medium)).lineLimit(open ? nil : 1)
                        Text((job.state == "failed" ? "Failed · " : job.state == "cancelled" ? "Cancelled · " : "") + job.update).font(.caption).foregroundStyle(.secondary).lineLimit(open ? nil : 1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: open ? "chevron.up" : "chevron.down").font(.system(size: 9)).foregroundStyle(.tertiary).padding(.top, 4)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHint(open ? "Hide details" : "Show details")
            if open {
                Group {
                    if !compact { detail("Directory", job.cwd ?? job.repo); detail("Request", job.prompt) }
                    if let question = job.openQuestion { detail(question.kind == "approval" ? "Review requested" : "Question", question.text) }
                    if let error = job.error { detail("Error", error) }
                    if let result = job.result { detail("Result", result) }
                    if !compact, let run = job.run { detail("Worker", "Attempt \(run.attempt)" + [run.sessionName, run.branch].compactMap { $0 }.map { " · " + $0 }.joined()) }
                    if job.openQuestion?.kind == "question" {
                        HStack { TextField("Your answer", text: $answer).textFieldStyle(.roundedBorder).onSubmit(send); Button("Send", action: send).disabled(answer.trimmingCharacters(in: .whitespaces).isEmpty) }
                    }
                    HStack {
                        if job.canApprove { Button("Approve") { model.act(on: job, "approve") }.buttonStyle(.borderedProminent).tint(violet.opacity(0.6)) }
                        if job.state == "failed" { Button("Retry") { model.act(on: job, "retry") } }
                        if !job.isFinished { Button("Cancel job", role: .destructive) { model.act(on: job, "cancel") } }
                    }.controlSize(.small).disabled(!model.online)
                }.padding(.leading, 16)
            }
        }.padding(10).background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 9))
    }
    private func send() { guard !answer.trimmingCharacters(in: .whitespaces).isEmpty else { return }; model.act(on: job, "answer", answer: answer); answer = "" }
    private func detail(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) { Text(title).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary); Text(text).font(.system(size: 11)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
    }
}

/// Shown in the popover only while another app is using Thea's devices, or something is wrong.
struct DeviceStrip: View {
    @ObservedObject var audio: DeviceAudio
    var body: some View {
        if audio.error != nil || (audio.enabled && audio.usedByApp) {
            VStack(alignment: .leading, spacing: 6) {
                if audio.enabled, audio.usedByApp { HStack { Text("Another app is using Thea").font(.system(size: 12, weight: .medium)); Spacer(); Toggle("Others hear Thea", isOn: $audio.othersHearThea).toggleStyle(.switch).controlSize(.mini).font(.caption) } }
                if let error = audio.error { Text(error).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(10).background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 9)).padding(.horizontal, 12).padding(.bottom, 12)
        }
    }
}

struct DevicesPage: View {
    @ObservedObject var audio: DeviceAudio
    @ObservedObject var model: AppModel
    private var busy: Bool { model.voice.session != nil }
    var body: some View {
        if let error = audio.error { Text(error).font(.system(size: 12)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
        VStack(alignment: .leading, spacing: 12) {
            Text("Thea's microphone and speaker").font(.system(size: 13, weight: .medium))
            Picker("Thea hears", selection: $audio.microphone) { Text("Same as Mac").tag(""); ForEach(audio.microphones) { Text($0.name).tag($0.id) } }
            if audio.running { level(audio.microphoneLevel) }
            Picker("Thea speaks on", selection: $audio.speaker) { Text("Same as Mac").tag(""); ForEach(audio.speakers) { Text($0.name).tag($0.id) } }
            if audio.waitsForNextCall { Text("This starts with your next call to Thea.").font(.caption).foregroundStyle(.orange) }
        }.font(.system(size: 12)).card()
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: Binding(get: { audio.enabled && audio.installed }, set: { audio.setVirtualDevices($0) })) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Use Thea in other apps").font(.system(size: 13, weight: .medium))
                    Text(explanation).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.disabled(busy)
            if busy { Text("End your call with Thea to change this.").font(.caption).foregroundStyle(.secondary) }
            if audio.enabled, audio.installed {
                row("Thea Mic", "your microphone + Thea's voice"); row("Thea Speaker", "your speaker + Thea hears it")
                if audio.running { level(audio.meetingLevel) }
                Divider().opacity(0.5)
                Toggle("Others hear Thea (⌃⌥M)", isOn: $audio.othersHearThea)
                Toggle("Thea hears the other app", isOn: $audio.theaHearsMeeting)
                Text(model.meeting || !audio.usedByApp ? "Meeting mode turns on by itself while another app uses these. Thea stays quiet unless someone says her name, and only your microphone can make her do things. Wear headphones: if the meeting reaches your microphone, she may not recognise you." : "Meeting mode is off, so anyone she can hear can give her instructions.").font(.caption).foregroundStyle(model.meeting || !audio.usedByApp ? Color.secondary : .orange).fixedSize(horizontal: false, vertical: true)
            }
            if audio.installed { Button("Remove Thea's devices from this Mac") { audio.uninstall() }.buttonStyle(.link).font(.caption).disabled(busy) }
        }.toggleStyle(.switch).font(.system(size: 12)).card()
    }
    private var explanation: String {
        if !audio.installed { return "Adds Thea Mic and Thea Speaker, which you can choose in Teams, Zoom and others. Needs your Mac password, and sound stops for a moment." }
        return audio.enabled ? "Choose these in the other app's audio settings:" : "Thea Mic and Thea Speaker are installed but silent while this is off."
    }
    private func row(_ name: String, _ meaning: String) -> some View { HStack(spacing: 8) { Text(name).fontWeight(.medium).frame(width: 92, alignment: .leading); Text(meaning).foregroundStyle(.secondary) } }
    private func level(_ value: Float) -> some View {
        GeometryReader { space in ZStack(alignment: .leading) { Capsule().fill(.white.opacity(0.08)); Capsule().fill(.green).frame(width: space.size.width * CGFloat(min(1, max(0, value).squareRoot()))) } }.frame(height: 4).animation(.linear(duration: 0.2), value: value).accessibilityHidden(true)
    }
}

struct CameraCard: View {
    @ObservedObject var camera: TheaCamera
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 3) { Text(title).font(.system(size: 13, weight: .medium)); Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                Spacer()
                if TheaCamera.included { Button(camera.installing ? "Waiting…" : camera.installed ? "Remove" : "Install camera") { if camera.installed { camera.uninstall() } else { camera.install() } }.disabled(camera.installing) }
            }
            if let error = camera.error { Text(error).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            Picker("Your webcam", selection: $camera.selected) { Text("Same as Mac").tag(""); ForEach(camera.cameras, id: \.id) { Text($0.name).tag($0.id) } }
            Toggle("Preview", isOn: $camera.previewing).toggleStyle(.switch)
            if camera.previewing {
                CameraPicture(camera: camera).clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay { GeometryReader { space in Color.clear.contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0).onChanged { drag in guard camera.placement.inRoom else { return }; camera.placement.x = drag.location.x / space.size.width; camera.placement.y = drag.location.y / space.size.height; camera.placement = camera.placement.valid }) } }
                Text(camera.placement.inRoom ? "This is what others see. Teams shows you a mirror image. Click or drag on the floor to move her." : "This is what others see. Teams shows you a mirror image.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Toggle("Stand her in the room", isOn: $camera.placement.inRoom).toggleStyle(.switch)
            if camera.placement.inRoom {
                HStack { Button(camera.fitting ? "Looking…" : "Auto fit to room") { camera.fitToRoom() }.buttonStyle(.borderedProminent).tint(violet.opacity(0.6)).disabled(camera.fitting || !(camera.previewing || camera.watched)); Spacer(); Button("Reset") { camera.placement = Placement() }.controlSize(.small) }
                if let note = camera.fitNote { Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                row("Size", $camera.placement.height, 0.25...1, "Small", "Tall")
                row("Camera angle", $camera.placement.horizon, -0.3...0.55, "Looks down", "Level")
                Toggle("Light from the room", isOn: Binding(get: { camera.placement.lamp == nil }, set: { camera.placement.lamp = $0 ? nil : Placement.Lamp(around: -60, high: 45) })).toggleStyle(.switch)
                if camera.placement.lamp != nil {
                    row("Light from", Binding(get: { camera.placement.lamp?.around ?? 0 }, set: { camera.placement.lamp?.around = $0 }), -180...180, "Behind", "Behind")
                    row("Light height", Binding(get: { camera.placement.lamp?.high ?? 45 }, set: { camera.placement.lamp?.high = $0 }), 12...85, "Low", "Overhead")
                }
                row("Shadow", $camera.placement.shadow, 0...1, "Faint", "Strong")
                Toggle("Let people pass in front of her", isOn: $camera.placement.behindPeople).toggleStyle(.switch)
            }
        }.font(.system(size: 12)).card().onAppear { camera.refresh() }.onDisappear { camera.previewing = false }
    }
    private func row(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ low: String, _ high: String) -> some View {
        HStack { Text(title).frame(width: 92, alignment: .leading); Text(low).font(.system(size: 10)).foregroundStyle(.tertiary).frame(width: 60, alignment: .trailing); Slider(value: value, in: range).accessibilityLabel(title); Text(high).font(.system(size: 10)).foregroundStyle(.tertiary).frame(width: 52, alignment: .leading) }
    }
    private var title: String { camera.watched ? "Thea Camera is in use" : camera.installed ? "Thea Camera is installed" : "Thea Camera is not installed" }
    private var detail: String { camera.installed ? "Choose Thea Camera in the other app's video settings. Your webcam turns on only while an app is using it." : TheaCamera.included ? "Adds a webcam showing you, with Thea in the corner." : "This build needs an Apple developer signature before the camera can be installed." }
}

struct TailscaleCard: View {
    @ObservedObject var model: AppModel
    @ObservedObject var tailnet: Tailnet
    @Environment(\.openURL) private var openURL
    @State private var opened: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 3) { Text("Built-in Tailscale").font(.system(size: 13, weight: .medium)); Text(tailnet.wanted ? tailnet.explain(searching: model.searching) : "Reach Thea from anywhere. This Mac does not need Tailscale itself.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                Spacer()
                if !tailnet.wanted { Button("Sign in") { opened = nil; model.signInToTailscale() } }
                else { if let url = tailnet.status.url.flatMap(URL.init) { Button("Open sign-in page") { openURL(url) } }; Button(tailnet.running ? "Sign out" : "Cancel") { Task { await tailnet.signOut() } } }
            }
            if tailnet.running, tailnet.status.servers?.isEmpty != false { Text("No Thea server is on this network yet.").font(.caption).foregroundStyle(.orange) }
        }.font(.system(size: 12)).card()
        .onChange(of: tailnet.status.url) { if let url = tailnet.status.url, url != opened, let page = URL(string: url) { opened = url; openURL(page) } }
    }
}

/// Settings kept by the server, so they are the same from every Mac.
struct ServerConfigCards: View {
    @ObservedObject var model: AppModel
    @State private var draft: ServerConfig.Values?
    @State private var saving: String?
    @State private var notes: [String: (text: String, good: Bool)] = [:]
    private static let signIns = ["azure-cli": "Azure CLI login", "managed-identity": "Managed identity", "default": "Automatic"]
    var body: some View {
        Group {
            if let config = model.config, let draft = Binding($draft) { cards(config, draft) }
            else if model.online { Text("Loading Thea's own settings…").font(.caption).foregroundStyle(.secondary) }
        }
        .onAppear { if draft == nil { draft = model.config?.values } }
        .task(id: model.online) { await model.loadConfig(); if draft == nil { draft = model.config?.values } }
        .onChange(of: model.server) { draft = nil; notes = [:] }
        .onChange(of: model.config) { before, now in if draft == nil || draft == before?.values { draft = now?.values } }
    }
    @ViewBuilder private func cards(_ config: ServerConfig, _ draft: Binding<ServerConfig.Values>) -> some View {
        let now = config.values, d = draft.wrappedValue
        Text("Thea herself").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).padding(.top, 8)
        card("Voice", "The Microsoft Foundry resource she talks through. Changes are tested first and used from the next call.", key: "voice", changed: d.foundryEndpoint != now.foundryEndpoint || d.voiceModel != now.voiceModel || d.azureSignIn != now.azureSignIn || d.voiceIdleMinutes != now.voiceIdleMinutes,
             save: ["foundryEndpoint": d.foundryEndpoint, "voiceModel": d.voiceModel, "azureSignIn": d.azureSignIn, "voiceIdleMinutes": d.voiceIdleMinutes]) {
            row("Foundry address") { TextField("https://my-resource.openai.azure.com", text: draft.foundryEndpoint).textFieldStyle(.roundedBorder) }
            row("Voice model") { TextField("gpt-live-1.2", text: draft.voiceModel).textFieldStyle(.roundedBorder) }
            row("Azure sign-in") { Picker("", selection: draft.azureSignIn) { ForEach(config.signIns, id: \.self) { Text(Self.signIns[$0] ?? $0).tag($0) } }.labelsHidden() }
            row("Hang up after") { Stepper("\(d.voiceIdleMinutes) minute\(d.voiceIdleMinutes == 1 ? "" : "s") of silence", value: draft.voiceIdleMinutes, in: 1...30) }
        }
        card("Brain", "The model that thinks and acts for her, through GitHub Copilot. Changing it takes a few seconds and keeps the conversation.", key: "brain", changed: d.brainModel != now.brainModel || d.brainThinking != now.brainThinking, save: ["brainModel": d.brainModel, "brainThinking": d.brainThinking]) {
            row("Model") { models(config, draft.brainModel) }
            row("Thinking") { thinking(config, draft.brainThinking) }
        }
        card("Workers", "They do longer jobs in the background. Changes apply to new jobs.", key: "workers", changed: d.workersEnabled != now.workersEnabled || d.workerModel != now.workerModel || d.workerThinking != now.workerThinking || d.workerLimit != now.workerLimit || d.autonomyEnabled != now.autonomyEnabled || d.autonomyPerHour != now.autonomyPerHour,
             save: ["workersEnabled": d.workersEnabled, "workerModel": d.workerModel, "workerThinking": d.workerThinking, "workerLimit": d.workerLimit, "autonomyEnabled": d.autonomyEnabled, "autonomyPerHour": d.autonomyPerHour].filter { !($0.key == "workerModel" && d.workerModel.isEmpty) }) {
            Toggle("Use workers", isOn: draft.workersEnabled).toggleStyle(.switch)
            row("Model") { models(config, draft.workerModel) }
            row("Thinking") { thinking(config, draft.workerThinking) }
            row("At once") { Stepper("\(d.workerLimit)", value: draft.workerLimit, in: 1...4) }
            Toggle("Let her follow up on jobs by herself", isOn: draft.autonomyEnabled).toggleStyle(.switch)
            if d.autonomyEnabled { row("At most") { Stepper("\(d.autonomyPerHour) times an hour", value: draft.autonomyPerHour, in: 10...1000, step: 10) } }
        }
    }
    private func card<Content: View>(_ title: String, _ detail: String, key: String, changed: Bool, save: [String: Any], @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 13, weight: .medium)); Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            content()
            HStack {
                if let note = notes[key], !changed || !note.good { Text(note.text).font(.caption).foregroundStyle(note.good ? .green : .orange).fixedSize(horizontal: false, vertical: true) }
                Spacer()
                if changed, saving == nil { Button("Undo") { draft = model.config?.values; notes[key] = nil } }
                Button(saving == key ? "Testing…" : "Save") { send(save, key) }.disabled(!changed || saving != nil)
            }
        }.font(.system(size: 12)).card()
    }
    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View { HStack { Text(title).frame(width: 110, alignment: .leading); content().accessibilityLabel(title); Spacer(minLength: 0) } }
    /// Keeps a model that is no longer offered visible, and allows typing if the list is unavailable.
    @ViewBuilder private func models(_ config: ServerConfig, _ value: Binding<String>) -> some View {
        if config.models.isEmpty { TextField("Model", text: value).textFieldStyle(.roundedBorder) }
        else { Picker("", selection: value) { if !config.models.contains(value.wrappedValue) { Text(value.wrappedValue.isEmpty ? "Choose…" : value.wrappedValue + " (unavailable)").tag(value.wrappedValue) }; ForEach(config.models, id: \.self) { Text($0).tag($0) } }.labelsHidden() }
    }
    private func thinking(_ config: ServerConfig, _ value: Binding<String>) -> some View { Picker("", selection: value) { ForEach(config.thinking, id: \.self) { Text($0 == "xhigh" ? "Extra high" : $0.capitalized).tag($0) } }.labelsHidden() }
    private func send(_ body: [String: Any], _ key: String) {
        saving = key; notes[key] = nil
        Task { let problem = await model.configure(body); notes[key] = problem.map { ($0, false) } ?? ("Saved and working.", true); saving = nil }
    }
}

struct SettingsPage: View {
    @ObservedObject var model: AppModel
    @State private var address = ""
    @State private var problem: String?
    @State private var checking = false
    @AppStorage("animate") private var animate = true
    @AppStorage(FloatingThea.shownKey) private var floating = false
    @AppStorage(FloatingThea.sizeKey) private var floatingSize = FloatingThea.defaultSize
    var body: some View {
        TailscaleCard(model: model, tailnet: model.tailnet)
        VStack(alignment: .leading, spacing: 10) {
            Text("Thea server").font(.system(size: 13, weight: .medium))
            HStack {
                TextField("127.0.0.1:4310", text: $address).textFieldStyle(.roundedBorder).onSubmit(save).accessibilityLabel("Server address")
                Button(checking ? "Checking…" : "Connect", action: save).disabled(checking || address.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("Use default") { address = API.defaultBase.absoluteString; save() }.disabled(checking || model.server == API.defaultBase)
            }
            HStack(spacing: 6) { Circle().fill(model.online ? .green : .gray).frame(width: 6, height: 6); Text("\(model.online ? "Connected to" : "Trying") \(model.server.absoluteString)").font(.caption).foregroundStyle(.secondary) }
            if let problem { Text(problem).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            Text("Signing in to Tailscale fills this in for you. Connecting ends any call with Thea.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.font(.system(size: 12)).card().onAppear { address = model.server.absoluteString }.onChange(of: model.server) { address = model.server.absoluteString }
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: $floating) { VStack(alignment: .leading, spacing: 2) { Text("Show Thea on screen").font(.system(size: 13, weight: .medium)); Text("She floats above your windows. Click her to talk or mute, drag to move, right-click for more. She also appears if you share your whole screen.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }.frame(maxWidth: .infinity, alignment: .leading) }.toggleStyle(.switch)
            if floating { HStack { Text("Size").font(.system(size: 12)); Slider(value: $floatingSize, in: 90...420) } }
        }.card()
        Toggle(isOn: $animate) { VStack(alignment: .leading, spacing: 2) { Text("Animate Thea").font(.system(size: 13, weight: .medium)); Text("Moves her in the menu and on screen even when your Mac is set to reduce motion.").font(.caption).foregroundStyle(.secondary) }.frame(maxWidth: .infinity, alignment: .leading) }.toggleStyle(.switch).card()
        ServerConfigCards(model: model)
    }
    private func save() {
        guard !checking else { return }
        checking = true; problem = nil
        Task { do { try await model.use(server: try Server.parse(address)); address = model.server.absoluteString } catch { problem = error.localizedDescription }; checking = false }
    }
}

/// Everything she knows about her owner, in plain sight and easy to remove.
struct MemoryPage: View {
    @ObservedObject var model: AppModel
    @State private var name = ""
    @State private var soul = ""
    @State private var fact = ""
    @State private var busy = false
    /// What the fields last showed, so a refresh never overwrites typing.
    @State private var shown: Identity?
    private static let groups = [("owner", "About you"), ("preference", "What you like"), ("person", "People"), ("project", "Projects"), ("other", "Everything else")]
    var body: some View {
        Group {
            if let identity = model.identity { content(identity) } else { Text("Checking…").foregroundStyle(.secondary) }
        }.onAppear(perform: load).onChange(of: model.identity) { load() }
    }
    @ViewBuilder private func content(_ identity: Identity) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("What should she call you?").font(.system(size: 13, weight: .medium))
            HStack { TextField("Your name", text: $name).textFieldStyle(.roundedBorder).onSubmit(saveName).accessibilityLabel("Your name"); Button("Save", action: saveName).disabled(busy || trimmed(name).isEmpty || trimmed(name) == identity.name) }
            if identity.name == nil { Text("She does not know you yet. You can also just tell her.").font(.caption).foregroundStyle(.secondary) }
        }.font(.system(size: 12)).card()
        VStack(alignment: .leading, spacing: 10) {
            Text("What she remembers").font(.system(size: 13, weight: .medium))
            Text("She saves lasting things you tell her. Forgetting one takes it out of her notes, but not out of past conversations.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if identity.memories.isEmpty { Text("Nothing yet.").foregroundStyle(.secondary) }
            ForEach(Self.groups, id: \.0) { kind, title in
                let items = identity.memories.filter { $0.kind == kind }.reversed()
                if !items.isEmpty {
                    Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(violet).padding(.top, 4)
                    ForEach(Array(items)) { item in HStack(alignment: .top) { Text(item.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true); Spacer(); Button("Forget") { send(["forget": item.id], to: "/api/memories") }.controlSize(.small).disabled(busy).accessibilityLabel("Forget: \(item.text)") } }
                }
            }
            HStack { TextField("Tell her something to remember", text: $fact).textFieldStyle(.roundedBorder).onSubmit(saveFact); Button("Remember", action: saveFact).disabled(busy || trimmed(fact).isEmpty) }.padding(.top, 4)
        }.font(.system(size: 12)).card()
        VStack(alignment: .leading, spacing: 10) {
            Text("Her soul").font(.system(size: 13, weight: .medium))
            Text("Her personality and how she talks. It cannot change what she is allowed to do.").font(.caption).foregroundStyle(.secondary)
            TextEditor(text: $soul).font(.system(size: 12)).scrollContentBackground(.hidden).padding(8).frame(minHeight: 130).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8)).accessibilityLabel("Her soul")
            HStack { Button("Save") { send(["soul": soul], to: "/api/identity") }.disabled(busy || soul == identity.soul || trimmed(soul).isEmpty || soul.count > 4000); Spacer(); if identity.custom == true { Button("Use the original") { send(["soul": ""], to: "/api/identity") }.disabled(busy) } }
        }.font(.system(size: 12)).card()
    }
    private func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func load() {
        guard let now = model.identity else { return }
        if name == (shown?.name ?? "") { name = now.name ?? "" }
        if soul == (shown?.soul ?? "") { soul = now.soul }
        shown = now
    }
    private func saveName() { guard !busy, !trimmed(name).isEmpty else { return }; send(["name": trimmed(name)], to: "/api/identity") }
    private func saveFact() { let text = trimmed(fact); guard !busy, !text.isEmpty else { return }; send(["text": text, "kind": "owner"], to: "/api/memories") { fact = "" } }
    private func send(_ body: [String: Any], to path: String, then: @escaping () -> Void = {}) { busy = true; Task { if await model.save(body, to: path) { then() }; busy = false } }
}

struct WhatsAppPage: View {
    @ObservedObject var model: AppModel
    @State private var number = ""
    @State private var busy = false
    @State private var unlinking = false
    private var status: WhatsAppStatus? { model.whatsapp }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: Binding(get: { status?.enabled == true }, set: { change(["enabled": $0]) })) { VStack(alignment: .leading, spacing: 2) { Text("Message Thea on WhatsApp").font(.system(size: 13, weight: .medium)); Text(summary).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }.frame(maxWidth: .infinity, alignment: .leading) }.toggleStyle(.switch).disabled(busy || status == nil)
            if status?.enabled == true, status?.state != "connected" {
                if status?.state == "error" { Button("Pair again") { change([:], path: "/api/whatsapp/unlink") }.disabled(busy) }
                else {
                    Toggle("Show pairing code", isOn: $model.pairing)
                    if model.pairing {
                        if let data = status?.qr?.split(separator: ",").last.flatMap({ Data(base64Encoded: String($0)) }), let image = NSImage(data: data) { Image(nsImage: image).interpolation(.none).resizable().frame(width: 240, height: 240); Text("On the phone Thea will use: WhatsApp → Linked devices → Link a device. Keep this code private.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                        else { Text("Waiting for a fresh code…").foregroundStyle(.secondary) }
                    }
                }
            }
            if status?.state == "connected" { Button("Unlink this WhatsApp…") { unlinking = true }.controlSize(.small).disabled(busy) }
            if let count = status?.uncertain, count > 0 { Text("\(count) messages have an uncertain outcome. Check before repeating them.").foregroundStyle(.orange) }
        }.font(.system(size: 12)).card()
        .confirmationDialog("Unlink this WhatsApp?", isPresented: $unlinking) { Button("Unlink", role: .destructive) { change([:], path: "/api/whatsapp/unlink") } } message: { Text("Thea stops receiving messages until you scan a new code. Allowed numbers are kept.") }
        if let allow = status?.allow {
            VStack(alignment: .leading, spacing: 10) {
                Text("Who can message her").font(.system(size: 13, weight: .medium))
                Text("Anyone listed here can tell Thea to do anything, including running commands on her server. Everyone else is ignored.").font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                ForEach(allow, id: \.self) { item in HStack { Text("+" + item).monospacedDigit().textSelection(.enabled); Spacer(); Button("Remove") { change(["remove": item]) }.controlSize(.small).disabled(busy).accessibilityLabel("Remove +\(item)") } }
                if allow.isEmpty { Text("Nobody yet. Only the linked phone's own “Message yourself” chat works.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                HStack { TextField("+44 7700 900123", text: $number).textFieldStyle(.roundedBorder).onSubmit(add).accessibilityLabel("Phone number to allow"); Button("Add", action: add).disabled(busy || number.trimmingCharacters(in: .whitespaces).isEmpty) }
            }.font(.system(size: 12)).card()
        }
    }
    private var summary: String {
        guard let status else { return "Checking…" }
        guard status.enabled else { return "Off. Turn it on to pair a phone." }
        switch status.state {
        case "connected": return "Connected" + (status.account.map { " as +" + $0 } ?? "") + ". Send a message to that number from an allowed phone."
        case "pairing": return "Ready to pair. A spare number is best, because WhatsApp may restrict unofficial connections."
        default: return status.message ?? "Connecting…"
        }
    }
    private func add() { let value = number; guard !busy, !value.trimmingCharacters(in: .whitespaces).isEmpty else { return }; change(["add": value]) { if number == value { number = "" } } }
    private func change(_ body: [String: Any], path: String = "/api/whatsapp", then: @escaping () -> Void = {}) {
        busy = true; Task { if await model.save(body, to: path) { then() }; busy = false }
    }
}

public struct MainWindow: View {
    public enum Page: String, CaseIterable, Identifiable { case work = "Work", devices = "Devices", conversation = "Conversation", memory = "Memory", whatsapp = "WhatsApp", updates = "Self-updates", settings = "Settings"; public var id: Self { self } }
    @ObservedObject var model: AppModel
    @State private var page: Page
    public init(model: AppModel, page: Page = .work) { self.model = model; _page = State(initialValue: page) }
    public var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $page) { ForEach(Page.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().padding(14)
            Divider()
            ScrollView { VStack(alignment: .leading, spacing: 14) { content }.frame(maxWidth: .infinity, alignment: .leading).padding(20) }
            if let error = model.actionError { Text(error).font(.caption).foregroundStyle(.orange).padding(10) }
        }.frame(minWidth: 560, minHeight: 460).background(ink).foregroundStyle(.white).preferredColorScheme(.dark)
        .task { while !Task.isCancelled { await model.refresh(); try? await Task.sleep(for: .seconds(3)) } }
        .onDisappear { model.pairing = false }
    }
    @ViewBuilder private var content: some View {
        switch page {
        case .work:
            if let autonomy = model.autonomy, autonomy.enabled { autonomyCard(autonomy) }
            ForEach(model.approvals) { item in
                HStack(alignment: .top) { VStack(alignment: .leading, spacing: 4) { Text("Review item").font(.caption).foregroundStyle(.orange); Text(item.action).font(.system(size: 12)) }; Spacer(); Button("Dismiss") { model.act("/api/approvals/\(item.id)/dismiss") }.controlSize(.small) }.card()
            }
            if let reminders = model.reminders?.reminders, !reminders.isEmpty {
                Text("Reminders  \(reminders.count)").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(reminders) { item in
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 3) { Text(item.text).font(.system(size: 12)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true); Text((item.cron == nil ? "" : "Repeats · next ") + item.when + (item.task == true ? " · she does this and tells you" : "")).font(.caption).foregroundStyle(.secondary) }
                            Spacer()
                            Button("Cancel") { model.act("/api/reminders/cancel", ["id": item.id]) }.controlSize(.small).accessibilityLabel("Cancel reminder: \(item.text)")
                        }
                    }
                }.card()
            }
            if model.jobs.isEmpty { Text("No jobs yet. Ask Thea by voice or on WhatsApp.").foregroundStyle(.secondary) }
            ForEach(Job.Column.allCases, id: \.self) { column in
                let jobs = model.jobs.filter { $0.column == column }
                if !jobs.isEmpty { Text("\(column.rawValue)  \(jobs.count)").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary); ForEach(jobs) { JobRow(job: $0, model: model) } }
            }
        case .conversation:
            if model.turns.isEmpty { Text("Your conversation will appear here.").foregroundStyle(.secondary) }
            ForEach(model.turns) { turn in
                HStack(alignment: .top, spacing: 12) { Text(turn.speaker == "user" ? "You" : "Thea").font(.system(size: 11, weight: .semibold)).foregroundStyle(turn.speaker == "user" ? .secondary : violet).frame(width: 38, alignment: .leading); Text(turn.text.trimmingCharacters(in: .whitespacesAndNewlines)).font(.system(size: 12)).textSelection(.enabled) }
            }
        case .devices: DevicesPage(audio: model.audio, model: model); CameraCard(camera: model.camera)
        case .settings: SettingsPage(model: model)
        case .memory: MemoryPage(model: model)
        case .whatsapp: WhatsAppPage(model: model)
        case .updates:
            HStack { Text("Thea's own changes, tested before release.").foregroundStyle(.secondary); Spacer(); Text(model.releases?.health?.supervised == true ? "Supervisor online" : "Supervisor offline").font(.caption).foregroundStyle(.secondary) }.font(.system(size: 12))
            ForEach(model.releases?.updates.prefix(8) ?? []) { release($0) }
        }
    }
    private func autonomyCard(_ autonomy: Autonomy) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { Text(autonomy.paused ? "Autonomy is paused" : "Thea is working autonomously").font(.system(size: 13, weight: .medium)); Spacer(); Button(autonomy.paused ? "Resume" : "Pause") { model.act(autonomy.paused ? "/api/autonomy/resume" : "/api/autonomy/pause") }.controlSize(.small) }
            if let error = autonomy.lastError { Text(error).font(.caption).foregroundStyle(.orange) }
            if let summary = autonomy.lastSummary { Text(summary).font(.system(size: 11)).foregroundStyle(.secondary).textSelection(.enabled) }
        }.card()
    }
    private func release(_ item: Release) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top) { Text(item.goal).font(.system(size: 12, weight: .medium)); Spacer(); Text(item.state.replacingOccurrences(of: "_", with: " ")).font(.caption).foregroundStyle(violet) }
            Text((item.tests?.passed == true ? "Checks passed" : "Checks pending") + (item.trial?.passed == true ? " · Trial passed" : " · Trial pending") + (item.commit.map { " · " + $0.prefix(8) } ?? "")).font(.caption).foregroundStyle(.secondary)
            if let text = item.error { Text(text).font(.caption).foregroundStyle(.orange) }
            if let by = item.approvedBy { Text("Decision by \(by): \(item.reason ?? "")").font(.caption).foregroundStyle(.secondary) }
            if let diff = item.diff { DisclosureGroup("Review change") { Text(diff).font(.system(size: 10, design: .monospaced)).textSelection(.enabled) }.font(.caption) }
            if item.state == "ready" { Button("Release update") { model.act("/api/releases/\(item.id)/approve", ["commit": item.commit ?? ""]) }.controlSize(.small).disabled(model.releases?.health?.supervised != true) }
        }.card()
    }
}
private extension View { func card() -> some View { padding(13).frame(maxWidth: .infinity, alignment: .leading).background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 10)) } }
#endif

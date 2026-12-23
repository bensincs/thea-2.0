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
                        Text(job.title).font(.system(size: compact ? 12 : 13, weight: .medium)).lineLimit(open ? nil : 1)
                        Text((job.state == "failed" ? "Failed · " : job.state == "cancelled" ? "Cancelled · " : "") + (open ? job.update : job.outline)).font(.caption).foregroundStyle(.secondary).lineLimit(open ? nil : 1)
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
                        if job.canApprove { Button("Approve") { model.act(on: job, "approve") }.buttonStyle(.borderedProminent) }
                        if job.state == "failed" { Button("Retry") { model.act(on: job, "retry") } }
                        if !job.isFinished { Button("Cancel job", role: .destructive) { model.act(on: job, "cancel") } }
                    }.controlSize(.small).disabled(!model.online)
                }.padding(.leading, 16)
            }
        }.padding(compact ? 10 : 0).background(.white.opacity(compact ? 0.05 : 0), in: RoundedRectangle(cornerRadius: 10))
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
            Text("Thea's microphone and speaker").font(.system(size: 14, weight: .semibold))
            FormRow("She hears") { Picker("", selection: $audio.microphone) { Text("Same as Mac").tag(""); ForEach(audio.microphones) { Text($0.name).tag($0.id) } }.labelsHidden() }
            if audio.running { level(audio.microphoneLevel) }
            FormRow("She speaks on") { Picker("", selection: $audio.speaker) { Text("Same as Mac").tag(""); ForEach(audio.speakers) { Text($0.name).tag($0.id) } }.labelsHidden() }
            if audio.waitsForNextCall { Text("This starts with your next call to Thea.").font(.caption).foregroundStyle(.orange) }
        }.font(.system(size: 13)).card()
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: Binding(get: { audio.enabled && audio.installed }, set: { audio.setVirtualDevices($0) })) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Use Thea in other apps").font(.system(size: 14, weight: .semibold))
                    Text(explanation).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.disabled(busy)
            if busy { Text("End your call with Thea to change this.").font(.system(size: 12)).foregroundStyle(.secondary) }
            if audio.enabled, audio.installed {
                row("Thea Mic", "your microphone + Thea's voice"); row("Thea Speaker", "your speaker + Thea hears it")
                if audio.running { level(audio.meetingLevel) }
                Divider().opacity(0.5)
                SwitchRow("Others hear Thea (⌃⌥M)", $audio.othersHearThea)
                SwitchRow("Thea hears the other app", $audio.theaHearsMeeting)
                Text(model.meeting || !audio.usedByApp ? "Meeting mode turns on by itself while another app uses these. Thea stays quiet unless someone says her name, and only your microphone can make her do things. Wear headphones: if the meeting reaches your microphone, she may not recognise you." : "Meeting mode is off, so anyone she can hear can give her instructions.").font(.caption).foregroundStyle(model.meeting || !audio.usedByApp ? Color.secondary : .orange).fixedSize(horizontal: false, vertical: true)
            }
            if audio.installed { Button("Remove Thea's devices from this Mac") { audio.uninstall() }.buttonStyle(.link).font(.caption).disabled(busy) }
        }.toggleStyle(.switch).font(.system(size: 13)).card()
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
                VStack(alignment: .leading, spacing: 3) { Text(title).font(.system(size: 14, weight: .semibold)); Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                Spacer()
                if TheaCamera.included { Button(camera.installing ? "Waiting…" : camera.installed ? "Remove" : "Install camera") { if camera.installed { camera.uninstall() } else { camera.install() } }.disabled(camera.installing) }
            }
            if let error = camera.error { Text(error).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            FormRow("Your webcam") { Picker("", selection: $camera.selected) { Text("Same as Mac").tag(""); ForEach(camera.cameras, id: \.id) { Text($0.name).tag($0.id) } }.labelsHidden() }
            SwitchRow("Preview", $camera.previewing)
            if camera.previewing {
                CameraPicture(camera: camera).clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay { GeometryReader { space in Color.clear.contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0).onChanged { drag in guard camera.placement.inRoom else { return }; camera.placement.x = drag.location.x / space.size.width; camera.placement.y = drag.location.y / space.size.height; camera.placement = camera.placement.valid }) } }
                Text(camera.placement.inRoom ? "This is what others see. Teams shows you a mirror image. Click or drag on the floor to move her." : "This is what others see. Teams shows you a mirror image.").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }.font(.system(size: 13)).card().onAppear { camera.refresh() }.onDisappear { camera.previewing = false }
        VStack(alignment: .leading, spacing: 12) {
            Text("Her place in the picture").font(.system(size: 14, weight: .semibold))
            SwitchRow("Stand her in the room", $camera.placement.inRoom)
            if camera.placement.inRoom {
                HStack { Button(camera.fitting ? "Looking…" : "Auto fit to room") { camera.fitToRoom() }.buttonStyle(.borderedProminent).disabled(camera.fitting || !(camera.previewing || camera.watched)); Spacer(); Button("Reset") { camera.placement = Placement() }.controlSize(.small) }
                if let note = camera.fitNote { Text(note).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                row("Size", $camera.placement.height, 0.25...1, "Small", "Tall")
                row("Camera angle", $camera.placement.horizon, -0.3...0.55, "Looks down", "Level")
                SwitchRow("Light from the room", Binding(get: { camera.placement.lamp == nil }, set: { camera.placement.lamp = $0 ? nil : Placement.Lamp(around: -60, high: 45) }))
                if camera.placement.lamp != nil {
                    row("Light from", Binding(get: { camera.placement.lamp?.around ?? 0 }, set: { camera.placement.lamp?.around = $0 }), -180...180, "Behind", "Behind")
                    row("Light height", Binding(get: { camera.placement.lamp?.high ?? 45 }, set: { camera.placement.lamp?.high = $0 }), 12...85, "Low", "Overhead")
                }
                row("Shadow", $camera.placement.shadow, 0...1, "Faint", "Strong")
                SwitchRow("Let people pass in front of her", $camera.placement.behindPeople)
            }
        }.font(.system(size: 13)).card()
    }
    private func row(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ low: String, _ high: String) -> some View {
        HStack { Text(title).frame(width: 92, alignment: .leading); Text(low).font(.system(size: 10)).foregroundStyle(.tertiary).frame(width: 60, alignment: .trailing); Slider(value: value, in: range).accessibilityLabel(title); Text(high).font(.system(size: 10)).foregroundStyle(.tertiary).frame(width: 52, alignment: .leading) }
    }
    private var title: String { camera.watched ? "Thea Camera is in use" : camera.installed ? "Thea Camera is installed" : "Thea Camera is not installed" }
    private var detail: String { camera.installed ? "Choose Thea Camera in the other app's video settings. Your webcam turns on only while an app is using it." : TheaCamera.included ? "Adds a webcam showing you, with Thea in the corner." : "This build needs an Apple developer signature before the camera can be installed." }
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
            Text("What should she call you?").font(.system(size: 14, weight: .semibold))
            HStack { TextField("Your name", text: $name).textFieldStyle(.roundedBorder).onSubmit(saveName).accessibilityLabel("Your name"); Button("Save", action: saveName).disabled(busy || trimmed(name).isEmpty || trimmed(name) == identity.name) }
            if identity.name == nil { Text("She does not know you yet. You can also just tell her.").font(.system(size: 12)).foregroundStyle(.secondary) }
        }.font(.system(size: 13)).card()
        VStack(alignment: .leading, spacing: 10) {
            Text("What she remembers").font(.system(size: 14, weight: .semibold))
            Text("She saves lasting things you tell her. Forgetting one takes it out of her notes, but not out of past conversations.").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if identity.memories.isEmpty { Text("Nothing yet.").foregroundStyle(.secondary) }
            ForEach(Self.groups, id: \.0) { kind, title in
                let items = identity.memories.filter { $0.kind == kind }.reversed()
                if !items.isEmpty {
                    Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(violet).padding(.top, 4)
                    ForEach(Array(items)) { item in HStack(alignment: .top) { Text(item.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true); Spacer(); Button("Forget") { send(["forget": item.id], to: "/api/memories") }.controlSize(.small).disabled(busy).accessibilityLabel("Forget: \(item.text)") } }
                }
            }
            HStack { TextField("Tell her something to remember", text: $fact).textFieldStyle(.roundedBorder).onSubmit(saveFact); Button("Remember", action: saveFact).disabled(busy || trimmed(fact).isEmpty) }.padding(.top, 4)
        }.font(.system(size: 13)).card()
        VStack(alignment: .leading, spacing: 10) {
            Text("Her soul").font(.system(size: 14, weight: .semibold))
            Text("Her personality and how she talks. It cannot change what she is allowed to do.").font(.system(size: 12)).foregroundStyle(.secondary)
            TextEditor(text: $soul).font(.system(size: 12)).scrollContentBackground(.hidden).padding(8).frame(minHeight: 130).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8)).accessibilityLabel("Her soul")
            HStack { Button("Save") { send(["soul": soul], to: "/api/identity") }.disabled(busy || soul == identity.soul || trimmed(soul).isEmpty || soul.count > 4000); Spacer(); if identity.custom == true { Button("Use the original") { send(["soul": ""], to: "/api/identity") }.disabled(busy) } }
        }.font(.system(size: 13)).card()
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
            Toggle(isOn: Binding(get: { status?.enabled == true }, set: { change(["enabled": $0]) })) { VStack(alignment: .leading, spacing: 2) { Text("Message Thea on WhatsApp").font(.system(size: 14, weight: .semibold)); Text(summary).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }.frame(maxWidth: .infinity, alignment: .leading) }.toggleStyle(.switch).disabled(busy || status == nil)
            if status?.enabled == true, status?.state != "connected" {
                if status?.state == "error" { Button("Pair again") { change([:], path: "/api/whatsapp/unlink") }.disabled(busy) }
                else {
                    SwitchRow("Show pairing code", $model.pairing)
                    if model.pairing {
                        if let data = status?.qr?.split(separator: ",").last.flatMap({ Data(base64Encoded: String($0)) }), let image = NSImage(data: data) { Image(nsImage: image).interpolation(.none).resizable().frame(width: 240, height: 240); Text("On the phone Thea will use: WhatsApp → Linked devices → Link a device. Keep this code private.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                        else { Text("Waiting for a fresh code…").foregroundStyle(.secondary) }
                    }
                }
            }
            if status?.state == "connected" { Button("Unlink this WhatsApp…") { unlinking = true }.controlSize(.small).disabled(busy) }
            if let count = status?.uncertain, count > 0 { Text("\(count) messages have an uncertain outcome. Check before repeating them.").foregroundStyle(.orange) }
        }.font(.system(size: 13)).card()
        .confirmationDialog("Unlink this WhatsApp?", isPresented: $unlinking) { Button("Unlink", role: .destructive) { change([:], path: "/api/whatsapp/unlink") } } message: { Text("Thea stops receiving messages until you scan a new code. Allowed numbers are kept.") }
        if let allow = status?.allow {
            VStack(alignment: .leading, spacing: 10) {
                Text("Who can message her").font(.system(size: 14, weight: .semibold))
                Text("Anyone listed here can tell Thea to do anything, including running commands on her server. Everyone else is ignored.").font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                ForEach(allow, id: \.self) { item in HStack { Text("+" + item).monospacedDigit().textSelection(.enabled); Spacer(); Button("Remove") { change(["remove": item]) }.controlSize(.small).disabled(busy).accessibilityLabel("Remove +\(item)") } }
                if allow.isEmpty { Text("Nobody yet. Only the linked phone's own “Message yourself” chat works.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                HStack { TextField("+44 7700 900123", text: $number).textFieldStyle(.roundedBorder).onSubmit(add).accessibilityLabel("Phone number to allow"); Button("Add", action: add).disabled(busy || number.trimmingCharacters(in: .whitespaces).isEmpty) }
            }.font(.system(size: 13)).card()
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

#endif

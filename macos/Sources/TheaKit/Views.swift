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

/// The menu: talk to her, and the few switches worth reaching for mid-meeting. Everything else is in the window.
public struct Popover: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var audio: DeviceAudio
    @ObservedObject private var camera: TheaCamera
    let openWindow: () -> Void, quit: () -> Void
    public init(model: AppModel, openWindow: @escaping () -> Void, quit: @escaping () -> Void) { self.model = model; audio = model.audio; camera = model.camera; self.openWindow = openWindow; self.quit = quit }
    private var waiting: Bool { !model.online || (model.cooldown > 0 && !model.inCall) }
    private var inOtherApp: Bool { audio.enabled && audio.usedByApp }
    private var attention: Int { model.needsYou.count + model.approvals.count }

    public var body: some View {
        VStack(spacing: 0) {
            Button(action: model.talk) { TheaView(mood: model.mood, speech: model.speech).frame(width: 142, height: 160).contentShape(Rectangle()) }
                .buttonStyle(.plain).disabled(waiting).accessibilityHidden(true).padding(.top, 14)
            Text(model.label).font(.system(size: 17, weight: .semibold)).monospacedDigit().padding(.top, 2)
            if let hint { Text(hint).font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).padding(.top, 3).padding(.horizontal, 20) }
            controls.padding(.top, 14).padding(.horizontal, 16)
            if let track = model.share.track, let source = model.share.source {
                VideoPreview(track: track).frame(height: 150).clipShape(RoundedRectangle(cornerRadius: 10)).scaleEffect(x: source == .camera ? -1 : 1).padding(.horizontal, 16).padding(.top, 12).accessibilityLabel("Your \(source.rawValue) preview")
            }
            VStack(spacing: 0) {
                if model.inCall || inOtherApp { row("Meeting mode", "person.2.fill", Binding(get: { model.meeting }, set: { model.setMeeting($0) })) }
if camera.installed { row("Whiteboard on camera", "rectangle.and.pencil.and.ellipsis", Binding(get: { model.whiteboard.on }, set: { model.setWhiteboardOnCamera($0) })) }
                if inOtherApp { row("Others hear Thea", "speaker.wave.2.fill", $audio.othersHearThea) }
            }.background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10)).padding(.horizontal, 12).padding(.top, 14)
            if model.brain?.state == "working" { link("She is working on something", "Stop") { model.act("/api/brain/stop") } }
            if model.whiteboard.live { link("The meeting can see the whiteboard", "Hide") { model.present(false) } }
            if attention > 0 { link("\(attention) thing\(attention == 1 ? " needs" : "s need") you", "Open", openWindow) }
            if let error = audio.error ?? model.actionError { Text(error).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 16).padding(.top, 10) }
            HStack { Button("Open Thea", action: openWindow); Spacer(); Button("Quit", action: quit) }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, 16).padding(.vertical, 13)
        }.frame(width: 288).background(ink).foregroundStyle(.white).tint(accent).preferredColorScheme(.dark)
    }
    @ViewBuilder private var controls: some View {
        if model.elsewhere != nil { wide("Continue on this Mac", "arrow.down.left", model.canMoveHere, model.moveHere).accessibilityHint("Ends the call on the other device") }
        else if model.inCall {
            HStack(spacing: 12) {
                CallButton(title: model.muted ? "Unmute" : "Mute", symbol: model.muted ? "mic.slash.fill" : "mic.fill", active: model.muted, action: model.talk)
                CallButton(title: "Camera", symbol: "video.fill", active: model.share.source == .camera) { model.toggleShare(.camera) }.disabled(model.share.busy)
                CallButton(title: "Screen", symbol: "rectangle.on.rectangle", active: model.share.source == .screen) { model.toggleShare(.screen) }.disabled(model.share.busy)
                CallButton(title: "End", symbol: "phone.down.fill", tint: Color(red: 1, green: 0.55, blue: 0.55), action: model.hangUp)
            }
        } else { wide(model.state == .connecting ? "Connecting…" : "Talk", "mic.fill", !waiting && model.state != .connecting, model.talk).help("⌃⌥T from anywhere") }
    }
    private func wide(_ title: String, _ symbol: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: symbol).font(.system(size: 14, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 38).background(accent, in: RoundedRectangle(cornerRadius: 11)) }.buttonStyle(.plain).disabled(!on).opacity(on ? 1 : 0.45)
    }
    private func row(_ title: String, _ symbol: String, _ on: Binding<Bool>) -> some View {
        Toggle(isOn: on) { HStack(spacing: 9) { Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(on.wrappedValue ? pale : .secondary).frame(width: 18); Text(title).font(.system(size: 13)) }.frame(maxWidth: .infinity, alignment: .leading) }.toggleStyle(.switch).controlSize(.mini).padding(.horizontal, 11).padding(.vertical, 9)
    }
    private func link(_ text: String, _ action: String, _ run: @escaping () -> Void) -> some View { HStack { Circle().fill(.orange).frame(width: 6, height: 6); Text(text); Spacer(); Button(action, action: run).buttonStyle(.plain).foregroundStyle(pale).fontWeight(.medium) }.font(.system(size: 12)).padding(.horizontal, 18).padding(.top, 11) }
    private var hint: String? {
        if !model.online { return "Looking for \(model.server.host ?? "her server")…" }
        if model.elsewhere != nil { return model.elsewhereHint }
        if let text = model.message ?? model.share.message { return text }
        if model.cooldown > 0, !model.inCall { return "One new call a minute." }
        return model.inCall && model.meeting && !model.muted ? "Listening quietly. Say “Thea” to ask her." : nil
    }
}

struct JobRow: View {
    let job: Job
    @ObservedObject var model: AppModel
    var compact = false
    @State private var open = false
    @State private var answer = ""
    private var color: Color { switch job.column { case .needsYou: .orange; case .running: pale; case .ready: .gray; case .done: .green } }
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
    @State private var held: TheaCamera.Held?
    @State private var from = CGPoint.zero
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
                    .overlay { GeometryReader { space in Color.clear.contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                        func spot(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x / space.size.width, y: p.y / space.size.height) }
                        if held == nil { let start = spot(drag.startLocation); held = camera.grab(CGPoint(x: start.x * FigureComposer.size.width, y: start.y * FigureComposer.size.height)); if case .hung(let thing) = held { let at = thing == .sign ? camera.signSpot : camera.annotationSpot; from = CGPoint(x: at.x - start.x, y: at.y - start.y) } }
                        let now = spot(drag.location)
                        switch held {
                        case .hung(let thing): var next = thing == .sign ? camera.signSpot : camera.annotationSpot; next.x = now.x + from.x; next.y = now.y + from.y; if thing == .sign { camera.signSpot = next.valid } else { camera.annotationSpot = next.valid }
                        case .thea: var next = camera.placement; next.x = now.x; next.y = now.y; camera.placement = next.valid
                        case nil: break
                        }
                    }.onEnded { _ in held = nil }) } }
                Text(camera.placement.inRoom ? "This is what others see. Teams shows you a mirror image. Click or drag on the floor to move her." : "This is what others see. Teams shows you a mirror image.").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }.font(.system(size: 13)).card().onAppear { camera.refresh() }.onDisappear { camera.previewing = false }
    }
    private var title: String { camera.watched ? "Thea Camera is in use" : camera.installed ? "Thea Camera is installed" : "Thea Camera is not installed" }
    private var detail: String { camera.installed ? "Choose Thea Camera in the other app's video settings. Your webcam turns on only while an app is using it." : TheaCamera.included ? "Adds a webcam showing you, with Thea beside you." : "This build needs an Apple developer signature before the camera can be installed." }
}
struct PlacementCard: View {
    @ObservedObject var camera: TheaCamera
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Her place in the picture").font(.system(size: 14, weight: .semibold))
            SwitchRow("Stand her in the room", $camera.placement.inRoom)
            if camera.placement.inRoom {
                HStack { Button(camera.fitting ? "Looking…" : "Auto fit to room") { camera.fitToRoom() }.buttonStyle(.borderedProminent).disabled(camera.fitting || !(camera.previewing || camera.watched)); Spacer(); Button("Reset") { camera.placement = Placement() }.controlSize(.small) }
                if let note = camera.fitNote { Text(note).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                EndsRow("Size", $camera.placement.height, 0.25...1, "Small", "Tall")
                EndsRow("Camera angle", $camera.placement.horizon, -0.3...0.55, "Looks down", "Level")
                LampRows(lamp: $camera.placement.lamp)
                EndsRow("Shadow", $camera.placement.shadow, 0...1, "Faint", "Strong")
                SwitchRow("Let people pass in front of her", $camera.placement.behindPeople)
            }
        }.font(.system(size: 13)).card()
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
                    Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(pale).padding(.top, 4)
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

#if os(iOS)
import SafariServices
import SwiftUI
import TheaFigure
import WebRTC

/// Thea on a phone: her address once, then only talking.
public struct PhoneView: View {
    @StateObject private var model = AppModel()
    @State private var ready = Server.isSet()
    @State private var editing = false
    @ObservedObject private var request = TalkRequest.shared
    @Environment(\.scenePhase) private var phase
    public init() {}
    private func answer() { guard request.asked, ready else { return }; request.asked = false; editing = false; model.talkWhenReady() }
    public var body: some View {
        ZStack {
            ink.ignoresSafeArea()
            if ready { TalkPage(model: model) { editing = true } } else { ServerPage(model: model) { ready = true } }
        }
        .tint(pale)
        .sheet(isPresented: $editing) { ZStack { ink.ignoresSafeArea(); ServerPage(model: model) { editing = false } }.tint(pale) }
        .onAppear { Theme.apply(); if ready { model.start() } else { model.tailnet.resume() }; answer() }
        .onChange(of: request.asked) { answer() }
        // iOS says so with a message each time, so never during a call, and only once a colour has settled.
        .task(id: IconWish(look: model.style.look, free: ready && phase == .active && !model.inCall)) { guard ready, phase == .active, !model.inCall else { return }; try? await Task.sleep(for: .seconds(2)); if !Task.isCancelled { AppIcon.match(model.style.look) } }
        .onChange(of: phase) { if phase == .active { Theme.apply() }; if phase == .active, ready { model.reconnect() }; if phase == .background { model.voice.leaveCamera() } }
    }
}

private struct IconWish: Equatable { let look: Look, free: Bool }

/// The Action Button, Siri and shortcuts ask for a call here.
@MainActor public final class TalkRequest: ObservableObject { public static let shared = TalkRequest(); @Published public var asked = false }

struct TalkPage: View {
    @ObservedObject var model: AppModel
    let settings: () -> Void
    private var waiting: Bool { !model.online || (model.cooldown > 0 && !model.inCall) }
    var body: some View {
        VStack(spacing: 0) {
            HStack { Spacer(); Button(action: settings) { Image(systemName: "gearshape").font(.system(size: 18)).foregroundStyle(.secondary).frame(width: 44, height: 44) }.accessibilityLabel("Settings") }.padding(.horizontal, 12)
            if let track = model.share.track { camera(track) } else {
                Spacer(minLength: 0)
                Button(action: model.talk) { TheaView(mood: model.mood, speech: model.speech).aspectRatio(240 / 270, contentMode: .fit).frame(maxWidth: 300).contentShape(Rectangle()) }
                    .buttonStyle(.plain).disabled(waiting).accessibilityLabel(model.elsewhere != nil ? model.label : model.inCall ? (model.muted ? "Unmute microphone" : "Mute microphone") : "Start talking")
            }
            Text(model.label).font(.title2.weight(.medium)).monospacedDigit().padding(.top, 18)
            Text(hint).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).padding(.top, 6).padding(.horizontal, 32)
            Spacer(minLength: 0)
            Group {
                if model.inCall {
                    HStack(spacing: 30) {
                        RoundButton(title: model.muted ? "Unmute" : "Mute", symbol: model.muted ? "mic.slash.fill" : "mic.fill", fill: model.muted ? accent : nil, action: model.talk)
                        RoundButton(title: model.share.source == .camera ? "Stop camera" : "Camera", symbol: model.share.source == .camera ? "video.fill" : "video", fill: model.share.source == .camera ? accent : nil) { model.toggleShare(.camera) }.disabled(model.share.busy)
                        RoundButton(title: "End", symbol: "phone.down.fill", fill: Color(red: 0.85, green: 0.25, blue: 0.3), action: model.hangUp)
                    }
                } else if model.elsewhere != nil {
                    RoundButton(title: "Continue here", symbol: "phone.arrow.down.left.fill", fill: accent, action: model.moveHere).disabled(!model.canMoveHere).accessibilityHint("Ends the call on the other device")
                } else {
                    RoundButton(title: "Talk", symbol: "mic.fill", fill: accent, action: model.talk).disabled(waiting || model.state == .connecting)
                }
            }.frame(height: 110).padding(.top, 14).padding(.bottom, 20)
        }
    }
    /// What she sees, with her small in the corner so it is clear she is still there.
    private func camera(_ track: RTCVideoTrack) -> some View {
        VideoPreview(track: track).scaleEffect(x: model.share.front ? -1 : 1)
            .frame(maxWidth: .infinity, maxHeight: .infinity).clipShape(RoundedRectangle(cornerRadius: 24)).accessibilityLabel("What Thea sees")
            .overlay(alignment: .bottomLeading) { TheaView(mood: model.mood, speech: model.speech).frame(width: 96, height: 108).padding(10).allowsHitTesting(false) }
            .overlay(alignment: .bottomTrailing) { Button(action: model.flipCamera) { Image(systemName: "arrow.triangle.2.circlepath.camera.fill").font(.system(size: 19)).foregroundStyle(.white).frame(width: 50, height: 50).background(.black.opacity(0.5), in: Circle()) }.disabled(model.share.busy).padding(14).accessibilityLabel(model.share.front ? "Use back camera" : "Use front camera") }
            .padding(.horizontal, 16)
            // Someone holding up a phone to show her something is not touching the screen.
            .onAppear { UIApplication.shared.isIdleTimerDisabled = true }.onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }
    private var hint: String {
        if !model.online { return "Trying \(model.server.host ?? "the server")…" }
        if let text = model.mismatch { return text }
        if model.elsewhere != nil { return model.elsewhereHint }
        if let text = model.message ?? model.share.message { return text }
        if model.share.source == .camera { return model.muted ? "She can see, but cannot hear you." : "She can see this. Just ask." }
        if model.cooldown > 0, !model.inCall { return "One new call a minute." }
        if model.state == .connecting { return "This takes a few seconds." }
        return model.inCall ? (model.muted ? "She cannot hear you." : "Just talk. You can lock your phone.") : "Tap to talk."
    }
}

struct RoundButton: View {
    let title: String, symbol: String
    /// Nil for a quiet button.
    let fill: Color?
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button(action: action) { VStack(spacing: 8) { Image(systemName: symbol).font(.system(size: 26, weight: .medium)).foregroundStyle(fill == nil ? Color.primary : .white).frame(width: 74, height: 74).background(fill ?? Color.primary.opacity(0.1), in: Circle()); Text(title).font(.footnote).foregroundStyle(Color.secondary) } }
            .buttonStyle(.plain).opacity(enabled ? 1 : 0.35).accessibilityLabel(title)
    }
}

struct ServerPage: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var tailnet: Tailnet
    let done: () -> Void
    @State private var address = Server.isSet() ? Server.saved().absoluteString : ""
    @State private var problem: String?
    @State private var checking = false
    @State private var typingAddress = false
    @State private var signingIn = false
    @FocusState private var typing: Bool
    @AppStorage(Theme.key) private var theme = Theme.system
    init(model: AppModel, done: @escaping () -> Void) { self.model = model; tailnet = model.tailnet; self.done = done }
    private var busy: Bool { checking || model.searching || (tailnet.wanted && !tailnet.running) }
    private var page: URL? { tailnet.status.url.flatMap(URL.init) }
    private var button: Color { accent }
    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            TheaView(mood: busy ? .thinking : .listening, speech: model.speech).frame(width: 142, height: 160)
            Text(!Server.isSet() ? (tailnet.running ? "Finding Thea" : "Meet Thea") : "Thea's server").font(.title2.weight(.semibold))
            Text(tailnet.wanted ? tailnet.explain(searching: model.searching) : "Sign in to Tailscale and she will be found for you. You do not need the Tailscale app.").font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            if Server.isSet() { Label(model.online ? "Connected to \(model.server.host ?? "")" : "Trying \(model.server.host ?? "")…", systemImage: "circle.fill").labelStyle(DotLabel(on: model.online)) }
            if tailnet.running, tailnet.status.servers?.isEmpty != false { Text("No Thea server is on this network yet. Check that hers is signed in to the same one.").font(.footnote).foregroundStyle(caution).multilineTextAlignment(.center) }
            if !tailnet.wanted || page != nil {
                Button { if tailnet.wanted { signingIn = true } else { model.signInToTailscale() } } label: { Text("Sign in with Tailscale").fontWeight(.semibold).frame(maxWidth: .infinity).padding(.vertical, 6) }.buttonStyle(.borderedProminent).tint(button)
            }
            if typingAddress {
                TextField("thea.your-network.ts.net", text: $address).keyboardType(.URL).textContentType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.go).focused($typing).onSubmit(connect)
                    .padding(14).background(well, in: RoundedRectangle(cornerRadius: 12)).accessibilityLabel("Server address")
                Button(checking ? "Connecting…" : "Connect", action: connect).disabled(checking || address.trimmingCharacters(in: .whitespaces).isEmpty)
            } else { Button("Enter an address instead") { typingAddress = true; typing = true }.font(.footnote).foregroundStyle(.secondary) }
            if let problem { Text(problem).font(.footnote).foregroundStyle(caution).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true) }
            if tailnet.wanted { Button(tailnet.running ? "Sign out of Tailscale" : "Cancel") { Task { await tailnet.signOut() } }.font(.footnote).foregroundStyle(.secondary) }
            Spacer(); Spacer()
            if Server.isSet() {
                VStack(spacing: 8) { Text("Theme").font(.footnote.weight(.semibold)).foregroundStyle(.secondary); Picker("Theme", selection: $theme) { ForEach(Theme.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.segmented) }.padding(.bottom, 24).onChange(of: theme) { Theme.apply(theme) }
            }
        }.padding(.horizontal, 28).frame(maxWidth: 460)
        .onChange(of: page) { signingIn = page != nil }
        .onChange(of: model.server) { done() }
        // Kept inside the app: iOS would pause Thea while Safari was in front.
        .sheet(isPresented: $signingIn) { if let page { SignInPage(url: page).ignoresSafeArea() } }
    }
    private func connect() {
        guard !checking else { return }
        checking = true; problem = nil; typing = false
        Task { do { try await model.use(server: try Server.parse(address)); done() } catch { problem = error.localizedDescription }; checking = false }
    }
}
private struct VideoPreview: UIViewRepresentable {
    let track: RTCVideoTrack
    func makeCoordinator() -> Holder { Holder() }
    final class Holder { var track: RTCVideoTrack? }
    func makeUIView(context: Context) -> RTCMTLVideoView { let view = RTCMTLVideoView(frame: .zero); view.videoContentMode = .scaleAspectFill; view.clipsToBounds = true; return view }
    func updateUIView(_ view: RTCMTLVideoView, context: Context) {
        guard context.coordinator.track !== track else { return }
        context.coordinator.track?.remove(view); track.add(view); context.coordinator.track = track
    }
    static func dismantleUIView(_ view: RTCMTLVideoView, coordinator: Holder) { coordinator.track?.remove(view) }
}
private struct DotLabel: LabelStyle {
    let on: Bool
    func makeBody(configuration: Configuration) -> some View { HStack(spacing: 7) { Circle().fill(on ? .green : .gray).frame(width: 7, height: 7); configuration.title.font(.footnote).foregroundStyle(.secondary) } }
}
private struct SignInPage: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
#endif

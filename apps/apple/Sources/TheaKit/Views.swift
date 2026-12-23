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
                if inOtherApp { row("Others hear Thea", "speaker.wave.2.fill", $audio.othersHearThea) }
            }.background(panel, in: RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(hair)).padding(.horizontal, 12).padding(.top, 14)
            if model.brain?.state == "working" { link("She is working on something", "Stop") { model.act("/api/brain/stop") } }
            if attention > 0 { link("\(attention) thing\(attention == 1 ? " needs" : "s need") you", "Open", openWindow) }
            if let error = audio.error ?? model.actionError { Caution(error).padding(.horizontal, 16).padding(.top, 10) }
            HStack { Button("Open Thea", action: openWindow); Spacer(); Button("Quit", action: quit) }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, 16).padding(.vertical, 13)
        }.frame(width: 288).background(ink).tint(accent)
    }
    @ViewBuilder private var controls: some View {
        if model.elsewhere != nil { wide("Continue on this Mac", "arrow.down.left", model.canMoveHere, model.moveHere).accessibilityHint("Ends the call on the other device") }
        else if model.inCall {
            HStack(spacing: 12) {
                CallButton(title: model.muted ? "Unmute" : "Mute", symbol: model.muted ? "mic.slash.fill" : "mic.fill", active: model.muted, action: model.talk)
                CallButton(title: "Camera", symbol: "video.fill", active: model.share.source == .camera) { model.toggleShare(.camera) }.disabled(model.share.busy)
                CallButton(title: "Screen", symbol: "rectangle.on.rectangle", active: model.share.source == .screen) { model.toggleShare(.screen) }.disabled(model.share.busy)
                CallButton(title: "End", symbol: "phone.down.fill", tint: stop, action: model.hangUp)
            }
        } else { wide(model.state == .connecting ? "Connecting…" : "Talk", "mic.fill", !waiting && model.state != .connecting, model.talk).help("⌃⌥T from anywhere") }
    }
    private func wide(_ title: String, _ symbol: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).frame(maxWidth: .infinity).frame(height: 38).background(accent, in: RoundedRectangle(cornerRadius: 11)) }.buttonStyle(.plain).disabled(!on).opacity(on ? 1 : 0.45)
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
#endif

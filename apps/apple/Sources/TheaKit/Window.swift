#if os(macOS)
import SwiftUI
import TheaFigure

public struct MainWindow: View {
    public enum Page: String, CaseIterable, Identifiable {
        case today = "Today", whiteboard = "Whiteboard", conversation = "Conversation", memory = "Memory", appearance = "Appearance", whatsapp = "WhatsApp", sound = "Sound", camera = "Camera", server = "Server", updates = "Updates"
        public var id: Self { self }
        var symbol: String { switch self { case .today: "sun.max"; case .whiteboard: "scribble.variable"; case .conversation: "bubble.left.and.bubble.right"; case .memory: "brain"; case .appearance: "paintpalette"; case .whatsapp: "message"; case .sound: "waveform"; case .camera: "video"; case .server: "server.rack"; case .updates: "sparkles" } }
        var detail: String {
            switch self {
            case .today: ""
            case .whiteboard: "Ask her to draw or write on it, by voice or on WhatsApp."
            case .conversation: "What you have both said, on every device."
            case .memory: "Who you are to her, what she remembers, and who she is."
            case .appearance: "How Thea looks, and how this app looks."
            case .whatsapp: "Message Thea when you are away from your Mac."
            case .sound: "How she hears you, and how to bring her into other apps."
            case .camera: "A webcam that shows you with Thea in the room."
            case .server: "Where she runs, how she talks and thinks, and how she is kept safe."
            case .updates: "The version of each part of Thea, and changes she has made to herself."
            }
        }
        static let groups: [(String?, [Page])] = [(nil, [.today, .whiteboard, .conversation, .memory, .appearance]), ("Connected", [.whatsapp, .sound, .camera]), ("Set up", [.server, .updates])]
    }
    @ObservedObject var model: AppModel
    @State private var page: Page
    public init(model: AppModel, page: Page = .today) { self.model = model; _page = State(initialValue: page) }
    public var body: some View {
        HStack(spacing: 0) {
            Sidebar(model: model, page: $page)
            Rectangle().fill(hair).frame(width: 1)
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if page != .today { VStack(alignment: .leading, spacing: 4) { Text(page.rawValue).font(.system(size: 24, weight: .bold)).accessibilityAddTraits(.isHeader); Text(page.detail).font(.system(size: 13)).foregroundStyle(.secondary) }.padding(.bottom, 8) }
                        content
                    }.frame(maxWidth: [.camera, .whiteboard].contains(page) ? 960 : 680, alignment: .leading).padding(.horizontal, 32).padding(.top, 44).padding(.bottom, 32).frame(maxWidth: .infinity)
                }.id(page)
                if let error = model.actionError {
                    HStack { Caution(error); Spacer(); Button("Dismiss", action: model.clearError).controlSize(.small) }.padding(.horizontal, 16).padding(.vertical, 10).background(caution.opacity(0.1)).overlay(alignment: .top) { Rectangle().fill(hair).frame(height: 1) }
                }
            }.background(LinearGradient(colors: [glow, ink], startPoint: .top, endPoint: .center))
        }.frame(minWidth: 780, minHeight: 600).background(ink).tint(accent).ignoresSafeArea()
        .task { while !Task.isCancelled { await model.refresh(); try? await Task.sleep(for: .seconds(3)) } }
        .onChange(of: page) { model.clearError() }
        .onDisappear { model.pairing = false }
    }
    @ViewBuilder private var content: some View {
        switch page {
        case .today: TodayPage(model: model)
        case .whiteboard: WhiteboardPage(model: model)
        case .conversation: ConversationPage(model: model)
        case .memory: MemoryPage(model: model)
        case .appearance: AppearancePage(model: model)
        case .whatsapp: WhatsAppPage(model: model)
        case .sound: DevicesPage(audio: model.audio, model: model)
        case .camera: CameraPage(model: model, camera: model.camera) { page = .whiteboard }
        case .server: ServerPage(model: model)
        case .updates: UpdatesPage(model: model)
        }
    }
}

/// Thea at the top on every page, so talking to her is never a page away.
private struct Sidebar: View {
    @ObservedObject var model: AppModel
    @Binding var page: MainWindow.Page
    private var waiting: Bool { !model.online || (model.cooldown > 0 && !model.inCall) }
    var body: some View {
        VStack(spacing: 0) {
            Button { if model.elsewhere == nil { model.talk() } } label: { TheaView(mood: model.mood, speech: model.speech).frame(width: 116, height: 130).contentShape(Rectangle()) }.buttonStyle(.plain).disabled(waiting).accessibilityHidden(true)
            Text(model.label).font(.system(size: 14, weight: .semibold)).monospacedDigit().multilineTextAlignment(.center).padding(.top, 2)
            if let hint { Text(hint).font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.center).lineLimit(3).fixedSize(horizontal: false, vertical: true).padding(.top, 2) }
            controls.padding(.top, 10).padding(.bottom, 16)
            ScrollView { VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(MainWindow.Page.groups.enumerated()), id: \.offset) { _, group in
                    if let title = group.0 { Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 10).padding(.top, 14).padding(.bottom, 2) }
                    ForEach(group.1) { item($0) }
                }
            } }
            NewerNotice(model: model) { page = .updates }
        }.padding(.horizontal, 12).padding(.top, 38).padding(.bottom, 12).frame(width: 212).background(side)
    }
    private var hint: String? {
        if !model.online { return "Looking for \(model.server.host ?? "her server")" }
        if model.elsewhere != nil { return model.elsewhereHint }
        if let text = model.message ?? model.share.message { return text }
        return model.inCall && model.meeting ? "Quiet unless named" : nil
    }
    @ViewBuilder private var controls: some View {
        if model.elsewhere != nil { Button("Continue on this Mac", action: model.moveHere).buttonStyle(.borderedProminent).disabled(!model.canMoveHere) }
        else if model.inCall {
            HStack(spacing: 8) {
                round(model.muted ? "mic.slash.fill" : "mic.fill", model.muted ? "Unmute" : "Mute", model.muted ? accent : Color.primary.opacity(0.12), model.muted ? .white : .primary, model.talk)
                round("phone.down.fill", "End call", Color(red: 0.8, green: 0.25, blue: 0.3), .white, model.hangUp)
            }
        } else { Button(action: model.talk) { Label(model.state == .connecting ? "Connecting…" : "Talk", systemImage: "mic.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).frame(width: 118, height: 32).background(accent, in: Capsule()) }.buttonStyle(.plain).disabled(waiting || model.state == .connecting).opacity(waiting || model.state == .connecting ? 0.45 : 1) }
    }
    private func round(_ symbol: String, _ title: String, _ fill: Color, _ words: Color, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(words).frame(width: 52, height: 32).background(fill, in: Capsule()) }.buttonStyle(.plain).help(title).accessibilityLabel(title)
    }
    private func item(_ target: MainWindow.Page) -> some View {
        let chosen = page == target
        return Button { page = target } label: {
            HStack(spacing: 9) {
                Image(systemName: target.symbol).font(.system(size: 13)).foregroundStyle(chosen ? .white : pale).frame(width: 20)
                Text(target.rawValue).font(.system(size: 13, weight: chosen ? .semibold : .regular)).foregroundStyle(chosen ? .white : .primary); Spacer(minLength: 0)
                mark(target)
            }.padding(.horizontal, 10).padding(.vertical, 7).background(chosen ? accent : .clear, in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
    }
    /// Only things that need attention get a mark.
    @ViewBuilder private func mark(_ target: MainWindow.Page) -> some View {
        let waiting = model.needsYou.count + model.approvals.count
        if target == .today, waiting > 0 { Text("\(waiting)").font(.system(size: 11, weight: .bold)).padding(.horizontal, 6).padding(.vertical, 1).background(.orange, in: Capsule()).foregroundStyle(.black).accessibilityLabel("\(waiting) need you") }
        else if target == .whiteboard, model.whiteboard.on { Image(systemName: "video.fill").font(.system(size: 10)).foregroundStyle(page == target ? .white : .secondary).help("On camera").accessibilityLabel("On camera") }
        else if (target == .server && (!model.online || model.backup?.state == "failing" || model.brain?.state == "error" || model.brain?.state == "setup")) || (target == .whatsapp && model.whatsapp?.enabled == true && !["connected", "connecting"].contains(model.whatsapp?.state ?? "")) { Circle().fill(.orange).frame(width: 7, height: 7).accessibilityLabel("Needs attention") }
    }
}

#endif

#if os(macOS)
import SwiftUI
import TheaFigure

public struct MainWindow: View {
    public enum Page: String, CaseIterable, Identifiable {
        case today = "Today", whiteboard = "Whiteboard", conversation = "Conversation", memory = "Memory", appearance = "Appearance", whatsapp = "WhatsApp", sound = "Sound", camera = "Camera", server = "Server", mac = "This Mac", updates = "Updates"
        public var id: Self { self }
        var symbol: String { switch self { case .today: "sun.max"; case .whiteboard: "scribble.variable"; case .conversation: "bubble.left.and.bubble.right"; case .memory: "brain"; case .appearance: "paintpalette"; case .whatsapp: "message"; case .sound: "waveform"; case .camera: "video"; case .server: "server.rack"; case .mac: "macbook"; case .updates: "sparkles" } }
        var detail: String {
            switch self {
            case .today: ""
            case .whiteboard: "Thea's own board. The switch on the Camera page puts it in your picture."
            case .conversation: "What you have both said, on every device."
            case .memory: "Who you are to her, what she remembers, and who she is."
            case .appearance: "How she looks, everywhere you see her."
            case .whatsapp: "Message Thea when you are away from your Mac."
            case .sound: "How she hears you, and how to bring her into other apps."
            case .camera: "A webcam that shows you with Thea in the room."
            case .server: "Where she runs, how she talks and thinks, and how she is kept safe."
            case .mac: "How she looks and behaves on this Mac."
            case .updates: "Changes Thea has made to herself, tested before release."
            }
        }
        static let groups: [(String?, [Page])] = [(nil, [.today, .whiteboard, .conversation, .memory, .appearance]), ("Connected", [.whatsapp, .sound, .camera]), ("Set up", [.server, .mac, .updates])]
    }
    @ObservedObject var model: AppModel
    @State private var page: Page
    public init(model: AppModel, page: Page = .today) { self.model = model; _page = State(initialValue: page) }
    public var body: some View {
        HStack(spacing: 0) {
            Sidebar(model: model, page: $page)
            Rectangle().fill(.white.opacity(0.07)).frame(width: 1)
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if page != .today { VStack(alignment: .leading, spacing: 4) { Text(page.rawValue).font(.system(size: 26, weight: .bold)); Text(page.detail).font(.system(size: 13)).foregroundStyle(.secondary) }.padding(.bottom, 6) }
                        content
                    }.frame(maxWidth: 680, alignment: .leading).padding(.horizontal, 32).padding(.top, 44).padding(.bottom, 32).frame(maxWidth: .infinity)
                }.id(page)
                if let error = model.actionError {
                    HStack { Image(systemName: "exclamationmark.triangle.fill"); Text(error).fixedSize(horizontal: false, vertical: true); Spacer(); Button("Dismiss", action: model.clearError).controlSize(.small) }.font(.system(size: 12)).foregroundStyle(.orange).padding(12).background(.orange.opacity(0.1))
                }
            }.background(LinearGradient(colors: [Color(red: 0.105, green: 0.1, blue: 0.16), ink], startPoint: .top, endPoint: .center))
        }.frame(minWidth: 780, minHeight: 600).background(ink).foregroundStyle(.white).tint(accent).preferredColorScheme(.dark).ignoresSafeArea()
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
        case .camera: CameraCard(camera: model.camera); BannerCard(model: model, camera: model.camera); SignCard(model: model, camera: model.camera); WhiteboardCameraCard(model: model, camera: model.camera); CaptionsCard(camera: model.camera); PlacementCard(camera: model.camera)
        case .server: ServerPage(model: model)
        case .mac: MacPage()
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
                    if let title = group.0 { Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary).padding(.leading, 10).padding(.top, 14).padding(.bottom, 2) }
                    ForEach(group.1) { item($0) }
                }
            } }
        }.padding(.horizontal, 12).padding(.top, 38).padding(.bottom, 12).frame(width: 212).background(Color(red: 0.055, green: 0.055, blue: 0.09))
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
                round(model.muted ? "mic.slash.fill" : "mic.fill", model.muted ? "Unmute" : "Mute", model.muted ? accent : .white.opacity(0.12), model.talk)
                round("phone.down.fill", "End call", Color(red: 0.8, green: 0.25, blue: 0.3), model.hangUp)
            }
        } else { Button(action: model.talk) { Label(model.state == .connecting ? "Connecting…" : "Talk", systemImage: "mic.fill").font(.system(size: 13, weight: .semibold)).frame(width: 118, height: 32).background(accent, in: Capsule()) }.buttonStyle(.plain).disabled(waiting || model.state == .connecting).opacity(waiting || model.state == .connecting ? 0.45 : 1) }
    }
    private func round(_ symbol: String, _ title: String, _ fill: Color, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 14, weight: .medium)).frame(width: 52, height: 32).background(fill, in: Capsule()) }.buttonStyle(.plain).help(title).accessibilityLabel(title)
    }
    private func item(_ target: MainWindow.Page) -> some View {
        let chosen = page == target
        return Button { page = target } label: {
            HStack(spacing: 9) {
                Image(systemName: target.symbol).font(.system(size: 13)).foregroundStyle(chosen ? .white : pale).frame(width: 20)
                Text(target.rawValue).font(.system(size: 13, weight: chosen ? .semibold : .regular)); Spacer(minLength: 0)
                mark(target)
            }.padding(.horizontal, 10).padding(.vertical, 7).background(chosen ? accent.opacity(0.75) : .clear, in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
    }
    /// Only things that need attention get a mark.
    @ViewBuilder private func mark(_ target: MainWindow.Page) -> some View {
        let waiting = model.needsYou.count + model.approvals.count
        if target == .today, waiting > 0 { Text("\(waiting)").font(.system(size: 11, weight: .bold)).padding(.horizontal, 6).padding(.vertical, 1).background(.orange, in: Capsule()).foregroundStyle(.black).accessibilityLabel("\(waiting) need you") }
        else if target == .whiteboard, model.whiteboard.on { Circle().fill(.orange).frame(width: 7, height: 7).accessibilityLabel("On camera") }
        else if (target == .server && (!model.online || model.backup?.state == "failing" || model.brain?.state == "error" || model.brain?.state == "setup")) || (target == .whatsapp && model.whatsapp?.enabled == true && !["connected", "connecting"].contains(model.whatsapp?.state ?? "")) { Circle().fill(.orange).frame(width: 7, height: 7).accessibilityLabel("Needs attention") }
    }
}

struct TodayPage: View {
    @ObservedObject var model: AppModel
    @State private var all = false
    private var reminders: [Reminder] { model.reminders?.reminders ?? [] }
    private var finished: [Job] { model.jobs.filter { $0.column == .done } }
    private var active: [Job] { model.running + model.jobs.filter { $0.column == .ready } }
    private var waiting: Int { model.needsYou.count + model.approvals.count }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Self.greeting(Calendar.current.component(.hour, from: Date()), name: model.identity?.name)).font(.system(size: 28, weight: .bold))
            Text(Self.summary(waiting: waiting, active: active.count, next: reminders.first?.when)).font(.system(size: 14)).foregroundStyle(.secondary)
        }.padding(.bottom, 6)
        if waiting > 0 {
            Panel("Needs you", symbol: "hand.raised.fill", color: .orange) {
                ForEach(model.approvals) { item in line(item.id, model.approvals.first?.id) { HStack(alignment: .top) { VStack(alignment: .leading, spacing: 3) { Text("For review").font(.system(size: 11, weight: .semibold)).foregroundStyle(.orange); Text(item.action).fixedSize(horizontal: false, vertical: true) }; Spacer(); Button("Dismiss") { model.act("/api/approvals/\(item.id)/dismiss") }.controlSize(.small) } } }
                ForEach(model.needsYou) { job in line(job.id, model.approvals.isEmpty ? model.needsYou.first?.id : nil) { JobRow(job: job, model: model) } }
            }
        }
        if !active.isEmpty { Panel("Working on", symbol: "gearshape.2.fill", color: pale) { ForEach(active) { job in line(job.id, active.first?.id) { JobRow(job: job, model: model) } } } }
        if !reminders.isEmpty {
            Panel("Coming up", symbol: "bell.fill", color: Color(red: 0.5, green: 0.75, blue: 1)) {
                ForEach(reminders) { item in line(String(item.id), reminders.first.map { String($0.id) }) { HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) { Text(item.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true); HStack(spacing: 5) { if item.cron != nil { Image(systemName: "repeat").accessibilityLabel("Repeats") }; Text(item.when + (item.task == true ? " · she does this and tells you" : "")) }.font(.system(size: 12)).foregroundStyle(.secondary) }
                    Spacer(); Button("Cancel") { model.act("/api/reminders/cancel", ["id": item.id]) }.controlSize(.small).accessibilityLabel("Cancel reminder: \(item.text)")
                } } }
            }
        }
        if !finished.isEmpty {
            Panel("Finished", symbol: "checkmark.circle.fill", color: .green) {
                let shown = all ? finished : Array(finished.prefix(4))
                ForEach(shown) { job in line(job.id, shown.first?.id) { JobRow(job: job, model: model) } }
                if finished.count > 4 { Button(all ? "Show fewer" : "Show all \(finished.count)") { all.toggle() }.buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(pale).padding(.top, 4) }
            }
        }
        if waiting == 0, active.isEmpty, reminders.isEmpty {
            Panel("Try asking her", symbol: "sparkles", color: pale) { ForEach(["“Remind me at five to call my sister.”", "“Every weekday at eight, tell me what's on today.”", "“Look into this for me and tell me when you're done.”"], id: \.self) { Text($0).foregroundStyle(.secondary).padding(.vertical, 2) } }
        }
        if let autonomy = model.autonomy, autonomy.enabled {
            HStack(spacing: 8) {
                Circle().fill(autonomy.paused ? .orange : .green).frame(width: 7, height: 7)
                Text(autonomy.paused ? "She is not following up on jobs by herself." : "She follows up on jobs by herself."); Spacer()
                Button(autonomy.paused ? "Resume" : "Pause") { model.act(autonomy.paused ? "/api/autonomy/resume" : "/api/autonomy/pause") }.controlSize(.small)
            }.font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, 4)
            if let error = autonomy.lastError { Text(error).font(.system(size: 12)).foregroundStyle(.orange).padding(.horizontal, 4) }
        }
    }
    private func line<Content: View>(_ id: String, _ first: String?, @ViewBuilder content: () -> Content) -> some View { VStack(alignment: .leading, spacing: 10) { if id != first { Divider().opacity(0.4) }; content() } }
    nonisolated static func greeting(_ hour: Int, name: String?) -> String { (hour < 5 ? "Still up" : hour < 12 ? "Good morning" : hour < 18 ? "Good afternoon" : "Good evening") + (name.map { ", " + $0 } ?? "") + (hour < 5 ? "?" : "") }
    nonisolated static func summary(waiting: Int, active: Int, next: String?) -> String {
        let parts = [waiting > 0 ? "\(waiting) thing\(waiting == 1 ? " needs" : "s need") you" : nil, active > 0 ? "\(active) job\(active == 1 ? "" : "s") under way" : nil, waiting == 0 ? next.map { "next reminder " + $0 } : nil].compactMap { $0 }
        guard let first = parts.first else { return "Nothing needs you right now." }
        return ([first.prefix(1).uppercased() + first.dropFirst()] + parts.dropFirst()).joined(separator: " · ")
    }
}

struct ConversationPage: View {
    @ObservedObject var model: AppModel
    var body: some View {
        if model.turns.isEmpty { Text("Your conversation will appear here once you talk or message.").foregroundStyle(.secondary) }
        ScrollViewReader { scroll in
            VStack(spacing: 8) {
                ForEach(model.turns) { turn in
                    let mine = turn.speaker == "user", guest = turn.speaker == "guest"
                    HStack { if mine { Spacer(minLength: 80) }
                        VStack(alignment: .leading, spacing: 3) { if guest { Text("Someone else in the meeting").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary) }; Text(turn.text.trimmingCharacters(in: .whitespacesAndNewlines)).font(.system(size: 13)).lineSpacing(2).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 13).padding(.vertical, 9)
                            .background(mine ? accent.opacity(0.7) : .white.opacity(guest ? 0.035 : 0.08), in: RoundedRectangle(cornerRadius: 15)).accessibilityLabel((mine ? "You: " : guest ? "Someone else: " : "Thea: ") + turn.text) }
                        if !mine { Spacer(minLength: 80) } }.id(turn.id)
                }
            }.onAppear { scroll.scrollTo(model.turns.last?.id, anchor: .bottom) }.onChange(of: model.turns.last?.id) { scroll.scrollTo(model.turns.last?.id, anchor: .bottom) }
        }
    }
}

struct MacPage: View {
    @ObservedObject private var appearance = Appearance.shared
    @AppStorage("animate") private var animate = true
    @AppStorage(FloatingThea.shownKey) private var floating = false
    @AppStorage(FloatingThea.sizeKey) private var size = FloatingThea.defaultSize
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            option("Show Thea on screen", "She floats above your windows. Click her to talk or mute, drag to move, right-click for more. She also appears if you share your whole screen.", $floating)
            if floating { HStack { Text("Size"); Slider(value: $size, in: 90...420) } }
            Divider().opacity(0.4)
            option("Keep her moving", "Animates her even when your Mac is set to reduce motion.", $animate)
        }.font(.system(size: 13)).card()
        Panel("Shortcuts", symbol: "keyboard", color: pale) { shortcut("⌃⌥T", "Talk, then mute and unmute"); shortcut("⌃⌥M", "Hide Thea's voice from other people in a meeting") }
    }
    private func option(_ title: String, _ detail: String, _ on: Binding<Bool>) -> some View { Toggle(isOn: on) { VStack(alignment: .leading, spacing: 3) { Text(title).font(.system(size: 14, weight: .semibold)); Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }.frame(maxWidth: .infinity, alignment: .leading) }.toggleStyle(.switch) }
    private func shortcut(_ keys: String, _ meaning: String) -> some View { HStack(spacing: 12) { Text(keys).font(.system(size: 12, weight: .semibold, design: .monospaced)).padding(.horizontal, 8).padding(.vertical, 4).background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 6)); Text(meaning) } }
}

struct UpdatesPage: View {
    @ObservedObject var model: AppModel
    var body: some View {
        let updates = model.releases?.updates.prefix(8) ?? []
        if model.releases?.health?.supervised == false { Text("Updates cannot be released right now, because Thea was started without her supervisor.").font(.system(size: 12)).foregroundStyle(.orange) }
        if updates.isEmpty { Text("None yet. Ask her to change something about herself.").foregroundStyle(.secondary) }
        ForEach(updates) { item in
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top) { Text(item.goal).font(.system(size: 13, weight: .medium)).fixedSize(horizontal: false, vertical: true); Spacer(); StatusPill(text: item.state.replacingOccurrences(of: "_", with: " ").capitalized, color: item.state == "live" ? .green : ["failed", "rolled_back"].contains(item.state) ? .orange : pale) }
                Text((item.tests?.passed == true ? "Checks passed" : "Checks pending") + (item.trial?.passed == true ? " · Trial passed" : " · Trial pending") + (item.commit.map { " · " + $0.prefix(8) } ?? "")).font(.system(size: 12)).foregroundStyle(.secondary)
                if let text = item.error { Text(text).font(.system(size: 12)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
                if let by = item.approvedBy { Text("Decision by \(by): \(item.reason ?? "")").font(.system(size: 12)).foregroundStyle(.secondary) }
                if let diff = item.diff { DisclosureGroup("What changed") { Text(diff).font(.system(size: 11, design: .monospaced)).textSelection(.enabled) }.font(.system(size: 12)) }
                if item.state == "ready" { Button("Release update") { model.act("/api/releases/\(item.id)/approve", ["commit": item.commit ?? ""]) }.buttonStyle(.borderedProminent).disabled(model.releases?.health?.supervised != true) }
            }.card()
        }
    }
}

/// A switch at the right-hand edge, so a column of them lines up.
struct SwitchRow: View {
    let title: String; @Binding var on: Bool
    init(_ title: String, _ on: Binding<Bool>) { self.title = title; _on = on }
    var body: some View { Toggle(isOn: $on) { Text(title).frame(maxWidth: .infinity, alignment: .leading) }.toggleStyle(.switch) }
}
/// A label column shared by every form.
struct FormRow<Content: View>: View {
    let title: String; @ViewBuilder let content: () -> Content
    init(_ title: String, @ViewBuilder content: @escaping () -> Content) { self.title = title; self.content = content }
    var body: some View { HStack { Text(title).frame(width: 118, alignment: .leading); content().accessibilityLabel(title); Spacer(minLength: 0) } }
}
struct StatusPill: View {
    let text: String, color: Color
    var body: some View { HStack(spacing: 5) { Circle().fill(color).frame(width: 6, height: 6); Text(text).font(.system(size: 11, weight: .medium)) }.padding(.horizontal, 8).padding(.vertical, 3).background(color.opacity(0.14), in: Capsule()) }
}
struct Panel<Content: View>: View {
    let title: String, symbol: String, color: Color; @ViewBuilder let content: () -> Content
    init(_ title: String, symbol: String, color: Color, @ViewBuilder content: @escaping () -> Content) { self.title = title; self.symbol = symbol; self.color = color; self.content = content }
    var body: some View { VStack(alignment: .leading, spacing: 10) { HStack(spacing: 7) { Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(color); Text(title).font(.system(size: 14, weight: .semibold)) }; content() }.font(.system(size: 13)).card() }
}
extension View { func card() -> some View { padding(16).frame(maxWidth: .infinity, alignment: .leading).background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.07))) } }
#endif

#if os(macOS)
import SwiftUI
import TheaFigure

struct TodayPage: View {
    @ObservedObject var model: AppModel
    @State private var all = false
    private var reminders: [Reminder] { model.reminders?.reminders ?? [] }
    private var finished: [Job] { model.jobs.filter { $0.column == .done } }
    private var active: [Job] { model.running + model.jobs.filter { $0.column == .ready } }
    private var waiting: Int { model.needsYou.count + model.approvals.count }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Self.greeting(Calendar.current.component(.hour, from: Date()), name: model.identity?.name)).font(.system(size: 26, weight: .bold)).accessibilityAddTraits(.isHeader)
            Text(model.online ? Self.summary(waiting: waiting, active: active.count, next: reminders.first?.when) : "Not connected to Thea right now, so this may be out of date.").font(.system(size: 14)).foregroundStyle(.secondary)
        }.padding(.bottom, 8)
        if waiting > 0 {
            Block("Needs you") {
                ForEach(model.approvals) { item in HStack(alignment: .top, spacing: 10) { Image(systemName: "eye.circle.fill").foregroundStyle(.orange).accessibilityHidden(true); VStack(alignment: .leading, spacing: 2) { Text("For review").fontWeight(.medium); Hint(item.action) }; Spacer(); Button("Dismiss") { model.act("/api/approvals/\(item.id)/dismiss") } } }
                ForEach(model.needsYou) { JobRow(job: $0, model: model) }
            }
        }
        if !active.isEmpty { Block("Working on") { ForEach(active) { JobRow(job: $0, model: model) } } }
        if !reminders.isEmpty {
            Block("Coming up") {
                ForEach(reminders) { item in
                    HStack(spacing: 10) {
                        Image(systemName: item.cron != nil ? "repeat" : "bell").font(.system(size: 12)).foregroundStyle(pale).frame(width: 16).accessibilityLabel(item.cron != nil ? "Repeats" : "Reminder")
                        VStack(alignment: .leading, spacing: 2) { Text(item.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true); Hint(item.when + (item.task == true ? " · she does this and tells you" : "")) }
                        Spacer(); IconButton("xmark", "Cancel: \(item.text)") { model.act("/api/reminders/cancel", ["id": item.id]) }
                    }
                }
            }
        }
        if !finished.isEmpty {
            Block("Finished") { ForEach(all ? finished : Array(finished.prefix(4))) { JobRow(job: $0, model: model) } } accessory: { if finished.count > 4 { Button(all ? "Show fewer" : "Show all \(finished.count)") { all.toggle() }.buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(pale) } }
        }
        if model.online, waiting == 0, active.isEmpty, reminders.isEmpty {
            Block("Try asking her") { ForEach([("bell", "“Remind me at five to call my sister.”"), ("repeat", "“Every weekday at eight, tell me what's on today.”"), ("magnifyingglass", "“Look into this for me and tell me when you're done.”")], id: \.1) { symbol, text in HStack(spacing: 10) { Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(pale).frame(width: 16); Text(text) } } }
        }
        if let autonomy = model.autonomy, autonomy.enabled {
            Block {
                SwitchRow("Following up by herself", "She deals with finished and stuck jobs without waiting for you. Switch off to pause.", Binding(get: { !autonomy.paused }, set: { model.act($0 ? "/api/autonomy/resume" : "/api/autonomy/pause") }))
                if let error = autonomy.lastError { Caution(error) }
            }
        }
    }
    nonisolated static func greeting(_ hour: Int, name: String?) -> String { (hour < 5 ? "Still up" : hour < 12 ? "Good morning" : hour < 18 ? "Good afternoon" : "Good evening") + (name.map { ", " + $0 } ?? "") + (hour < 5 ? "?" : "") }
    nonisolated static func summary(waiting: Int, active: Int, next: String?) -> String {
        let parts = [waiting > 0 ? "\(waiting) thing\(waiting == 1 ? " needs" : "s need") you" : nil, active > 0 ? "\(active) job\(active == 1 ? "" : "s") under way" : nil, waiting == 0 ? next.map { "next reminder " + $0 } : nil].compactMap { $0 }
        guard let first = parts.first else { return "Nothing needs you right now." }
        return ([first.prefix(1).uppercased() + first.dropFirst()] + parts.dropFirst()).joined(separator: " · ")
    }
}

/// A job. Anything it needs from you is in plain sight; the rest opens on a click.
struct JobRow: View {
    let job: Job
    @ObservedObject var model: AppModel
    @State private var open = false
    @State private var answer = ""
    private var asks: Bool { job.openQuestion?.kind == "question" }
    private var mark: (symbol: String, color: Color) {
        switch job.state { case "failed": ("xmark.circle.fill", caution); case "cancelled": ("minus.circle", .secondary); case "done": ("checkmark.circle.fill", good); case "ready": ("clock", .secondary); case "starting", "running": ("circle.dotted", pale); default: ("questionmark.circle.fill", .orange) }
    }
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: mark.symbol).font(.system(size: 14)).foregroundStyle(mark.color).frame(width: 16).padding(.top, 1).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 9) {
                Button { open.toggle() } label: {
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) { Text(job.title).fontWeight(.medium).lineLimit(open ? nil : 1); Text(summary).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(open || job.column == .needsYou ? nil : 1).multilineTextAlignment(.leading) }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).rotationEffect(.degrees(open ? 90 : 0)).padding(.top, 4)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityHint(open ? "Hide details" : "Show details")
                if asks { HStack { TextField("Your answer", text: $answer).textFieldStyle(.roundedBorder).onSubmit(send); Button("Send", action: send).buttonStyle(.borderedProminent).disabled(answer.trimmingCharacters(in: .whitespaces).isEmpty) }.disabled(!model.online) }
                if job.canApprove || job.state == "failed" { HStack { if job.canApprove { Button("Approve") { model.act(on: job, "approve") }.buttonStyle(.borderedProminent) }; if job.state == "failed" { Button("Try again") { model.act(on: job, "retry") } } }.disabled(!model.online) }
                if open { details }
            }
        }
    }
    private var summary: String { (job.state == "failed" ? "Failed. " : job.state == "cancelled" ? "Cancelled. " : "") + (job.column == .needsYou ? job.openQuestion?.text ?? job.outline : job.outline) }
    @ViewBuilder private var details: some View {
        VStack(alignment: .leading, spacing: 9) {
            detail("Asked for", job.prompt)
            if let error = job.error { detail("What went wrong", error) }
            if let result = job.result { detail("Result", result) } else if job.update != summary { detail("Latest", job.update) }
            detail("Folder", job.cwd ?? job.repo)
            if let run = job.run { detail("Worker", "Attempt \(run.attempt)" + [run.sessionName, run.branch].compactMap { $0 }.map { " · " + $0 }.joined()) }
            if !job.isFinished { Button("Cancel job", role: .destructive) { model.act(on: job, "cancel") }.controlSize(.small).disabled(!model.online) }
        }.padding(.top, 2)
    }
    private func send() { guard !answer.trimmingCharacters(in: .whitespaces).isEmpty else { return }; model.act(on: job, "answer", answer: answer); answer = "" }
    private func detail(_ title: String, _ text: String) -> some View { VStack(alignment: .leading, spacing: 2) { Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary); Text(text).font(.system(size: 12)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) } }
}

struct ConversationPage: View {
    @ObservedObject var model: AppModel
    var body: some View {
        if model.turns.isEmpty { Blank("bubble.left.and.bubble.right", "Nothing said yet", "Press Talk, or message her on WhatsApp. Everything you both say appears here.") }
        ScrollViewReader { scroll in
            VStack(spacing: 0) {
                ForEach(Array(model.turns.enumerated()), id: \.element.id) { index, turn in
                    let before = index > 0 ? model.turns[index - 1] : nil, after = index + 1 < model.turns.count ? model.turns[index + 1] : nil
                    if let day = Self.day(turn.date, after: before?.date, first: before == nil) { Text(day).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).padding(.top, before == nil ? 0 : 22).padding(.bottom, 10).accessibilityAddTraits(.isHeader) }
                    bubble(turn, last: after?.speaker != turn.speaker || Self.day(after?.date, after: turn.date, first: false) != nil).id(turn.id)
                }
            }.onAppear { scroll.scrollTo(model.turns.last?.id, anchor: .bottom) }.onChange(of: model.turns.last?.id) { scroll.scrollTo(model.turns.last?.id, anchor: .bottom) }
        }
    }
    /// `last` of a run by one person carries the time.
    private func bubble(_ turn: Turn, last: Bool) -> some View {
        let mine = turn.speaker == "user", guest = turn.speaker == "guest"
        return VStack(alignment: mine ? .trailing : .leading, spacing: 4) {
            Text(turn.text.trimmingCharacters(in: .whitespacesAndNewlines)).font(.system(size: 13)).lineSpacing(2).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).foregroundStyle(mine ? .white : .primary).padding(.horizontal, 13).padding(.vertical, 8)
                .background(mine ? accent : guest ? .clear : panel, in: RoundedRectangle(cornerRadius: 15)).overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(mine ? .clear : hair)).accessibilityLabel((mine ? "You: " : guest ? "Someone else: " : "Thea: ") + turn.text)
            if last { Text([guest ? "Someone else in the meeting" : mine ? nil : "Thea", turn.date?.formatted(date: .omitted, time: .shortened)].compactMap { $0 }.joined(separator: " · ")).font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 6) }
        }.frame(maxWidth: 480, alignment: mine ? .trailing : .leading).frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading).padding(.bottom, last ? 14 : 4)
    }
    /// A heading where the day changes.
    nonisolated static func day(_ date: Date?, after before: Date?, first: Bool, now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard let date, first || before.map({ !calendar.isDate($0, inSameDayAs: date) }) == true else { return nil }
        let away = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        return away == 0 ? "Today" : away == 1 ? "Yesterday" : date.formatted(.dateTime.weekday(.wide).day().month(.wide))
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
    private static let groups = [("owner", "About you"), ("preference", "Preference"), ("person", "Person"), ("project", "Project"), ("other", "Other")]
    var body: some View {
        Group {
            if let identity = model.identity { content(identity) } else { Hint("Checking…") }
        }.onAppear(perform: load).onChange(of: model.identity) { load() }
    }
    @ViewBuilder private func content(_ identity: Identity) -> some View {
        Block("You") {
            Row("What she calls you", identity.name == nil ? "She does not know you yet. You can also just tell her." : nil) {
                TextField("Your name", text: $name).textFieldStyle(.roundedBorder).frame(width: 220).onSubmit(saveName).accessibilityLabel("Your name")
                if !trimmed(name).isEmpty, trimmed(name) != identity.name { Button("Save", action: saveName).buttonStyle(.borderedProminent).disabled(busy) }
            }
        }
        Block("What she remembers", "She saves lasting things you tell her. Forgetting one does not change past conversations.") {
            ForEach(Self.groups, id: \.0) { kind, title in
                ForEach(Array(identity.memories.filter { $0.kind == kind }.reversed())) { item in
                    HStack(spacing: 12) { Text(item.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true); Spacer(minLength: 0); Text(title).font(.system(size: 11)).foregroundStyle(.secondary); IconButton("xmark", "Forget: \(item.text)") { send(["forget": item.id], to: "/api/memories") }.disabled(busy) }
                }
            }
            HStack { TextField(identity.memories.isEmpty ? "Nothing yet. Tell her something to remember" : "Tell her something to remember", text: $fact).textFieldStyle(.roundedBorder).onSubmit(saveFact); Button("Remember", action: saveFact).disabled(busy || trimmed(fact).isEmpty) }
        }
        Block("Her soul", "Her personality and how she talks. It cannot change what she is allowed to do.") {
            VStack(alignment: .leading, spacing: 10) {
                TextEditor(text: $soul).font(.system(size: 13)).lineSpacing(3).scrollContentBackground(.hidden).scrollIndicators(.never).frame(minHeight: 150).padding(.horizontal, -5).accessibilityLabel("Her soul")
                if soul != identity.soul { SaveBar(saving: busy, ready: !trimmed(soul).isEmpty && soul.count <= 4000, undo: { soul = identity.soul }) { send(["soul": soul], to: "/api/identity") } }
            }
        } accessory: { if identity.custom == true { Button("Use the original") { send(["soul": ""], to: "/api/identity") }.controlSize(.small).disabled(busy) } }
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
        Block {
            SwitchRow("Message Thea on WhatsApp", summary, Binding(get: { status?.enabled == true }, set: { change(["enabled": $0]) })).disabled(busy || status == nil)
            if status?.enabled == true, status?.state == "error" { Row("Connection lost", status?.message) { Button("Pair again") { change([:], path: "/api/whatsapp/unlink") }.disabled(busy) } }
            else if status?.enabled == true, status?.state != "connected" {
                Row("Pair a phone", "On the phone Thea will use, open WhatsApp → Linked devices → Link a device, then scan the code. Keep it private.") { Button(model.pairing ? "Hide code" : "Show code") { model.pairing.toggle() } }
                if model.pairing {
                    Group {
                        if let data = status?.qr?.split(separator: ",").last.flatMap({ Data(base64Encoded: String($0)) }), let image = NSImage(data: data) { Image(nsImage: image).interpolation(.none).resizable().frame(width: 220, height: 220).padding(10).background(.white, in: RoundedRectangle(cornerRadius: 10)).accessibilityLabel("Pairing code") }
                        else { HStack(spacing: 8) { ProgressView().controlSize(.small); Hint("Waiting for a fresh code…") } }
                    }.frame(maxWidth: .infinity).padding(.vertical, 6)
                }
            }
            if status?.state == "connected" { Row("Linked phone", status?.account.map { "+" + $0 }) { Button("Unlink…") { unlinking = true }.disabled(busy) } }
            if let count = status?.uncertain, count > 0 { Caution("\(count) message\(count == 1 ? "" : "s") may or may not have been sent. Check before repeating.") }
        }
        .confirmationDialog("Unlink this WhatsApp?", isPresented: $unlinking) { Button("Unlink", role: .destructive) { change([:], path: "/api/whatsapp/unlink") } } message: { Text("Thea stops receiving messages until you scan a new code. Allowed numbers are kept.") }
        if let allow = status?.allow {
            Block("Who can message her", "Everyone else is ignored.") {
                Caution("Anyone here can tell Thea to do anything, including running commands on her server.")
                ForEach(allow, id: \.self) { item in HStack { Text("+" + item).monospacedDigit().textSelection(.enabled); Spacer(); IconButton("xmark", "Remove +\(item)") { change(["remove": item]) }.disabled(busy) } }
                if allow.isEmpty { Hint("Nobody yet. Only the linked phone's own “Message yourself” chat works.") }
                HStack { TextField("+44 7700 900123", text: $number).textFieldStyle(.roundedBorder).onSubmit(add).accessibilityLabel("Phone number to allow"); Button("Add", action: add).disabled(busy || number.trimmingCharacters(in: .whitespaces).isEmpty) }
            }
        }
    }
    private var summary: String {
        guard let status else { return "Checking…" }
        guard status.enabled else { return "Off. Turn it on to pair a phone." }
        switch status.state {
        case "connected": return "Connected. Message her from a number listed below."
        case "pairing": return "Ready to pair. A spare number is best, because WhatsApp may restrict unofficial connections."
        case "error": return "Not working."
        default: return status.message ?? "Connecting…"
        }
    }
    private func add() { let value = number; guard !busy, !value.trimmingCharacters(in: .whitespaces).isEmpty else { return }; change(["add": value]) { if number == value { number = "" } } }
    private func change(_ body: [String: Any], path: String = "/api/whatsapp", then: @escaping () -> Void = {}) {
        busy = true; Task { if await model.save(body, to: path) { then() }; busy = false }
    }
}

struct DevicesPage: View {
    @ObservedObject var audio: DeviceAudio
    @ObservedObject var model: AppModel
    private var busy: Bool { model.voice.session != nil }
    private var on: Bool { audio.enabled && audio.installed }
    var body: some View {
        if let error = audio.error { Caution(error) }
        Block("Microphone and speaker") {
            Row("She hears") { VStack(alignment: .trailing, spacing: 6) { Picker("", selection: $audio.microphone) { Text("Same as Mac").tag(""); ForEach(audio.microphones) { Text($0.name).tag($0.id) } }.labelsHidden().frame(width: 260); if audio.running { level(audio.microphoneLevel) } } }
            Row("She speaks on") { Picker("", selection: $audio.speaker) { Text("Same as Mac").tag(""); ForEach(audio.speakers) { Text($0.name).tag($0.id) } }.labelsHidden().frame(width: 260) }
            if audio.waitsForNextCall { Caution("This starts with your next call to Thea.") }
        }
        Block("Meetings") {
            SwitchRow("Meeting mode", "She stays quiet unless named, and only follows your microphone.", Binding(get: { model.meeting }, set: { model.setMeeting($0) }))
            if on, audio.usedByApp, !model.meeting { Caution("Anyone she can hear can give her instructions.") }
            if on, model.meeting { Hint("Wear headphones, so she can tell you from everyone else.") }
        }
        Block("In other apps", "Bring Thea into Teams, Zoom and other calls.") {
            SwitchRow("Use Thea in other apps", busy ? "End your call with Thea to change this." : !audio.installed ? "Adds Thea Mic and Thea Speaker to your Mac. Needs your password, and sound stops for a moment." : on ? "Choose Thea Mic and Thea Speaker in the other app. Meeting mode then turns on by itself." : "Thea Mic and Thea Speaker are installed, but silent while this is off.", Binding(get: { on }, set: { audio.setVirtualDevices($0) })).disabled(busy)
            if on {
                Row("Thea Mic", "Your microphone and Thea's voice.") { if audio.running { level(audio.meetingLevel) } }
                Row("Thea Speaker", "What you hear, and what Thea hears.") { EmptyView() }
                SwitchRow("Others hear Thea", $audio.othersHearThea); SwitchRow("Thea hears the other app", $audio.theaHearsMeeting)
            }
            if audio.installed { Row("Remove from this Mac", "Takes Thea Mic and Thea Speaker away.") { Button("Remove") { audio.uninstall() }.disabled(busy) } }
        }
        Block("Shortcuts", "These work in any app.") { shortcut(["⌃", "⌥", "T"], "Talk, then mute and unmute"); shortcut(["⌃", "⌥", "M"], "Hide Thea's voice from other people in a meeting") }
    }
    private func shortcut(_ keys: [String], _ meaning: String) -> some View { Row(meaning) { HStack(spacing: 4) { ForEach(keys, id: \.self) { Text($0).font(.system(size: 12, weight: .medium)).frame(width: 24, height: 22).background(well, in: RoundedRectangle(cornerRadius: 5)).overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(hair)) } } } }
    private func level(_ value: Float) -> some View {
        ZStack(alignment: .leading) { Capsule().fill(well); Capsule().fill(.green).frame(width: 252 * CGFloat(min(1, max(0, value).squareRoot()))) }.frame(width: 252, height: 4).animation(.linear(duration: 0.2), value: value).accessibilityHidden(true)
    }
}

struct UpdatesPage: View {
    @ObservedObject var model: AppModel
    var body: some View {
        let updates = Array(model.releases?.updates.prefix(8) ?? [])
        if model.releases?.health?.supervised == false { Caution("Updates cannot be released right now, because Thea was started without her supervisor.") }
        if updates.isEmpty, let releases = model.releases, releases.health == nil { Blank("sparkles", "Self-updates are off", "Thea cannot change her own code. To allow it, set THEA_RELEASES_ENABLED=true on her server.") }
        else if updates.isEmpty { Blank("sparkles", "No updates yet", "Ask Thea to change something about herself. She builds it, tests it, and it shows up here.") }
        else { Block { ForEach(updates) { UpdateRow(item: $0, model: model) } } }
    }
}
private struct UpdateRow: View {
    let item: Release
    @ObservedObject var model: AppModel
    @State private var open = false
    private var color: Color { item.state == "live" ? .green : ["failed", "rolled_back"].contains(item.state) ? .orange : pale }
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Button { open.toggle() } label: {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) { Text(item.goal).fontWeight(.medium).lineLimit(open ? nil : 2).multilineTextAlignment(.leading); Text(checks).font(.system(size: 12)).foregroundStyle(.secondary) }
                    Spacer(minLength: 0); StatusPill(text: words, color: color)
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).rotationEffect(.degrees(open ? 90 : 0)).padding(.top, 5)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHint(open ? "Hide details" : "Show details")
            if let text = item.error { Caution(text) }
            if item.state == "ready" { Button("Release update") { model.act("/api/releases/\(item.id)/approve", ["commit": item.commit ?? ""]) }.buttonStyle(.borderedProminent).disabled(model.releases?.health?.supervised != true) }
            if open {
                if let by = item.approvedBy { Hint("Decision by \(by). \(item.reason ?? "")") }
                if let commit = item.commit { Hint("Version \(commit.prefix(8))") }
                if let diff = item.diff { ScrollView(.horizontal) { Text(diff).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).padding(10) }.background(well, in: RoundedRectangle(cornerRadius: 8)) }
            }
        }
    }
    private var words: String { let text = item.state.replacingOccurrences(of: "_", with: " "); return text.prefix(1).uppercased() + text.dropFirst() }
    private var checks: String { item.trial?.passed == true ? "Checked and tried out" : item.tests?.passed == true ? "Checks passed, not tried out yet" : "Not checked yet" }
}
#endif

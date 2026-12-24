#if os(macOS)
import SwiftUI

/// Everything about Thea's own machine, in one place.
struct ServerPage: View {
    @ObservedObject var model: AppModel
    var body: some View { ConnectionCard(model: model, tailnet: model.tailnet); ServerConfigCards(model: model); BackupCard(model: model) }
}

/// Where she is. Tailscale finds her; an address can always be typed instead.
struct ConnectionCard: View {
    @ObservedObject var model: AppModel
    @ObservedObject var tailnet: Tailnet
    @Environment(\.openURL) private var openURL
    @State private var opened: String?
    @State private var address = ""
    @State private var problem: String?
    @State private var checking = false
    private var changed: Bool { !address.trimmingCharacters(in: .whitespaces).isEmpty && address != model.server.absoluteString }
    var body: some View {
        Block("Connection") {
            Row("Tailscale", tailnet.wanted ? tailnet.explain(searching: model.searching) : "Reach Thea from anywhere. Sign in and she is found for you. This Mac does not need Tailscale itself.") {
                if !tailnet.wanted { Button("Sign in") { opened = nil; model.signInToTailscale() } }
                else { if let url = tailnet.status.url.flatMap(URL.init) { Button("Open sign-in page") { openURL(url) } }; Button(tailnet.running ? "Sign out" : "Cancel") { Task { await tailnet.signOut() } } }
            }
            if tailnet.running, tailnet.status.servers?.isEmpty != false { Caution("No Thea server is on this network yet.") }
            Row("Address", changed ? "Connecting to another server ends any call." : nil) {
                TextField("127.0.0.1:4310", text: $address).textFieldStyle(.roundedBorder).frame(width: 300).onSubmit(save).accessibilityLabel("Server address")
                if changed || checking { Button(checking ? "Checking…" : "Connect", action: save).buttonStyle(.borderedProminent).disabled(checking) }
            }
            if let problem { Caution(problem) }
        } accessory: { StatusPill(text: model.online ? "Connected" : "Trying to connect", color: model.online ? .green : .orange) }
        .onAppear { address = model.server.absoluteString }.onChange(of: model.server) { address = model.server.absoluteString }
        .onChange(of: tailnet.status.url) { if let url = tailnet.status.url, url != opened, let page = URL(string: url) { opened = url; openURL(page) } }
    }
    private func save() {
        guard !checking else { return }
        checking = true; problem = nil
        Task { do { try await model.use(server: try Server.parse(address)); address = model.server.absoluteString } catch { problem = error.localizedDescription }; checking = false }
    }
}

struct BackupCard: View {
    @ObservedObject var model: AppModel
    @State private var account = ""
    @State private var working: String?
    @State private var problem: String?
    @State private var key: String?
    @State private var replacing = false
    private var backup: BackupStatus? { model.backup }
    var body: some View {
        Block("Backups", "Every night, her memories, conversations, reminders and settings are encrypted and sent to Azure storage. Only your recovery key can open them.") {
            if let backup, backup.ready {
                SwitchRow("Back up every night", backup.last.map { "Last " + Date(timeIntervalSince1970: $0 / 1000).formatted(.relative(presentation: .named)) }, Binding(get: { backup.enabled }, set: { on in run("Saving…") { await model.save(["enabled": on], to: "/api/backup") } }))
                Row("Stored in", backup.account) { Button("Back up now") { run("Backing up…") { await model.save([:], to: "/api/backup/now") } }.disabled(!backup.enabled || working != nil); if !replacing { Button("Change…") { account = backup.account; replacing = true }.disabled(working != nil) } }
                if let error = backup.error { Caution(error) }
            }
            if backup?.ready == false || replacing {
                Row("Azure storage account", replacing ? "This makes a new recovery key. Keep the old one for as long as you want to open older backups." : "It needs a private container called “backups”. Setting up makes your key, a first backup and a test restore.") {
                    TextField("Account name", text: $account).textFieldStyle(.roundedBorder).frame(width: 180).onSubmit(setUp).accessibilityLabel("Azure storage account name")
                    Button("Set up", action: setUp).disabled(working != nil || account.trimmingCharacters(in: .whitespaces).isEmpty); if replacing { Button("Cancel") { replacing = false; problem = nil } }
                }
            }
            if let working { HStack(spacing: 8) { ProgressView().controlSize(.small); Hint(working) } }
            if let problem { Caution(problem) }
        } accessory: { if let backup { StatusPill(text: Self.words[backup.state] ?? backup.state, color: backup.state == "ok" ? .green : backup.state == "failing" ? .orange : .gray) } }
        .onAppear(perform: fill).onChange(of: backup) { fill() }
        .sheet(isPresented: Binding(get: { key != nil }, set: { if !$0 { key = nil } })) { if let key { RecoveryKey(key: key) { self.key = nil } } }
    }
    private static let words = ["off": "Off", "waiting": "First one tonight", "ok": "Working", "failing": "Not working"]
    private func run(_ words: String, _ work: @escaping () async -> Bool) { working = words; problem = nil; Task { if await !work() { problem = model.actionError; model.clearError() }; working = nil } }
    private func fill() { if account.isEmpty { account = backup?.account ?? "" } }
    private func setUp() {
        guard working == nil else { return }
        working = "Making a backup and testing that it restores…"; problem = nil
        Task { do { key = try await model.setUpBackups(account); replacing = false } catch { problem = error.localizedDescription }; working = nil }
    }
}
/// Shown once. Closing needs a deliberate yes, because nobody can bring it back.
private struct RecoveryKey: View {
    let key: String, done: () -> Void
    @State private var saved = false
    @State private var copied = false
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Save your recovery key", systemImage: "key.fill").font(.system(size: 17, weight: .semibold))
            Text("Backups work, and a test restore succeeded. This key is the only way to open them. Put it in your password manager now: it is not kept anywhere, and it cannot be shown again.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text(key).font(.system(size: 12, design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).padding(12).frame(maxWidth: .infinity, alignment: .leading).background(well, in: RoundedRectangle(cornerRadius: 8))
            Button(copied ? "Copied" : "Copy key") {
                // Marked private so clipboard managers do not keep it.
                NSPasteboard.general.clearContents(); NSPasteboard.general.setString(key, forType: .string); NSPasteboard.general.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")); copied = true
            }
            HStack { Toggle("I have saved it", isOn: $saved); Spacer(); Button("Done", action: done).buttonStyle(.borderedProminent).disabled(!saved) }
        }.font(.system(size: 13)).padding(24).frame(width: 460).tint(accent).interactiveDismissDisabled()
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
            else if model.online { Hint("Loading Thea's own settings…") }
        }
        .onAppear { if draft == nil { draft = model.config?.values } }
        .task(id: model.online) { await model.loadConfig(); if draft == nil { draft = model.config?.values } }
        .onChange(of: model.server) { draft = nil; notes = [:] }
        .onChange(of: model.config) { before, now in if draft == nil || draft == before?.values { draft = now?.values } }
    }
    @ViewBuilder private func cards(_ config: ServerConfig, _ draft: Binding<ServerConfig.Values>) -> some View {
        let now = config.values, d = draft.wrappedValue
        card("Voice", "How she talks, through Microsoft Foundry. Changes are tested first and used from your next call.", key: "voice", changed: d.foundryEndpoint != now.foundryEndpoint || d.voiceModel != now.voiceModel || d.azureSignIn != now.azureSignIn || d.voiceIdleMinutes != now.voiceIdleMinutes,
             save: ["foundryEndpoint": d.foundryEndpoint, "voiceModel": d.voiceModel, "azureSignIn": d.azureSignIn, "voiceIdleMinutes": d.voiceIdleMinutes]) {
            Row("Foundry address") { TextField("https://my-resource.openai.azure.com", text: draft.foundryEndpoint).textFieldStyle(.roundedBorder).frame(width: 300) }
            Row("Voice model") { TextField("gpt-live-1.2", text: draft.voiceModel).textFieldStyle(.roundedBorder).frame(width: 300) }
            Row("Azure sign-in") { Picker("", selection: draft.azureSignIn) { ForEach(config.signIns, id: \.self) { Text(Self.signIns[$0] ?? $0).tag($0) } }.labelsHidden().frame(width: 220) }
            Row("Hang up after") { Stepper("\(d.voiceIdleMinutes) minute\(d.voiceIdleMinutes == 1 ? "" : "s") of silence", value: draft.voiceIdleMinutes, in: 1...30) }
        }
        card("Brain", "How she thinks and acts, with any AI account her server is signed in to. Changing it keeps the conversation.", key: "brain", changed: d.brainModel != now.brainModel || d.brainThinking != now.brainThinking, save: ["brainModel": d.brainModel, "brainThinking": d.brainThinking]) {
            Row("Model") { models(config, draft.brainModel) }
            Row("Thinking") { thinking(config, draft.brainThinking) }
            Hint(config.models.isEmpty ? "Her server is not signed in to any AI account. On it, run: thea configure login" : "To use another account, run thea configure login on her server.")
        }
        card("Workers", nil, key: "workers", changed: d.workersEnabled != now.workersEnabled || d.workerModel != now.workerModel || d.workerThinking != now.workerThinking || d.workerLimit != now.workerLimit || d.autonomyEnabled != now.autonomyEnabled || d.autonomyPerHour != now.autonomyPerHour,
             save: ["workersEnabled": d.workersEnabled, "workerModel": d.workerModel, "workerThinking": d.workerThinking, "workerLimit": d.workerLimit, "autonomyEnabled": d.autonomyEnabled, "autonomyPerHour": d.autonomyPerHour].filter { !($0.key == "workerModel" && d.workerModel.isEmpty) }) {
            SwitchRow("Use workers", "Helpers that do longer jobs in the background. Changes apply to new jobs.", draft.workersEnabled)
            Row("Model") { models(config, draft.workerModel) }
            Row("Thinking") { thinking(config, draft.workerThinking) }
            Row("At once") { Stepper("\(d.workerLimit)", value: draft.workerLimit, in: 1...4) }
            SwitchRow("Let her follow up by herself", "When a job finishes or gets stuck, she deals with it without waiting for you.", draft.autonomyEnabled)
            if d.autonomyEnabled { Row("At most") { Stepper("\(d.autonomyPerHour) times an hour", value: draft.autonomyPerHour, in: 10...1000, step: 10) } }
        }
    }
    private func card<Content: View>(_ title: String, _ detail: String?, key: String, changed: Bool, save: [String: Any], @ViewBuilder content: @escaping () -> Content) -> some View {
        Block(title, detail) {
            content()
            if let note = notes[key], !note.good { Caution(note.text) }
            if changed || saving == key { SaveBar(saving: saving == key, ready: saving == nil, undo: { draft = model.config?.values; notes[key] = nil }) { send(save, key) } }
        } accessory: { if let note = notes[key], note.good, !changed { StatusPill(text: note.text, color: .green) } }
    }
    /// Grouped by account. Keeps a model that is no longer offered visible, and allows typing if the list is unavailable.
    @ViewBuilder private func models(_ config: ServerConfig, _ value: Binding<String>) -> some View {
        let accounts = config.accounts ?? []
        if config.models.isEmpty { TextField("Model", text: value).textFieldStyle(.roundedBorder).frame(width: 300) }
        else {
            Picker("", selection: value) {
                if !config.models.contains(value.wrappedValue) { Text(value.wrappedValue.isEmpty ? "Choose…" : value.wrappedValue + " (unavailable)").tag(value.wrappedValue) }
                if accounts.isEmpty { ForEach(config.models, id: \.self) { Text($0).tag($0) } }
                else { ForEach(accounts) { account in Section(account.name) { ForEach(account.models) { Text(accounts.count > 1 ? "\($0.name) · \(account.name)" : $0.name).tag($0.id) } } } }
            }.labelsHidden().frame(width: 300)
        }
    }
    private func thinking(_ config: ServerConfig, _ value: Binding<String>) -> some View { Picker("", selection: value) { ForEach(config.thinking, id: \.self) { Text($0 == "xhigh" ? "Extra high" : $0.capitalized).tag($0) } }.labelsHidden().frame(width: 220) }
    private func send(_ body: [String: Any], _ key: String) {
        saving = key; notes[key] = nil
        Task { let problem = await model.configure(body); notes[key] = problem.map { ($0, false) } ?? ("Saved and working", true); saving = nil }
    }
}

#endif

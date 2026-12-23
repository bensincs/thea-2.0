#if os(macOS)
import SwiftUI

/// Everything about Thea's own machine, in one place.
struct ServerPage: View {
    @ObservedObject var model: AppModel
    var body: some View { TailscaleCard(model: model, tailnet: model.tailnet); AddressCard(model: model); ServerConfigCards(model: model); BackupCard(model: model) }
}

struct AddressCard: View {
    @ObservedObject var model: AppModel
    @State private var address = ""
    @State private var problem: String?
    @State private var checking = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { Text("Address").font(.system(size: 14, weight: .semibold)); Spacer(); StatusPill(text: model.online ? "Connected" : "Trying to connect", color: model.online ? .green : .orange) }
            HStack {
                TextField("127.0.0.1:4310", text: $address).textFieldStyle(.roundedBorder).onSubmit(save).accessibilityLabel("Server address")
                Button(checking ? "Checking…" : "Connect", action: save).disabled(checking || address.trimmingCharacters(in: .whitespaces).isEmpty || address == model.server.absoluteString)
            }
            if let problem { Text(problem).font(.system(size: 12)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            Text("Signing in to Tailscale fills this in for you. Connecting to another server ends any call.").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.font(.system(size: 13)).card().onAppear { address = model.server.absoluteString }.onChange(of: model.server) { address = model.server.absoluteString }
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
        VStack(alignment: .leading, spacing: 10) {
            HStack { Text("Backups").font(.system(size: 14, weight: .semibold)); Spacer(); if let backup { StatusPill(text: Self.words[backup.state] ?? backup.state, color: backup.state == "ok" ? .green : backup.state == "failing" ? .orange : .gray) } }
            Text("Every night, her memories, conversations, reminders and settings are encrypted on the server and sent to Azure storage. Only your recovery key can open them.").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let backup, backup.ready {
                SwitchRow("Back up every night", Binding(get: { backup.enabled }, set: { on in run("Saving…") { await model.save(["enabled": on], to: "/api/backup") } }))
                Text("Stored in \(backup.account)" + (backup.last.map { ", last " + Date(timeIntervalSince1970: $0 / 1000).formatted(.relative(presentation: .named)) } ?? "")).font(.system(size: 12)).foregroundStyle(.secondary)
                if let error = backup.error { Text(error).font(.system(size: 12)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
                HStack { Button("Back up now") { run("Backing up…") { await model.save([:], to: "/api/backup/now") } }.disabled(!backup.enabled); Button("Change storage or key…") { account = backup.account; replacing = true } }.disabled(working != nil)
            }
            if backup?.ready == false || replacing {
                HStack { TextField("Azure storage account name", text: $account).textFieldStyle(.roundedBorder).onSubmit(setUp); Button("Set up", action: setUp).disabled(working != nil || account.trimmingCharacters(in: .whitespaces).isEmpty); if replacing { Button("Cancel") { replacing = false; problem = nil } } }
                Text(replacing ? "This makes a new recovery key. Keep the old one for as long as you want to open older backups." : "It needs a private container called “backups”. Setting up makes your key, a first backup and a test restore.").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let working { HStack(spacing: 8) { ProgressView().controlSize(.small); Text(working).foregroundStyle(.secondary) } }
            if let problem { Text(problem).font(.system(size: 12)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
        }.font(.system(size: 13)).card()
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
            Text(key).font(.system(size: 12, design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).padding(12).frame(maxWidth: .infinity, alignment: .leading).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
            Button(copied ? "Copied" : "Copy key") {
                // Marked private so clipboard managers do not keep it.
                NSPasteboard.general.clearContents(); NSPasteboard.general.setString(key, forType: .string); NSPasteboard.general.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")); copied = true
            }
            HStack { Toggle("I have saved it", isOn: $saved); Spacer(); Button("Done", action: done).buttonStyle(.borderedProminent).disabled(!saved) }
        }.font(.system(size: 13)).padding(24).frame(width: 460).tint(accent).preferredColorScheme(.dark).interactiveDismissDisabled()
    }
}

struct TailscaleCard: View {
    @ObservedObject var model: AppModel
    @ObservedObject var tailnet: Tailnet
    @Environment(\.openURL) private var openURL
    @State private var opened: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 3) { Text("Built-in Tailscale").font(.system(size: 14, weight: .semibold)); Text(tailnet.wanted ? tailnet.explain(searching: model.searching) : "Reach Thea from anywhere. This Mac does not need Tailscale itself.").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                Spacer()
                if !tailnet.wanted { Button("Sign in") { opened = nil; model.signInToTailscale() } }
                else { if let url = tailnet.status.url.flatMap(URL.init) { Button("Open sign-in page") { openURL(url) } }; Button(tailnet.running ? "Sign out" : "Cancel") { Task { await tailnet.signOut() } } }
            }
            if tailnet.running, tailnet.status.servers?.isEmpty != false { Text("No Thea server is on this network yet.").font(.caption).foregroundStyle(.orange) }
        }.font(.system(size: 13)).card()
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
            else if model.online { Text("Loading Thea's own settings…").font(.system(size: 12)).foregroundStyle(.secondary) }
        }
        .onAppear { if draft == nil { draft = model.config?.values } }
        .task(id: model.online) { await model.loadConfig(); if draft == nil { draft = model.config?.values } }
        .onChange(of: model.server) { draft = nil; notes = [:] }
        .onChange(of: model.config) { before, now in if draft == nil || draft == before?.values { draft = now?.values } }
    }
    @ViewBuilder private func cards(_ config: ServerConfig, _ draft: Binding<ServerConfig.Values>) -> some View {
        let now = config.values, d = draft.wrappedValue
        card("Voice", "The Microsoft Foundry resource she talks through. Changes are tested first and used from the next call.", key: "voice", changed: d.foundryEndpoint != now.foundryEndpoint || d.voiceModel != now.voiceModel || d.azureSignIn != now.azureSignIn || d.voiceIdleMinutes != now.voiceIdleMinutes,
             save: ["foundryEndpoint": d.foundryEndpoint, "voiceModel": d.voiceModel, "azureSignIn": d.azureSignIn, "voiceIdleMinutes": d.voiceIdleMinutes]) {
            FormRow("Foundry address") { TextField("https://my-resource.openai.azure.com", text: draft.foundryEndpoint).textFieldStyle(.roundedBorder) }
            FormRow("Voice model") { TextField("gpt-live-1.2", text: draft.voiceModel).textFieldStyle(.roundedBorder) }
            FormRow("Azure sign-in") { Picker("", selection: draft.azureSignIn) { ForEach(config.signIns, id: \.self) { Text(Self.signIns[$0] ?? $0).tag($0) } }.labelsHidden() }
            FormRow("Hang up after") { Stepper("\(d.voiceIdleMinutes) minute\(d.voiceIdleMinutes == 1 ? "" : "s") of silence", value: draft.voiceIdleMinutes, in: 1...30) }
        }
        card("Brain", "The model that thinks and acts for her, through GitHub Copilot. Changing it takes a few seconds and keeps the conversation.", key: "brain", changed: d.brainModel != now.brainModel || d.brainThinking != now.brainThinking, save: ["brainModel": d.brainModel, "brainThinking": d.brainThinking]) {
            FormRow("Model") { models(config, draft.brainModel) }
            FormRow("Thinking") { thinking(config, draft.brainThinking) }
        }
        card("Workers", "They do longer jobs in the background. Changes apply to new jobs.", key: "workers", changed: d.workersEnabled != now.workersEnabled || d.workerModel != now.workerModel || d.workerThinking != now.workerThinking || d.workerLimit != now.workerLimit || d.autonomyEnabled != now.autonomyEnabled || d.autonomyPerHour != now.autonomyPerHour,
             save: ["workersEnabled": d.workersEnabled, "workerModel": d.workerModel, "workerThinking": d.workerThinking, "workerLimit": d.workerLimit, "autonomyEnabled": d.autonomyEnabled, "autonomyPerHour": d.autonomyPerHour].filter { !($0.key == "workerModel" && d.workerModel.isEmpty) }) {
            SwitchRow("Use workers", draft.workersEnabled)
            FormRow("Model") { models(config, draft.workerModel) }
            FormRow("Thinking") { thinking(config, draft.workerThinking) }
            FormRow("At once") { Stepper("\(d.workerLimit)", value: draft.workerLimit, in: 1...4) }
            SwitchRow("Let her follow up on jobs by herself", draft.autonomyEnabled)
            if d.autonomyEnabled { FormRow("At most") { Stepper("\(d.autonomyPerHour) times an hour", value: draft.autonomyPerHour, in: 10...1000, step: 10) } }
        }
    }
    private func card<Content: View>(_ title: String, _ detail: String, key: String, changed: Bool, save: [String: Any], @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 14, weight: .semibold)); Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            content()
            HStack {
                if let note = notes[key], !changed || !note.good { Text(note.text).font(.caption).foregroundStyle(note.good ? .green : .orange).fixedSize(horizontal: false, vertical: true) }
                Spacer()
                if changed, saving == nil { Button("Undo") { draft = model.config?.values; notes[key] = nil } }
                Button(saving == key ? "Testing…" : "Save") { send(save, key) }.disabled(!changed || saving != nil)
            }
        }.font(.system(size: 13)).card()
    }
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

#endif

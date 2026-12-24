#if os(macOS)
import AppKit
import SwiftUI

/// The AI accounts her server is signed in to, and what else it could be.
public struct Accounts: Decodable, Equatable {
    public struct Signed: Decodable, Equatable, Identifiable { public let id, name: String; public let models: Int; public let removable: Bool }
    public struct Provider: Decodable, Equatable, Identifiable { public let id, name: String; public let ways: [String] }
    public let accounts: [Signed]; public let providers: [Provider]
}
/// One sign-in, a step at a time. The steps come from the provider, so this fits all of them.
public struct SignIn: Decodable, Equatable {
    public struct Link: Decodable, Equatable { public let url: String; public let code: String? }
    public struct Ask: Decodable, Equatable { public struct Option: Decodable, Equatable, Identifiable { public let id, label: String; public let about: String? }; public let id, kind, message: String; public let hint: String?; public let options: [Option]? }
    public let id, provider, name, state: String; public let message: String?; public let link: Link?; public let ask: Ask?
}
private struct SignInReply: Decodable { let signIn: SignIn? }

extension AppModel {
    public func loadAccounts() async { if online, let value: Accounts = try? await api.get("/api/accounts") { accounts = value } }
    func signInStep() async throws -> SignIn? { (try await api.get("/api/accounts/sign-in") as SignInReply).signIn }
    func startSignIn(_ provider: String, _ way: String) async throws { try await api.post("/api/accounts/sign-in", ["provider": provider, "way": way], timeout: 30) }
    func answerSignIn(_ ask: String, _ value: String) async throws { try await api.post("/api/accounts/answer", ["id": ask, "value": value]) }
    func cancelSignIn() { Task { _ = try? await api.post("/api/accounts/cancel", [:]) } }
    func signOut(_ provider: String) async -> String? { do { try await api.post("/api/accounts/remove", ["provider": provider], timeout: 60); await loadAccounts(); await loadConfig(); return nil } catch { return error.localizedDescription } }
}

struct AccountsCard: View {
    @ObservedObject var model: AppModel
    @State private var signing: Accounts.Provider?
    @State private var way = "account"
    @State private var leaving: Accounts.Signed?
    @State private var problem: String?
    private var list: Accounts? { model.accounts }
    var body: some View {
        Block("AI accounts", "What she thinks with. Keep as many as you like: each model below comes from one of them.") {
            if let list {
                ForEach(list.accounts) { account in
                    Row(account.name, account.models == 0 ? "Not working. Sign in again." : "\(account.models) model\(account.models == 1 ? "" : "s")" + (account.removable ? "" : ", from the server's own settings")) {
                        if account.models == 0, let provider = list.providers.first(where: { $0.id == account.id }) { Button("Sign in again") { begin(provider, provider.ways.first ?? "account") } }
                        if account.removable { Button("Sign out…") { problem = nil; leaving = account } }
                    }
                }
                Row(list.accounts.isEmpty ? "She has nothing to think with yet" : "Another account", "Sign in with a subscription you have, or use an API key.") {
                    Menu(list.accounts.isEmpty ? "Sign in" : "Add") {
                        Section("Sign in") { ForEach(list.providers.filter { $0.ways.contains("account") }) { provider in Button(provider.name) { begin(provider, "account") } } }
                        Menu("Use an API key") { ForEach(list.providers.filter { $0.ways.contains("key") }) { provider in Button(provider.name) { begin(provider, "key") } } }
                    }.fixedSize()
                }
                if let problem { Caution(problem) }
            } else { Hint("Loading…") }
        }
        .task(id: model.online) { await model.loadAccounts() }
        .sheet(item: $signing) { provider in SignInSheet(model: model, provider: provider, way: way) { signing = nil } }
        .confirmationDialog("Sign out of \(leaving?.name ?? "")?", isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } }), presenting: leaving) { account in
            Button("Sign out", role: .destructive) { Task { problem = await model.signOut(account.id) } }
        } message: { account in Text(list?.accounts.count == 1 ? "It is her only account, so she could not think or act until you sign in to another." : "Her server forgets this sign-in. Anything else using Pi on that machine loses it too.") }
    }
    private func begin(_ provider: Accounts.Provider, _ by: String) { problem = nil; way = by; signing = provider }
}

public struct SignInSheet: View {
    @ObservedObject var model: AppModel
    let provider: Accounts.Provider, way: String, close: () -> Void
    public init(model: AppModel, provider: Accounts.Provider, way: String, close: @escaping () -> Void) { self.model = model; self.provider = provider; self.way = way; self.close = close }
    @State private var step: SignIn?
    @State private var typed = ""
    @State private var problem: String?
    @State private var copied = false
    @State private var sending = false
    @State private var attempt = 0
    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(step?.state == "done" ? "\(provider.name) is ready" : way == "key" ? "Use your \(provider.name) key" : "Sign in to \(provider.name)").font(.system(size: 17, weight: .semibold))
            content
            HStack {
                if step?.state != "done" { Button("Cancel") { model.cancelSignIn(); close() }.keyboardShortcut(.cancelAction) }
                Spacer()
                if step?.state == "done" { Button("Done") { close() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction) }
                else if step?.state == "failed" || (step == nil && problem != nil) { Button("Try again") { attempt += 1 }.buttonStyle(.borderedProminent) }
                else if let ask = step?.ask, ask.kind != "choice" { Button("Continue") { send(ask, typed) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(sending || (ask.kind != "text" && typed.trimmingCharacters(in: .whitespaces).isEmpty)) }
            }
        }
        .padding(22).frame(width: 440)
        .task(id: attempt) { await follow() }
    }
    @ViewBuilder private var content: some View {
        if let step {
            if step.state == "done" { Label(step.message ?? "Her models from this account are in the menus below.", systemImage: "checkmark.circle.fill").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            else if step.state == "failed" { Caution(step.message ?? "That did not work.") }
            else {
                if let link = step.link, let url = URL(string: link.url) {
                    if let code = link.code {
                        Text("Open the page, then enter this code:").foregroundStyle(.secondary)
                        HStack { Text(code).font(.system(size: 24, weight: .semibold, design: .monospaced)).textSelection(.enabled); Button(copied ? "Copied" : "Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(code, forType: .string); copied = true } }
                    } else { Text("Sign in on the page that opens in your browser.").foregroundStyle(.secondary) }
                    Button { NSWorkspace.shared.open(url) } label: { Label("Open the page", systemImage: "arrow.up.right.square") }
                }
                if let ask = step.ask { question(ask, linked: step.link != nil) }
                else { HStack(spacing: 8) { ProgressView().controlSize(.small); Text(step.message ?? (step.link == nil ? "Getting ready…" : "Waiting for you to finish there…")).foregroundStyle(.secondary) } }
            }
        } else if problem == nil { HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Getting ready…").foregroundStyle(.secondary) } }
        if let problem { Caution(problem) }
    }
    @ViewBuilder private func question(_ ask: SignIn.Ask, linked: Bool) -> some View {
        if ask.kind == "choice" {
            Text(ask.message).foregroundStyle(.secondary)
            ForEach(ask.options ?? []) { option in Button { send(ask, option.id) } label: { VStack(alignment: .leading, spacing: 2) { Text(option.label); if let about = option.about { Text(about).font(.system(size: 11)).foregroundStyle(.secondary) } }.frame(maxWidth: .infinity, alignment: .leading) }.disabled(sending) }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text(ask.kind == "code" ? "Afterwards, paste the code it shows. If the last page does not open, that is expected: copy its whole address and paste that." : ask.message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if ask.kind == "secret" { SecureField(ask.hint ?? "Key", text: $typed).textFieldStyle(.roundedBorder).onSubmit { send(ask, typed) } }
                else { TextField(ask.hint ?? (ask.kind == "code" ? "Code or address" : ""), text: $typed).textFieldStyle(.roundedBorder).onSubmit { send(ask, typed) } }
                if ask.kind == "secret" { Text("It is kept on her server only.").font(.system(size: 11)).foregroundStyle(.secondary) }
            }
        }
    }
    private func send(_ ask: SignIn.Ask, _ value: String) {
        guard !sending else { return }; sending = true; problem = nil
        Task { do { try await model.answerSignIn(ask.id, value); typed = ""; step = try await model.signInStep() } catch { problem = error.localizedDescription }; sending = false }
    }
    private func follow() async {
        step = nil; problem = nil; typed = ""; copied = false; var opened: String?
        do { try await model.startSignIn(provider.id, way) } catch { problem = error.localizedDescription; return }
        while !Task.isCancelled {
            if let next = try? await model.signInStep(), next.provider == provider.id {
                if step != next { step = next }
                // A page without a code has nothing to read first, so it opens by itself.
                if let link = next.link, link.code == nil, opened != link.url, let url = URL(string: link.url) { opened = link.url; NSWorkspace.shared.open(url) }
                if next.state == "done" { await model.loadAccounts(); await model.loadConfig(); return }; if next.state == "failed" { return }
            }
            try? await Task.sleep(for: .seconds(1))
        }
    }
}
#endif

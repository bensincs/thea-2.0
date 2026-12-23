import Foundation
import TheaNet

/// Thea's app as its own machine on a Tailscale network, so the Mac or phone does not have to be on it.
@MainActor public final class Tailnet: ObservableObject {
    public struct Status: Decodable, Equatable { public var state: String; public var url, address, account, message: String?; public var servers: [String]? }
    @Published public private(set) var status = Status(state: "stopped")
    /// Set as soon as someone signs in here, so later launches connect without asking.
    @Published public private(set) var wanted: Bool
    private let defaults: UserDefaults
    private var watching: Task<Void, Never>?
    private static let key = "tailscale"
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults; wanted = defaults.bool(forKey: Self.key) }
    public var running: Bool { status.state == "running" }

    nonisolated static func text(_ pointer: UnsafeMutablePointer<CChar>?) -> String { guard let pointer else { return "" }; defer { TheaNetFree(pointer) }; return String(cString: pointer) }
    nonisolated static func parse(_ text: String) -> Status { (try? JSONDecoder().decode(Status.self, from: Data(text.utf8))) ?? Status(state: "stopped") }
    private static var name: String {
        #if os(iOS)
        "thea-app-iphone"
        #else
        "thea-app-mac"
        #endif
    }
    private static func folder() throws -> URL {
        var folder = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("Thea/Tailscale", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // This machine's identity must not travel to another device in a backup.
        var values = URLResourceValues(); values.isExcludedFromBackup = true; try folder.setResourceValues(values)
        return folder
    }
    public func start() {
        guard watching == nil else { return }
        guard let folder = try? Self.folder() else { status = Status(state: "stopped", message: "Thea could not create her private folder."); return }
        wanted = true; defaults.set(true, forKey: Self.key); status = Status(state: "starting")
        let name = Self.name
        watching = Task { [weak self] in
            let began = await Task.detached { Self.parse(Self.text(folder.path.withCString { path in name.withCString { TheaNetStart(UnsafeMutablePointer(mutating: path), UnsafeMutablePointer(mutating: $0)) } })) }.value
            if began.state == "stopped" { self?.status = began; self?.watching = nil; return }
            while !Task.isCancelled {
                let now = await Task.detached { Self.parse(Self.text(TheaNetStatus())) }.value
                guard let self, !Task.isCancelled else { return }
                if now != self.status { self.status = now }
                try? await Task.sleep(for: .milliseconds(self.running ? 5000 : 700))
            }
        }
    }
    public func resume() { if wanted { start() } }
    /// Phones change networks while asleep.
    public func wake() { if watching != nil { Task.detached { TheaNetWake() } } }
    public func signOut() async {
        watching?.cancel(); watching = nil; wanted = false; defaults.set(false, forKey: Self.key)
        await Task.detached { TheaNetSignOut() }.value
        if let folder = try? Self.folder() { try? FileManager.default.removeItem(at: folder) }
        status = Status(state: "stopped")
    }

    /// What to tell someone, in plain words.
    public func explain(searching: Bool) -> String {
        switch status.state {
        case "running": return searching ? "Signed in. Looking for Thea…" : "Signed in" + (status.account.map { " as " + $0 } ?? "") + "."
        case "signin": return status.url == nil ? "Getting your sign-in page…" : "Finish signing in to continue."
        case "approval": return "Ask your Tailscale admin to approve this app."
        case "starting": return "Connecting…"
        default: return status.message ?? "Not signed in."
        }
    }

    // MARK: Requests

    private struct Opened: Decodable { let status: Int?; let headers: [String: String]?; let error: String? }
    /// Reading blocks, so it happens on its own threads, never on Swift's shared ones.
    private nonisolated static let work = DispatchQueue(label: "thea.tailnet", attributes: .concurrent)
    /// The body arrives piece by piece. Dropping the stream ends the request.
    nonisolated static func open(_ request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<Data, Error>) {
        let headers = String(decoding: try JSONEncoder().encode(request.allHTTPHeaderFields ?? [:]), as: UTF8.self), body = request.httpBody ?? Data(), url = request.url!
        let (id, opened): (Int32, Opened) = try await withCheckedThrowingContinuation { done in
            work.async {
                var info: UnsafeMutablePointer<CChar>?
                let method = strdup(request.httpMethod ?? "GET"), address = strdup(url.absoluteString), fields = strdup(headers); defer { free(method); free(address); free(fields) }
                let id = body.withUnsafeBytes { TheaNetOpen(method, address, fields, UnsafeMutableRawPointer(mutating: $0.baseAddress), Int32($0.count), Int32(request.timeoutInterval * 1000), &info) }
                do { done.resume(returning: (id, try JSONDecoder().decode(Opened.self, from: Data(text(info).utf8)))) } catch { if id >= 0 { TheaNetClose(id) }; done.resume(throwing: error) }
            }
        }
        guard id >= 0, let code = opened.status, let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: opened.headers) else { throw FeedError(opened.error ?? "Thea's server did not answer.") }
        return (response, AsyncThrowingStream { stream in
            stream.onTermination = { _ in TheaNetClose(id) }
            work.async {
                var buffer = [UInt8](repeating: 0, count: 32_768)
                while true {
                    let count = buffer.withUnsafeMutableBytes { TheaNetRead(id, $0.baseAddress, Int32($0.count)) }
                    if count > 0 { stream.yield(Data(buffer[0..<Int(count)])) } else { if count == 0 { stream.finish() } else { stream.finish(throwing: FeedError("The connection to Thea was lost.")) }; return }
                }
            }
        })
    }
}
/// Splits a byte stream into lines.
struct Lines {
    private var rest = Data()
    mutating func add(_ data: Data) -> [String] {
        rest.append(data); var out: [String] = []
        while let end = rest.firstIndex(of: 10) { out.append(String(decoding: rest[rest.startIndex..<end], as: UTF8.self).trimmingCharacters(in: ["\r"])); rest = Data(rest[rest.index(after: end)...]) }
        return out
    }
}

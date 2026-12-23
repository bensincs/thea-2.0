import Foundation

public struct APIError: LocalizedError {
    public let status: Int
    public let message: String
    public let retryAfter: Int?
    public var errorDescription: String? { message }
}

/// Thea's single HTTP API, reached through the Rex port forward.
@MainActor public final class API {
    public nonisolated static let defaultBase = URL(string: "http://127.0.0.1:4310")!
    public private(set) var base: URL
    private let session: URLSession
    private let tailnet: Tailnet?
    private var cookie = ""
    private var csrf = ""

    public init(base: URL = API.defaultBase, tailnet: Tailnet? = nil) {
        self.base = base; self.tailnet = tailnet
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        // The server sends a heartbeat every 15 seconds, so a quiet stream is a dead one.
        config.timeoutIntervalForRequest = 45
        config.connectionProxyDictionary = [:]
        session = URLSession(configuration: config)
    }

    /// Points at another server and forgets this one's session.
    func point(to url: URL) { base = url; cookie = ""; csrf = "" }

    /// Tailscale addresses go through the app's own connection once it has one, and otherwise through the device's.
    private var embedded: Bool { tailnet?.running == true && base.host?.hasSuffix(".ts.net") == true }
    private func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        guard embedded else { return try await session.data(for: request) }
        let (response, body) = try await Tailnet.open(request); var data = Data()
        for try await part in body { data.append(part) }
        return (data, response)
    }

    private func request(_ path: String, method: String = "GET", timeout: TimeInterval = 45) -> URLRequest {
        var request = URLRequest(url: URL(string: path, relativeTo: base)!, timeoutInterval: timeout)
        request.httpMethod = method
        // Reminders follow the clock of whoever is holding this device.
        request.setValue(TimeZone.current.identifier, forHTTPHeaderField: "X-Thea-Timezone")
        if !cookie.isEmpty { request.setValue(cookie, forHTTPHeaderField: "Cookie") }
        return request
    }

    public func bootstrap() async throws -> Bootstrap {
        let (data, response) = try await send(request("/api/bootstrap", timeout: 8))
        try Self.check(data, response)
        if let header = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Set-Cookie") { cookie = String(header.prefix { $0 != ";" }) }
        let boot = try JSONDecoder().decode(Bootstrap.self, from: data)
        csrf = boot.csrf
        return boot
    }

    /// The reply exactly as sent, for saving to a file.
    public func data(_ path: String) async throws -> Data { let (data, response) = try await send(request(path, timeout: 15)); try Self.check(data, response); return data }

    public func get<T: Decodable>(_ path: String, as type: T.Type = T.self) async throws -> T {
        let (data, response) = try await send(request(path, timeout: 8))
        try Self.check(data, response)
        return try JSONDecoder().decode(T.self, from: data)
    }

    @discardableResult
    public func post(_ path: String, _ body: [String: Any] = [:], timeout: TimeInterval = 45) async throws -> [String: Any] {
        var request = request(path, method: "POST", timeout: timeout)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(csrf, forHTTPHeaderField: "X-Thea-Csrf")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await send(request)
        try Self.check(data, response)
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    /// Runs until the stream ends. Each server event is one JSON `data:` line.
    public func events(after cursor: Int, receive: (ServerUpdate) -> Void) async throws {
        let request = request("/api/events?after=\(cursor)")
        if embedded {
            let (response, body) = try await Tailnet.open(request); var lines = Lines()
            guard response.statusCode == 200 else { throw APIError(status: 0, message: "Thea is unreachable.", retryAfter: nil) }
            for try await part in body { for line in lines.add(part) { if let update = Self.parse(line) { receive(update) } } }
            return
        }
        let (bytes, response) = try await session.bytes(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw APIError(status: 0, message: "Thea is unreachable.", retryAfter: nil) }
        for try await line in bytes.lines { if let update = Self.parse(line) { receive(update) } }
    }

    public nonisolated static func parse(_ line: String) -> ServerUpdate? {
        guard line.hasPrefix("data: ") else { return nil }
        return try? JSONDecoder().decode(ServerUpdate.self, from: Data(line.dropFirst(6).utf8))
    }

    private static func check(_ data: Data, _ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) else { return }
        let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        throw APIError(status: http.statusCode, message: body?["error"] as? String ?? "Thea is unreachable.", retryAfter: http.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init))
    }
}

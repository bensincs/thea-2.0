import Foundation

public enum Server {
    static let key = "server"
    public static func saved(_ defaults: UserDefaults = .standard) -> URL { defaults.string(forKey: key).flatMap { try? parse($0) } ?? API.defaultBase }

    public static func isSet(_ defaults: UserDefaults = .standard) -> Bool { defaults.string(forKey: key) != nil }

    /// Accepts what people type: "4310", "localhost:4310", "thea.example.com".
    public static func parse(_ text: String) throws -> URL {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.isEmpty, value.allSatisfy(\.isNumber) { value = "127.0.0.1:" + value }
        let typed = value.contains("://")
        guard var parts = URLComponents(string: typed ? value : "https://" + value), var host = parts.host?.lowercased(), !host.isEmpty, parts.user == nil, parts.password == nil else { throw FeedError("Enter an address such as 127.0.0.1:4310 or https://thea.example.com.") }
        // The server only answers to its exact loopback address.
        if host == "localhost" || host == "[::1]" || host == "::1" { host = "127.0.0.1" }
        let local = host == "127.0.0.1"
        if !typed { parts.scheme = local ? "http" : "https" }
        guard parts.scheme == "https" || (parts.scheme == "http" && local) else { throw FeedError("Use https:// unless the server runs on this device.") }
        parts.host = host; parts.path = ""; parts.query = nil; parts.fragment = nil
        guard let url = parts.url else { throw FeedError("That address is not valid.") }
        return url
    }

    /// The first machine on the network that really is a Thea server.
    @MainActor static func find(_ names: [String], tailnet: Tailnet) async -> URL? {
        // Her own name first, then anything similar.
        for name in names.sorted(by: { ($0.hasPrefix("thea.") ? 0 : 1, $0) < ($1.hasPrefix("thea.") ? 0 : 1, $1) }) { if let url = URL(string: "https://" + name), (try? await check(url, tailnet: tailnet)) != nil { return url } }
        return nil
    }

    /// Confirms a Thea server answers there before switching to it.
    @MainActor public static func check(_ url: URL, tailnet: Tailnet? = nil) async throws {
        do { _ = try await API(base: url, tailnet: tailnet).bootstrap() }
        catch let error as APIError where error.status == 403 { throw FeedError("Thea is there, but she expects a different address. A port forward must use the same port at both ends.") }
        catch is APIError, is DecodingError { throw FeedError("Something answered, but it is not a Thea server.") }
        catch { throw FeedError("No answer from \(url.absoluteString). \(error.localizedDescription)") }
    }
}

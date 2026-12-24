#if os(macOS)
import AppKit
import SwiftUI

/// Looks now and then for a newer download. It only says so: nothing is fetched or replaced by itself.
@MainActor public final class Newer: ObservableObject {
    public static let shared = Newer()
    @Published public private(set) var version: String?
    private var link: URL?, looking: Task<Void, Never>?
    /// Only the downloaded app knows where downloads are. One built from source is updated with Git.
    private static var releases: String? { Bundle.main.object(forInfoDictionaryKey: "TheaDownloads") as? String }
    public static var current: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }
    public func start() {
        guard looking == nil, let page = Self.releases, let url = URL(string: page.replacingOccurrences(of: "https://github.com/", with: "https://api.github.com/repos/") + "/latest") else { return }
        looking = Task { while !Task.isCancelled { await look(url); try? await Task.sleep(for: .seconds(12 * 3600)) } }
    }
    private struct Latest: Decodable { struct Asset: Decodable { let name: String; let browser_download_url: URL }; let tag_name: String; let assets: [Asset] }
    private func look(_ url: URL) async {
        guard let (data, _) = try? await URLSession.shared.data(from: url), let latest = try? JSONDecoder().decode(Latest.self, from: data), let file = latest.assets.first(where: { $0.name == "Thea.dmg" }) else { return }
        let found = String(latest.tag_name.drop { $0 == "v" }); if Self.isNewer(found, than: Self.current) { link = file.browser_download_url; version = found }
    }
    public nonisolated static func isNewer(_ a: String, than b: String) -> Bool { a.compare(b, options: .numeric) == .orderedDescending }
    func open() { if let link { NSWorkspace.shared.open(link) } }
}
struct NewerNotice: View {
    @ObservedObject private var newer = Newer.shared
    var body: some View {
        if let version = newer.version {
            Button { newer.open() } label: { VStack(alignment: .leading, spacing: 2) { Text("Thea \(version) is ready").font(.system(size: 12, weight: .semibold)); Text("Download, then drag it over this one").font(.system(size: 11)).foregroundStyle(.secondary) }.frame(maxWidth: .infinity, alignment: .leading).padding(10).background(accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle()) }.buttonStyle(.plain).padding(.top, 8)
        }
    }
}
#endif

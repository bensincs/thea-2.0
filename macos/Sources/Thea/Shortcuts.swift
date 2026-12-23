#if os(iOS)
import AppIntents
import TheaKit

/// One press of the Action Button, or "Hey Siri, talk to Thea".
struct TalkToThea: AppIntent {
    static let title: LocalizedStringResource = "Talk to Thea"
    static let description = IntentDescription("Opens Thea and starts a call.")
    // iOS only lets the app on screen start listening.
    static let openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult { TalkRequest.shared.asked = true; return .result() }
}
struct TheaShortcuts: AppShortcutsProvider {
    static let shortcutTileColor = ShortcutTileColor.purple
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: TalkToThea(), phrases: ["Talk to \(.applicationName)", "Call \(.applicationName)", "Start \(.applicationName)"], shortTitle: "Talk to Thea", systemImageName: "mic.fill")
    }
}
#endif

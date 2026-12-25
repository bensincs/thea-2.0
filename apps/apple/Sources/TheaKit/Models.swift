import Foundation

public enum VoiceState: String, Decodable { case off, connecting, listening, working, speaking, error }
public struct VoiceStatus: Decodable {
    public let state: VoiceState; public let session, message, device: String?; public let reconnect, muted, meeting: Bool?
    /// "iPhone", "Mac"…
    public var place: String { switch device { case "mac": "Mac"; case "iphone": "iPhone"; case "ipad": "iPad"; default: "another device" } }
}
public struct Turn: Decodable, Identifiable, Equatable {
    public let id, session, speaker, text: String; public let complete: Bool; public let time: Double?
    var date: Date? { time.map { Date(timeIntervalSince1970: $0 / 1000) } }
}
public struct Brain: Decodable { public let state, model: String; public let message: String? }
public struct Approval: Decodable, Identifiable { public let id, action, status: String }
public struct Autonomy: Decodable { public let enabled, paused: Bool; public let pending: Int; public let lastError, lastSummary: String?; public let throttled: Bool? }

public struct Job: Decodable, Identifiable {
    public struct Question: Decodable { public let id, text, kind: String; public let answer: String? }
    public struct Run: Decodable { public let attempt: Int; public let sessionName, branch, cwd: String? }
    public let id, title, repo, prompt, state, update: String
    public let cwd, result, error: String?
    public let updated: Int
    public let question: Question?
    public let run: Run?
    public let approvalRequired: Bool

    public enum Column: String, CaseIterable { case needsYou = "Needs you", running = "Running", ready = "Ready", done = "Done" }
    public var column: Column {
        switch state {
        case "ready": .ready
        case "starting", "running": .running
        case "done", "cancelled": .done
        default: .needsYou
        }
    }
    /// One line that says what matters: the question, the result or the latest step.
    public var outline: String {
        let text = openQuestion?.text ?? (state == "failed" ? error : nil) ?? (state == "done" ? result : nil) ?? update
        return text.split(whereSeparator: \.isNewline).lazy.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "#*-• \t")) }.first { !$0.isEmpty } ?? update
    }
    public var openQuestion: Question? { question?.answer == nil ? question : nil }
    public var canApprove: Bool { approvalRequired || openQuestion?.kind == "approval" }
    public var isFinished: Bool { state == "done" || state == "cancelled" }
}

public struct Release: Decodable, Identifiable {
    public struct Check: Decodable { public let passed: Bool }
    public let id, goal, state: String
    public let commit, diff, approvedBy, reason, error, outcome: String?
    public let tests, trial: Check?
}
public struct Releases: Decodable { public struct Health: Decodable { public let supervised: Bool? }; public let health: Health?; public let updates: [Release] }
public struct BackupStatus: Decodable, Equatable { public let enabled, ready: Bool; public let account, state: String; public let last: Double?; public let error: String? }
/// What can be changed on the server while she runs.
public struct ServerConfig: Decodable, Equatable {
    public struct Values: Decodable, Equatable {
        public var foundryEndpoint, voiceModel, azureSignIn: String; public var voiceIdleMinutes: Int
        public var brainModel, brainThinking: String
        public var workersEnabled: Bool; public var workerModel, workerThinking: String; public var workerLimit: Int
        public var autonomyEnabled: Bool; public var autonomyPerHour: Int
    }
    public struct Account: Decodable, Equatable, Identifiable { public struct Model: Decodable, Equatable, Identifiable { public let id, name: String }; public let id, name: String; public let models: [Model] }
    public let values: Values; public let models, thinking, signIns: [String]
    /// What the server is signed in to, in Pi. Model IDs are provider/model.
    public let accounts: [Account]?
}
public struct Reminder: Decodable, Identifiable, Equatable { public let id: Int; public let text, when: String; public let cron: String?; public let task: Bool? }
public struct Reminders: Decodable, Equatable { public let timezone: String?; public let reminders: [Reminder] }
public struct DueReminder: Decodable { public let id, text: String }
public struct Memory: Decodable, Identifiable, Equatable { public let id: Int; public let kind, text: String }
public struct Identity: Decodable, Equatable { public let name: String?; public let soul: String; public let custom: Bool?; public let memories: [Memory] }
public struct WhatsAppStatus: Decodable { public let enabled: Bool; public let state: String; public let message, qr, account: String?; public let uncertain: Int?; public let allow: [String]? }

public struct Snapshot: Decodable {
    public let style: Style?
    public let whiteboard: WhiteboardView?
    public let voice: VoiceStatus?
    public let turns: [Turn]
    public let brain: Brain?
    public let approvals: [Approval]?
    public let jobs: [Job]?
    public let autonomy: Autonomy?
}
public struct Bootstrap: Decodable { public let csrf: String; public let snapshot: Snapshot; public let cursor: Int; public let api: Int? }

public enum ServerUpdate: Decodable {
    case voice(VoiceStatus), turn(Turn), brain(Brain), approval(Approval), job(Job), autonomy(Autonomy), reminder(DueReminder), style(Style), whiteboard(WhiteboardView), other
    private enum Key: String, CodingKey { case type, data }
    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: Key.self)
        switch try box.decode(String.self, forKey: .type) {
        case "voice": self = .voice(try box.decode(VoiceStatus.self, forKey: .data))
        case "turn": self = .turn(try box.decode(Turn.self, forKey: .data))
        case "brain": self = .brain(try box.decode(Brain.self, forKey: .data))
        case "approval": self = .approval(try box.decode(Approval.self, forKey: .data))
        case "job": self = .job(try box.decode(Job.self, forKey: .data))
        case "autonomy": self = .autonomy(try box.decode(Autonomy.self, forKey: .data))
        case "reminder": self = .reminder(try box.decode(DueReminder.self, forKey: .data))
        case "style": self = .style(try box.decode(Style.self, forKey: .data))
        case "whiteboard": self = .whiteboard(try box.decode(WhiteboardView.self, forKey: .data))
        default: self = .other
        }
    }
}

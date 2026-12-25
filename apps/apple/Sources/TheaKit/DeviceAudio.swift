#if os(macOS)
import AppKit
import AVFoundation
import CoreAudio
import TheaAudio
import WebRTC

public struct AudioDevice: Identifiable, Equatable { public let id: String, name: String; let device: AudioDeviceID }

/// Reads device facts from Core Audio. Nothing here opens a device.
enum CoreAudioDevices {
    static func value<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, initial: T) -> T? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain), size = UInt32(MemoryLayout<T>.size), value = initial
        return withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0) } == noErr ? value : nil
    }
    static func text(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? { value(object, selector, initial: nil as Unmanaged<CFString>?)??.takeRetainedValue() as String? }
    static func has(_ device: AudioDeviceID, input: Bool) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: input ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain), size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr && size > 0
    }
    static func all(input: Bool) -> [AudioDevice] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            guard has(id, input: input), value(id, kAudioDevicePropertyIsHidden, initial: UInt32(0)) != 1, let uid = text(id, kAudioDevicePropertyDeviceUID), let name = text(id, kAudioObjectPropertyName) else { return nil }
            return AudioDevice(id: uid, name: name, device: id)
        }
    }
    static func defaultID(input: Bool) -> AudioDeviceID? { value(AudioObjectID(kAudioObjectSystemObject), input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice, initial: AudioDeviceID(0)) }
    static func find(_ uid: String) -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslateUIDToDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain), size = UInt32(MemoryLayout<AudioDeviceID>.size), found = AudioDeviceID(0), name = uid as CFString
        let status = withUnsafePointer(to: &name) { AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, UInt32(MemoryLayout<CFString>.size), $0, &size, &found) }
        return status == noErr && found != 0 ? found : nil
    }
    static func rate(_ device: AudioDeviceID) -> Double { value(device, kAudioDevicePropertyNominalSampleRate, initial: 0.0) ?? 0 }
    static func inUse(_ device: AudioDeviceID) -> Bool { value(device, kAudioDevicePropertyDeviceIsRunningSomewhere, initial: UInt32(0)) == 1 }
}

/// Which microphone Thea hears and which speaker she talks on, plus her virtual devices for other apps.
@MainActor public final class DeviceAudio: ObservableObject {
    nonisolated static let prefix = "app.theaagent."
    nonisolated static let virtualNames = ["Microsoft Teams Audio"]
    @Published public private(set) var installed = false
    /// The devices on this Mac are not the ones this app came with.
    @Published public private(set) var outdated = false
    @Published public private(set) var running = false
    @Published public private(set) var error: String?
    @Published public private(set) var microphones: [AudioDevice] = []
    @Published public private(set) var speakers: [AudioDevice] = []
    @Published public private(set) var microphoneLevel: Float = 0
    @Published public private(set) var meetingLevel: Float = 0
    @Published public private(set) var usedByApp = false
    /// Whether Thea Mic and Thea Speaker carry sound for other apps.
    @Published public private(set) var enabled: Bool { didSet { defaults.set(enabled, forKey: "teams.enabled"); update() } }
    /// Empty means "same as the Mac".
    @Published public var microphone: String { didSet { defaults.set(microphone, forKey: "teams.microphone"); update() } }
    @Published public var speaker: String { didSet { defaults.set(speaker, forKey: "teams.speaker"); update() } }
    @Published public var othersHearThea = true { didSet { router.othersHearThea = othersHearThea } }
    @Published public var theaHearsMeeting = true { didSet { router.theaHearsMeeting = theaHearsMeeting } }
    /// True while Thea is on a call, so she keeps working even when no meeting is open.
    var inCall: () -> Bool = { false }

    private struct Route: Equatable { let microphone, speaker, micFeed, speakerFeed: AudioDeviceID; let microphoneRate, speakerRate: Double }
    private let router = TheaRouter()
    private let defaults: UserDefaults
    private var route: Route?
    private var failed: Route?
    private var callRouted = false, enableWhenInstalled = false
    private var timer: Timer?
    private lazy var factory = router.makeFactory()

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        enabled = defaults.bool(forKey: "teams.enabled"); microphone = defaults.string(forKey: "teams.microphone") ?? ""; speaker = defaults.string(forKey: "teams.speaker") ?? ""
    }
    /// The factory for a new call, or nil to use the Mac's own microphone and speaker.
    func callFactory() -> RTCPeerConnectionFactory? {
        callRouted = Self.routesCall(virtual: enabled && installed, microphone: microphone, speaker: speaker)
        update()
        return callRouted ? factory : nil
    }
    /// With nothing chosen, WebRTC follows the Mac's own devices, including changes during a call.
    nonisolated static func routesCall(virtual: Bool, microphone: String, speaker: String) -> Bool { virtual || !microphone.isEmpty || !speaker.isEmpty }
    /// A change made during an ordinary call waits for the next one.
    public var waitsForNextCall: Bool { inCall() && !callRouted && Self.routesCall(virtual: enabled && installed, microphone: microphone, speaker: speaker) }

    /// Which side has been talking since the last call. Nil when the two sides cannot be told apart.
    func takeSound() -> (owner: Double, others: Double)? {
        let sound = (owner: router.takeMicrophoneSound(), others: router.takeMeetingSound())
        // Told by stream, not by voice. While she cannot hear the other app, everything she hears is the owner.
        return router.running ? (sound.owner, enabled && installed && theaHearsMeeting ? sound.others : 0) : nil
    }

    public func setVirtualDevices(_ on: Bool) {
        if on, !installed { enableWhenInstalled = true; install(); if error != nil { enableWhenInstalled = false } } else { enabled = on }
    }

    public func start() {
        guard timer == nil else { return }
        update()
        // Polling covers every case that matters here: unplugging, Bluetooth rate changes, and Teams opening a device.
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.update() } }
    }
    nonisolated static func choose(_ chosen: String, from devices: [AudioDevice], systemDefault: AudioDeviceID?) -> AudioDevice? {
        devices.first { $0.id == chosen } ?? devices.first { $0.device == systemDefault } ?? devices.first { $0.name.contains("MacBook") } ?? devices.first
    }
    /// Virtual devices are never offered as the real microphone or speaker: that would be a loop.
    nonisolated static func real(_ devices: [AudioDevice]) -> [AudioDevice] { devices.filter { !$0.id.hasPrefix(prefix) && !virtualNames.contains($0.name) } }

    public func update() {
        func set<T: Equatable>(_ path: ReferenceWritableKeyPath<DeviceAudio, T>, _ value: T) { if self[keyPath: path] != value { self[keyPath: path] = value } }
        let mic = CoreAudioDevices.find(Self.prefix + "mic"), output = CoreAudioDevices.find(Self.prefix + "speaker")
        set(\.installed, mic != nil && output != nil); set(\.outdated, installed && Self.outdated(Self.source(Self.destination), Bundle.main.resourcePath.flatMap { Self.source($0 + "/TheaAudio.driver") }))
        set(\.microphones, Self.real(CoreAudioDevices.all(input: true))); set(\.speakers, Self.real(CoreAudioDevices.all(input: false)))
        set(\.usedByApp, [mic, output].compactMap { $0 }.contains(where: CoreAudioDevices.inUse))
        if installed, enableWhenInstalled { enableWhenInstalled = false; enabled = true; return }
        let virtual = enabled && installed
        guard (virtual && usedByApp) || (inCall() && callRouted) else { if route != nil { router.stop(); route = nil }; failed = nil; set(\.running, false); set(\.microphoneLevel, 0); set(\.meetingLevel, 0); return }
        guard let microphone = Self.choose(microphone, from: microphones, systemDefault: CoreAudioDevices.defaultID(input: true)), let speaker = Self.choose(speaker, from: speakers, systemDefault: CoreAudioDevices.defaultID(input: false)) else { set(\.error, "No real microphone or speaker is available."); return }
        let micFeed = virtual ? CoreAudioDevices.find(Self.prefix + "mic.feed") ?? 0 : 0, speakerFeed = virtual ? CoreAudioDevices.find(Self.prefix + "speaker.feed") ?? 0 : 0
        let wanted = Route(microphone: microphone.device, speaker: speaker.device, micFeed: micFeed, speakerFeed: speakerFeed, microphoneRate: CoreAudioDevices.rate(microphone.device), speakerRate: CoreAudioDevices.rate(speaker.device))
        if wanted != route, wanted != failed {
            guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
                set(\.error, "Allow Thea to use the microphone in System Settings → Privacy & Security → Microphone.")
                if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined { Task { _ = await AVCaptureDevice.requestAccess(for: .audio) } }
                return
            }
            do { try router.start(withMicrophone: wanted.microphone, speaker: wanted.speaker, micFeed: micFeed, speakerFeed: speakerFeed); route = wanted; failed = nil; error = nil } catch { route = nil; failed = wanted; self.error = error.localizedDescription }
        }
        set(\.running, router.running)
        set(\.microphoneLevel, router.takeMicrophoneLevel()); set(\.meetingLevel, router.takeMeetingLevel())
    }

    // MARK: Driver

    private static let destination = "/Library/Audio/Plug-Ins/HAL/TheaAudio.driver"
    /// What a driver was built from. Every build is signed afresh, so the files themselves always differ.
    private static func source(_ path: String) -> String? { NSDictionary(contentsOfFile: path + "/Contents/Info.plist")?["TheaSource"] as? String }
    /// Drivers from 0.3.0 and before do not say, and were all built from this.
    nonisolated static func outdated(_ here: String?, _ bundled: String?) -> Bool { bundled != nil && (here ?? "00f482caed561a16") != bundled }
    public func install() {
        guard let source = Bundle.main.url(forResource: "TheaAudio", withExtension: "driver")?.path else { error = "This build does not include the audio devices."; return }
        administrator("/bin/rm -rf \(Self.destination) && /usr/bin/ditto \(Self.quote(source)) \(Self.destination) && /usr/sbin/chown -R root:wheel \(Self.destination) && /bin/chmod -R u=rwX,go=rX \(Self.destination) && /usr/bin/killall coreaudiod")
        guard error == nil else { enableWhenInstalled = false; return }
        // Core Audio skips a driver it dislikes without reporting anything, so look for the result.
        Task {
            for _ in 0..<16 where !installed { try? await Task.sleep(for: .milliseconds(500)); update() }
            if !installed, FileManager.default.fileExists(atPath: Self.destination) { error = "The audio devices were copied, but macOS did not load them. Restart the Mac and check again." }
        }
    }
    public func uninstall() { enabled = false; administrator("/bin/rm -rf \(Self.destination) && /usr/bin/killall coreaudiod") }
    nonisolated static func quote(_ path: String) -> String { "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    private func administrator(_ command: String) {
        router.stop(); route = nil
        let escaped = command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        var problem: NSDictionary?
        NSAppleScript(source: "do shell script \"\(escaped)\" with prompt \"Thea needs to change its audio devices. Sound will stop for a moment.\" with administrator privileges")?.executeAndReturnError(&problem)
        // -128 is the user pressing Cancel.
        error = problem.flatMap { ($0[NSAppleScript.errorNumber] as? Int) == -128 ? nil : ($0[NSAppleScript.errorMessage] as? String ?? "The audio devices could not be changed.") }
        update()
    }
}
#endif

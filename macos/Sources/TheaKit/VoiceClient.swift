import AVFoundation
import WebRTC
#if os(iOS)
import UIKit
#endif

public struct ShareStatus { public var source: ShareSource?; public var busy = false; public var track: RTCVideoTrack?; /** Shown to its owner as a mirror image. */ public var front = false; public var message: String? }

/// One WebRTC call to GPT Live. The server owns the session, delegation and transcripts.
@MainActor public final class VoiceClient {
    public var onState: (VoiceState, String?) -> Void = { _, _ in }
    public var onMute: (Bool) -> Void = { _ in }
    public var onShare: (ShareStatus) -> Void = { _ in }
    public var onCooldown: (Int) -> Void = { _ in }
    public var requestMicrophone: () async -> Bool = { await AVCaptureDevice.requestAccess(for: .audio) }
    #if os(macOS)
    public var makeFeed: (ShareSource) -> VideoFeed = { $0 == .camera ? CameraFeed() : ScreenFeed() }
    #else
    public var makeFeed: (ShareSource) -> VideoFeed = { _ in CameraFeed() }
    #endif

    private final class Attempt {
        let id = UUID().uuidString.lowercased()
        var pc: RTCPeerConnection?, audio: RTCAudioTrack?, video: RTCRtpTransceiver?, channel: RTCDataChannel?
        var events: PeerEvents?, heartbeat: Task<Void, Never>?
        var started = false, energy: Double?, meeting = false, drawing = false
    }
    private struct Shared { let source: ShareSource; let feed: VideoFeed; let track: RTCVideoTrack }

    private let api: API
    private let ownFactory: RTCPeerConnectionFactory
    private var factory: RTCPeerConnectionFactory
    /// Supplies different audio devices for the next call. It must not change during a call.
    var alternateFactory: () -> RTCPeerConnectionFactory? = { nil }
    private var attempt: Attempt?
    private var closing: Task<Void, Never>?
    private var rotating = false
    private var intent = 0
    private var shared: Shared?
    private var pendingFeed: VideoFeed?
    private var shareIntent = 0
    public private(set) var muted = false
    /// Quiet unless named, and only the owner's side may ask for actions. The server enforces it.
    public private(set) var meeting = false
    /// Whether she may draw in the webcam picture. The server allows it only in meeting mode.
    public private(set) var drawing = false
    /// Reports which side was talking, in milliseconds since the last call.
    var sound: () -> (owner: Double, others: Double)? = { nil }
    public var session: String? { attempt?.id }
    /// Calls made here, so late news about one is never taken for a call on another device.
    private(set) var own: [String] = []
    private static var device: String {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        #else
        "mac"
        #endif
    }
    public var connected: Bool { attempt?.pc?.connectionState == .connected }
    public var started: Bool { attempt?.started == true }

    #if os(iOS)
    private static let microphoneOff = "Microphone access is off. Turn it on in Settings → Apps → Thea."
    /// Loud speaker unless headphones or a car are connected, with echo removed so she never hears herself.
    private static func prepareSpeaker() {
        let audio = RTCAudioSessionConfiguration.webRTC()
        audio.category = AVAudioSession.Category.playAndRecord.rawValue; audio.mode = AVAudioSession.Mode.voiceChat.rawValue
        audio.categoryOptions = [.defaultToSpeaker, .allowBluetoothHFP]
        RTCAudioSessionConfiguration.setWebRTC(audio)
    }
    #else
    private static let microphoneOff = "Microphone access is off. Allow Thea in System Settings → Privacy & Security → Microphone."
    private static func prepareSpeaker() {}
    #endif

    public init(api: API, factory: RTCPeerConnectionFactory? = nil) {
        self.api = api; Self.prepareSpeaker()
        ownFactory = factory ?? RTCPeerConnectionFactory(encoderFactory: RTCDefaultVideoEncoderFactory(), decoderFactory: RTCDefaultVideoDecoderFactory())
        self.factory = ownFactory
    }

    /// `moving` takes the call over from the device that has it. The server ends that one first.
    public func connect(muted initialMuted: Bool = false, moving: Bool = false) async {
        guard attempt == nil, closing == nil else { return }
        let current = Attempt(); attempt = current; own = (own + [current.id]).suffix(8)
        onState(.connecting, nil)
        do {
            guard await requestMicrophone() else { throw FeedError(Self.microphoneOff) }
            guard attempt === current else { return }
            muted = initialMuted; onMute(muted)
            factory = alternateFactory() ?? ownFactory
            let config = RTCConfiguration(); config.sdpSemantics = .unifiedPlan
            let events = PeerEvents(); current.events = events
            guard let pc = factory.peerConnection(with: config, constraints: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil), delegate: events) else { throw FeedError("Could not start audio.") }
            current.pc = pc
            events.onState = { [weak self, weak current] state in guard let self, let current, self.attempt === current else { return }; self.changed(state) }
            events.onEvent = { [weak self, weak current] type in guard let self, let current, self.attempt === current else { return }; self.received(type, current) }
            let audio = factory.audioTrack(with: factory.audioSource(with: nil), trackId: "microphone")
            audio.isEnabled = !muted; current.audio = audio
            pc.add(audio, streamIds: ["thea"])
            // Negotiate video up front; nothing is captured until the owner shares it.
            let sendOnly = RTCRtpTransceiverInit(); sendOnly.direction = .sendOnly
            current.video = pc.addTransceiver(of: .video, init: sendOnly)
            current.channel = pc.dataChannel(forLabel: "oai-events", configuration: RTCDataChannelConfiguration())
            current.channel?.delegate = events
            let offer = try await pc.offer(for: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil))
            try await pc.setLocalDescription(offer)
            for _ in 0..<100 where pc.iceGatheringState != .complete && attempt === current { try await Task.sleep(for: .milliseconds(100)) }
            guard attempt === current else { return }
            guard let sdp = pc.localDescription?.sdp, sdp.contains("a=candidate") else { throw FeedError("No network connection is available for voice.") }
            current.meeting = meeting; current.drawing = drawing; _ = sound()
            let response = try await api.post("/api/live/session", ["id": current.id, "offer": sdp, "meeting": current.meeting, "drawing": current.drawing, "device": Self.device, "move": moving])
            guard attempt === current else { return }
            guard response["id"] as? String == current.id, let answer = response["answer"] as? String else { throw FeedError("Thea returned an invalid voice answer.") }
            try await pc.setRemoteDescription(RTCSessionDescription(type: .answer, sdp: answer))
            guard attempt === current else { return }
            current.heartbeat = Task { [weak self, weak current] in
                while !Task.isCancelled {
                    // Meetings need finer timing to tell who was speaking.
                    try? await Task.sleep(for: .milliseconds(self?.meeting == true ? 400 : 1000))
                    guard let self, let current, self.attempt === current else { return }
                    await self.beat(current)
                }
            }
        } catch {
            guard attempt === current else { return }
            if let error = error as? APIError, error.status == 429 { onCooldown(min(120, error.retryAfter ?? 65)) }
            await stop(error.localizedDescription)
        }
    }

    private func changed(_ state: RTCPeerConnectionState) {
        switch state {
        case .connected: onState(.listening, nil)
        case .failed, .closed, .disconnected: Task { await stop("The voice connection was lost.") }
        default: break
        }
    }
    private func received(_ type: String, _ current: Attempt) {
        if type == "session.closed" { Task { await stop() } }
        // A refreshed session resumes whatever was already being shared.
        if type == "session.started" { current.started = true; if shared != nil { syncShare(current) }; syncMeeting(current) }
    }

    public func setMeeting(_ on: Bool, drawing draws: Bool = false) { meeting = on; drawing = on && draws; if let attempt { syncMeeting(attempt) } }
    private func syncMeeting(_ current: Attempt) {
        guard current.started, current.meeting != meeting || current.drawing != drawing else { return }
        let wanted = meeting, draws = drawing; current.meeting = wanted; current.drawing = draws
        Task {
            do { try await api.post("/api/live/session/\(current.id)/meeting", ["on": wanted, "drawing": draws], timeout: 8) }
            // Never leave anyone believing a meeting is protected when it is not.
            catch { if attempt === current { await stop("Meeting mode could not be changed, so the call was ended.") } }
        }
    }
    private var lastBeat = Date()
    private func beat(_ current: Attempt) async {
        guard let pc = current.pc else { return }
        let stats = await pc.statistics().statistics.values
        func number(_ item: RTCStatistics?, _ key: String) -> Double { (item?.values[key] as? NSNumber)?.doubleValue ?? 0 }
        func isAudio(_ item: RTCStatistics) -> Bool { item.values["kind"] as? String == "audio" }
        let microphone = stats.first { $0.type == "media-source" && isAudio($0) }, incoming = stats.first { $0.type == "inbound-rtp" && isAudio($0) }
        let energy = number(incoming, "totalAudioEnergy")
        let output = number(incoming, "audioLevel") > 0.01 || current.energy.map { energy - $0 > 0.000001 } ?? false
        current.energy = energy
        guard attempt === current else { return }
        do {
            var body: [String: Any] = ["muted": muted, "inputActive": !muted && number(microphone, "audioLevel") > 0.02, "outputActive": output]
            let now = Date(), duration = min(10_000, now.timeIntervalSince(lastBeat) * 1000); lastBeat = now
            if let sound = sound() { body["sound"] = ["owner": min(sound.owner, 10_000), "others": min(sound.others, 10_000), "duration": duration] }
            let reply = try await api.post("/api/live/session/\(current.id)/heartbeat", body, timeout: 5)
            // Not awaited here: rotating cancels this heartbeat task.
            if attempt === current, reply["reconnect"] as? Bool == true { Task { await rotate() } }
        } catch { if attempt === current { await stop("Thea is unreachable. Your microphone is off.") } }
    }

    /// Replaces an expiring session without losing mute or sharing.
    public func rotate() async {
        guard !rotating, attempt != nil else { return }
        rotating = true; defer { rotating = false }
        intent += 1
        let generation = intent, wasMuted = muted
        await closeCurrent(nil)
        if intent == generation { await connect(muted: wasMuted) }
    }
    public func toggleMute() {
        guard let audio = attempt?.audio else { return }
        muted.toggle(); audio.isEnabled = !muted; onMute(muted)
    }
    /// Every real end of a call stops sharing; only an automatic refresh keeps it.
    public func stop(_ message: String? = nil) async {
        intent += 1; endShare(); onShare(ShareStatus())
        await closeCurrent(message)
    }
    private func closeCurrent(_ message: String?) async {
        if let closing { await closing.value; return }
        guard let old = attempt else { onState(message == nil ? .off : .error, message); return }
        attempt = nil
        old.heartbeat?.cancel(); old.channel?.delegate = nil; old.channel?.close(); old.pc?.close()
        onState(.connecting, "Disconnecting…")
        // The server's lease also expires if this request is lost.
        let task = Task { _ = try? await api.post("/api/live/session/\(old.id)/close", timeout: 8) }
        closing = task; await task.value; closing = nil
        muted = false; onMute(false); onState(message == nil ? .off : .error, message)
    }

    // MARK: Sharing — one video feed per call.

    public func toggleShare(_ source: ShareSource) async {
        if shared?.source == source { endShare(); onShare(ShareStatus()); if let attempt { syncShare(attempt) }; return }
        guard started else { onShare(ShareStatus(message: "Start talking first, then share.")); return }
        shareIntent += 1
        let generation = shareIntent, feed = makeFeed(source)
        pendingFeed?.stop(); pendingFeed = feed
        onShare(status(busy: true))
        let output = factory.videoSource(forScreenCast: source == .screen)
        do {
            try await feed.start(into: output) { [weak self, weak feed] in
                guard let self, let feed, self.shared?.feed === feed else { return }
                self.endShare(); self.onShare(ShareStatus(message: source == .screen ? "Screen sharing ended." : "The camera was disconnected."))
                if let attempt = self.attempt { self.syncShare(attempt) }
            }
            // The call may have ended while a permission prompt or the picker was open.
            guard generation == shareIntent else { feed.stop(); return }
            pendingFeed = nil; shared?.feed.stop()
            shared = Shared(source: source, feed: feed, track: factory.videoTrack(with: output, trackId: source.rawValue))
            if let attempt { syncShare(attempt) }
        } catch {
            feed.stop()
            guard generation == shareIntent else { return }
            pendingFeed = nil
            // Cancelling a switch keeps whatever was already being shared.
            onShare(status(message: error is CancellationError ? nil : error.localizedDescription))
        }
    }
    #if os(iOS)
    public func flipCamera() async {
        guard let feed = shared?.feed as? CameraFeed else { return }
        onShare(status(busy: true))
        do { try await feed.flip(); if shared?.feed === feed { onShare(status()) } }
        catch { guard shared?.feed === feed else { return }; endShare(); onShare(ShareStatus(message: "The camera stopped working. Try sharing it again.")); if let attempt { syncShare(attempt) } }
    }
    /// iOS cuts the camera off in the background, so tell Thea rather than leave her a frozen picture.
    public func leaveCamera() { guard shared != nil || pendingFeed != nil else { return }; endShare(); onShare(ShareStatus(message: "The camera stopped because you left Thea.")); if let attempt { syncShare(attempt) } }
    #endif
    private func status(busy: Bool = false, message: String? = nil) -> ShareStatus { ShareStatus(source: shared?.source, busy: busy, track: shared?.track, front: front, message: message) }
    private var front: Bool {
        #if os(iOS)
        (shared?.feed as? CameraFeed)?.front == true
        #else
        shared?.source == .camera
        #endif
    }
    private func endShare() {
        shareIntent += 1
        pendingFeed?.stop(); pendingFeed = nil
        shared?.feed.stop(); shared = nil
    }
    private func syncShare(_ current: Attempt) {
        // Without a started session, session.started attaches the video instead.
        guard current.started, attempt === current, let video = current.video else { return }
        if shared != nil {
            var direction = RTCRtpTransceiverDirection.inactive
            guard video.currentDirection(&direction), direction == .sendOnly else {
                endShare(); onShare(ShareStatus(message: "Video is unavailable on this connection. You can keep talking.")); return
            }
        }
        video.sender.track = shared?.track
        if let shared { onShare(status()); tell(current, "Your owner is now sharing their \(shared.source.rawValue). Use new frames to describe the current view. Don't announce this change.") }
        else { tell(current, "Your owner stopped sharing. Treat earlier images as history. If asked what is visible now, say you have no live view. Don't announce this change.") }
    }
    private func tell(_ current: Attempt, _ content: String) {
        guard current.channel?.readyState == .open, let data = try? JSONSerialization.data(withJSONObject: ["type": "session.instructions.append", "event_id": UUID().uuidString.lowercased(), "delegation_id": NSNull(), "content": content]) else { return }
        current.channel?.sendData(RTCDataBuffer(data: data, isBinary: false))
    }

    /// Loudness of Thea's voice since the last call, 0...1.
    private var heardEnergy = 0.0, heardSeconds = 0.0
    func speechLevel() async -> Float {
        guard connected, let pc = attempt?.pc else { heardEnergy = 0; heardSeconds = 0; return 0 }
        let incoming = await pc.statistics().statistics.values.first { $0.type == "inbound-rtp" && $0.values["kind"] as? String == "audio" }
        let energy = (incoming?.values["totalAudioEnergy"] as? NSNumber)?.doubleValue ?? 0, seconds = (incoming?.values["totalSamplesDuration"] as? NSNumber)?.doubleValue ?? 0
        defer { heardEnergy = energy; heardSeconds = seconds }
        guard seconds > heardSeconds, energy >= heardEnergy, heardSeconds > 0 else { return 0 }
        // Speech averages around 0.1 RMS; scale it to fill the range.
        return Float(min(1, ((energy - heardEnergy) / (seconds - heardSeconds)).squareRoot() * 5))
    }

    /// Read-only evidence for the live probe.
    public func mediaStats() async -> (videoBytes: Double, codec: String?, audioEnergy: Double) {
        guard let all = await attempt?.pc?.statistics().statistics else { return (0, nil, 0) }
        let video = all.values.first { $0.type == "outbound-rtp" && $0.values["kind"] as? String == "video" }, audio = all.values.first { $0.type == "inbound-rtp" && $0.values["kind"] as? String == "audio" }
        let codec = (video?.values["codecId"] as? String).flatMap { all[$0]?.values["mimeType"] as? String }
        return ((video?.values["bytesSent"] as? NSNumber)?.doubleValue ?? 0, codec, (audio?.values["totalAudioEnergy"] as? NSNumber)?.doubleValue ?? 0)
    }
}

/// WebRTC calls back on its own threads; everything else here is main-actor.
private final class PeerEvents: NSObject, RTCPeerConnectionDelegate, RTCDataChannelDelegate {
    @MainActor var onState: (RTCPeerConnectionState) -> Void = { _ in }
    @MainActor var onEvent: (String) -> Void = { _ in }
    func peerConnection(_ pc: RTCPeerConnection, didChange state: RTCPeerConnectionState) { Task { @MainActor in self.onState(state) } }
    func dataChannel(_ channel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
        guard let event = (try? JSONSerialization.jsonObject(with: buffer.data)) as? [String: Any], let type = event["type"] as? String, type.hasPrefix("session.") else { return }
        if type == "session.started" || type == "session.closed" { Task { @MainActor in self.onEvent(type) } }
    }
    func dataChannelDidChangeState(_ channel: RTCDataChannel) {}
    func peerConnection(_ pc: RTCPeerConnection, didChange state: RTCSignalingState) {}
    func peerConnection(_ pc: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ pc: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ pc: RTCPeerConnection) {}
    func peerConnection(_ pc: RTCPeerConnection, didChange state: RTCIceConnectionState) {}
    func peerConnection(_ pc: RTCPeerConnection, didChange state: RTCIceGatheringState) {}
    func peerConnection(_ pc: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {}
    func peerConnection(_ pc: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    func peerConnection(_ pc: RTCPeerConnection, didOpen channel: RTCDataChannel) {}
}

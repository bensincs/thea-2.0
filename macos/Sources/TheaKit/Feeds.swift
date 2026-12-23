import AVFoundation
#if os(macOS)
import ScreenCaptureKit
#endif
import WebRTC

public enum ShareSource: String, CaseIterable { case camera, screen }

public struct FeedError: LocalizedError { let message: String; public init(_ message: String) { self.message = message }; public var errorDescription: String? { message } }

/// Something that supplies video frames. Nothing is captured until `start`.
@MainActor public protocol VideoFeed: AnyObject {
    func start(into source: RTCVideoSource, ended: @escaping @MainActor () -> Void) async throws
    func stop()
}

@MainActor public final class CameraFeed: VideoFeed {
    private var capturer: RTCCameraVideoCapturer?
    private var observer: NSObjectProtocol?
    #if os(iOS)
    /// Starts with the back camera: on a phone people mostly show her what they are looking at.
    public private(set) var front = false
    private static let off = "Camera access is off. Turn it on in Settings → Apps → Thea."
    private func device() -> AVCaptureDevice? { AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: front ? .front : .back) ?? RTCCameraVideoCapturer.captureDevices().first }
    /// Changes camera without ending the share, or stays on this one if the other cannot start.
    public func flip() async throws {
        guard let capturer else { return }
        front.toggle()
        do { try await run(capturer) } catch { front.toggle(); try await run(capturer) }
    }
    #else
    private static let off = "Camera access is off. Allow Thea in System Settings → Privacy & Security → Camera."
    private func device() -> AVCaptureDevice? { AVCaptureDevice.systemPreferredCamera ?? RTCCameraVideoCapturer.captureDevices().first }
    #endif
    public init() {}
    public func start(into source: RTCVideoSource, ended: @escaping @MainActor () -> Void) async throws {
        guard await AVCaptureDevice.requestAccess(for: .video) else { throw FeedError(Self.off) }
        let capturer = RTCCameraVideoCapturer(delegate: source)
        self.capturer = capturer
        let device = try await run(capturer)
        observer = NotificationCenter.default.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: device, queue: .main) { _ in MainActor.assumeIsolated { ended() } }
    }
    @discardableResult private func run(_ capturer: RTCCameraVideoCapturer) async throws -> AVCaptureDevice {
        guard let device = device() else { throw FeedError("No camera was found.") }
        // Prefer the smallest format that is at least 720p; GPT Live downsizes anyway.
        let formats = RTCCameraVideoCapturer.supportedFormats(for: device).map { ($0, CMVideoFormatDescriptionGetDimensions($0.formatDescription)) }
        guard let format = (formats.filter { $0.1.height >= 720 }.min { $0.1.width * $0.1.height < $1.1.width * $1.1.height } ?? formats.max { $0.1.width < $1.1.width })?.0 else { throw FeedError("The camera has no usable video format.") }
        let rate = format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 30
        try await capturer.startCapture(with: device, format: format, fps: Int(min(15, rate)))
        return device
    }
    public func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil; capturer?.stopCapture(); capturer = nil
    }
}

#if os(macOS)
/// Uses the macOS content picker, so only what the user picks is ever captured.
@MainActor public final class ScreenFeed: NSObject, VideoFeed {
    private var stream: SCStream?
    private var pump: FramePump?
    private var picked: CheckedContinuation<SCContentFilter, Error>?
    private var ended: (@MainActor () -> Void)?
    private var stopped = false
    private var picker: SCContentSharingPicker { .shared }

    public func start(into source: RTCVideoSource, ended: @escaping @MainActor () -> Void) async throws {
        self.ended = ended
        var options = SCContentSharingPickerConfiguration()
        options.allowedPickerModes = [.singleWindow, .singleApplication, .singleDisplay]
        picker.defaultConfiguration = options
        picker.add(self); picker.isActive = true
        let filter = try await withCheckedThrowingContinuation { picked = $0; picker.present() }
        if stopped { throw CancellationError() }
        let pump = FramePump(source: source)
        let stream = SCStream(filter: filter, configuration: Self.configuration(filter), delegate: self)
        try stream.addStreamOutput(pump, type: .screen, sampleHandlerQueue: pump.queue)
        self.pump = pump; self.stream = stream
        try await stream.startCapture()
        pump.start()
    }
    public func stop() {
        stopped = true; ended = nil
        finish(.failure(CancellationError()))
        picker.remove(self); picker.isActive = false
        pump?.stop(); pump = nil
        let old = stream; stream = nil
        Task { try? await old?.stopCapture() }
    }
    private func finish(_ result: Result<SCContentFilter, Error>) { let waiting = picked; picked = nil; waiting?.resume(with: result) }
    static func configuration(_ filter: SCContentFilter) -> SCStreamConfiguration {
        let width = filter.contentRect.width * CGFloat(filter.pointPixelScale), height = filter.contentRect.height * CGFloat(filter.pointPixelScale)
        let scale = min(1, 1920 / max(width, height, 1)), config = SCStreamConfiguration()
        config.width = max(2, Int(width * scale) & ~1); config.height = max(2, Int(height * scale) & ~1)
        config.minimumFrameInterval = CMTime(value: 1, timescale: 5)
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        return config
    }
}
extension ScreenFeed: SCContentSharingPickerObserver, SCStreamDelegate {
    public nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) { Task { @MainActor in self.finish(.failure(CancellationError())) } }
    public nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        Task { @MainActor in
            // macOS lets people change what is shared from its own menu, mid-stream.
            if let current = self.stream { try? await current.updateContentFilter(filter); try? await current.updateConfiguration(Self.configuration(filter)) } else { self.finish(.success(filter)) }
        }
    }
    public nonisolated func contentSharingPickerStartDidFailWithError(_ error: Error) { Task { @MainActor in self.finish(.failure(error)) } }
    public nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) { Task { @MainActor in self.ended?() } }
}

/// ScreenCaptureKit only delivers frames when something changes. Repeat the latest
/// one so a still window is visible to a new or refreshed voice session.
public final class FramePump: NSObject, SCStreamOutput {
    public let queue = DispatchQueue(label: "thea.frames")
    private let source: RTCVideoSource
    private let capturer: RTCVideoCapturer
    private var latest: CVPixelBuffer?
    private var timer: DispatchSourceTimer?
    public init(source: RTCVideoSource) { self.source = source; capturer = RTCVideoCapturer(delegate: source) }
    public func start() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(500))
        timer.setEventHandler { [weak self] in self?.send() }
        timer.resume(); self.timer = timer
    }
    public func stop() { timer?.cancel(); timer = nil; queue.async { self.latest = nil } }
    public func show(_ buffer: CVPixelBuffer) { queue.async { self.latest = buffer; self.send() } }
    public func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let buffer = sample.imageBuffer else { return }
        latest = buffer; send()
    }
    private func send() {
        guard let latest else { return }
        source.capturer(capturer, didCapture: RTCVideoFrame(buffer: RTCCVPixelBuffer(pixelBuffer: latest), rotation: ._0, timeStampNs: Int64(DispatchTime.now().uptimeNanoseconds)))
    }
}
#endif

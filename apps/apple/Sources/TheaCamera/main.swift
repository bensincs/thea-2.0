// "Thea Camera": a camera extension that any app can choose as a webcam.
// Thea.app draws the picture and sends it to the hidden sink stream; this process only relays it.
import CoreGraphics
import CoreMediaIO
import Foundation
import ImageIO
import IOKit.audio
import os
import TheaFigure

enum Camera {
    static let device = UUID(uuidString: "7A0B6E0C-5D1F-4C55-9A2E-2C6E54414D01")!
    static let source = UUID(uuidString: "7A0B6E0C-5D1F-4C55-9A2E-2C6E54414D02")!
    static let sink = UUID(uuidString: "7A0B6E0C-5D1F-4C55-9A2E-2C6E54414D03")!
    /// How many apps are watching. Thea.app reads it so the webcam is on only when needed.
    static let viewers = CMIOExtensionProperty(rawValue: "4cc_view_glob_0000")
    static let app = "dev.bensinclair.thea"
    /// Apps signed by a team report "TEAMID.identifier". This extension's own service name starts with the same team.
    static func isThea(_ signingID: String?) -> Bool {
        let service = (Bundle.main.object(forInfoDictionaryKey: "CMIOExtension") as? [String: Any])?["CMIOExtensionMachServiceName"] as? String
        let team = service?.split(separator: ".").first.map(String.init) ?? ""
        // macOS 27 was seen reporting "unknown" even for the properly signed app, so an unnamed sender
        // has to be allowed. This is a courtesy check, not a security boundary.
        return signingID == nil || signingID == "unknown" || signingID == app || signingID == team + "." + app
    }
    static let width: Int32 = 1280, height: Int32 = 720, frame = CMTime(value: 1, timescale: 30)
    static let format: CMFormatDescription = {
        var made: CMFormatDescription?
        CMVideoFormatDescriptionCreate(allocator: nil, codecType: kCVPixelFormatType_32BGRA, width: width, height: height, extensions: nil, formatDescriptionOut: &made)
        return made!
    }()
    static var streamFormat: CMIOExtensionStreamFormat { CMIOExtensionStreamFormat(formatDescription: format, maxFrameDuration: frame, minFrameDuration: frame, validFrameDurations: nil) }
}

final class Device: NSObject, CMIOExtensionDeviceSource {
    private(set) var device: CMIOExtensionDevice!
    private var output: Output!, input: Input!
    private let queue = DispatchQueue(label: "thea.camera.relay", qos: .userInteractive)
    private var viewers = 0, lastRelayed = DispatchTime(uptimeNanoseconds: 0), timer: DispatchSourceTimer?
    private lazy var placeholder = Self.draw()

    override init() {
        super.init()
        device = CMIOExtensionDevice(localizedName: "Thea Camera", deviceID: Camera.device, legacyDeviceID: nil, source: self)
        output = Output(owner: self); input = Input(owner: self)
        do { try device.addStream(output.stream); try device.addStream(input.stream) } catch { fatalError("Thea Camera streams: \(error.localizedDescription)") }
    }
    var availableProperties: Set<CMIOExtensionProperty> { [.deviceTransportType, .deviceModel, Camera.viewers] }
    func deviceProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionDeviceProperties {
        let values = CMIOExtensionDeviceProperties(dictionary: [:])
        if properties.contains(.deviceTransportType) { values.transportType = Int(kIOAudioDeviceTransportTypeVirtual) }
        if properties.contains(.deviceModel) { values.model = "Thea Camera" }
        if properties.contains(Camera.viewers) { values.setPropertyState(CMIOExtensionPropertyState(value: "\(queue.sync { viewers })" as NSString), forProperty: Camera.viewers) }
        return values
    }
    func setDeviceProperties(_ properties: CMIOExtensionDeviceProperties) throws {}

    func watching(_ change: Int) {
        queue.async { [self] in
            viewers = max(0, viewers + change)
            device.notifyPropertiesChanged([Camera.viewers: CMIOExtensionPropertyState(value: "\(viewers)" as AnyObject)])
            if viewers > 0, timer == nil {
                let made = DispatchSource.makeTimerSource(queue: queue)
                made.schedule(deadline: .now(), repeating: 1.0 / 10)
                // Without Thea.app the camera still shows something, rather than looking broken.
                made.setEventHandler { [weak self] in self?.fillGap() }
                made.resume(); timer = made
            } else if viewers == 0 { timer?.cancel(); timer = nil }
        }
    }
    func relay(_ sample: CMSampleBuffer) {
        queue.async { [self] in
            lastRelayed = .now()
            guard viewers > 0 else { return }
            output.stream.send(sample, discontinuity: [], hostTimeInNanoseconds: UInt64(sample.presentationTimeStamp.seconds * 1e9))
        }
    }
    private func fillGap() {
        guard DispatchTime.now().uptimeNanoseconds - lastRelayed.uptimeNanoseconds > 500_000_000, let placeholder else { return }
        var timing = CMSampleTimingInfo(duration: Camera.frame, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid), sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: placeholder, formatDescription: Camera.format, sampleTiming: &timing, sampleBufferOut: &sample)
        if let sample { output.stream.send(sample, discontinuity: [], hostTimeInNanoseconds: UInt64(timing.presentationTimeStamp.seconds * 1e9)) }
    }
    /// Thea asleep on a dark background.
    private static func draw() -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, Int(Camera.width), Int(Camera.height), kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        guard let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, []); defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let space = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: Int(Camera.width), height: Int(Camera.height), bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.setFillColor(CGColor(red: 0.07, green: 0.07, blue: 0.11, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 1280, height: 720))
        context.translateBy(x: 0, y: 720); context.scaleBy(x: 1, y: -1)
        // Rendered in 3D when the app was built, because this sandboxed process may have no GPU.
        let area = CGRect(x: 440, y: 135, width: 400, height: 450)
        if let url = Bundle.main.url(forResource: "standby", withExtension: "png"), let source = CGImageSourceCreateWithURL(url as CFURL, nil), let picture = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            context.translateBy(x: area.minX, y: area.maxY); context.scaleBy(x: 1, y: -1); context.draw(picture, in: CGRect(origin: .zero, size: area.size))
        } else { Figure.draw(.still(.asleep), in: context, rect: area) }
        return buffer
    }
}

/// What Teams sees.
final class Output: NSObject, CMIOExtensionStreamSource {
    private(set) var stream: CMIOExtensionStream!
    private unowned let owner: Device
    init(owner: Device) { self.owner = owner; super.init(); stream = CMIOExtensionStream(localizedName: "Thea Camera", streamID: Camera.source, direction: .source, clockType: .hostTime, source: self) }
    var formats: [CMIOExtensionStreamFormat] { [Camera.streamFormat] }
    var availableProperties: Set<CMIOExtensionProperty> { [.streamActiveFormatIndex, .streamFrameDuration] }
    func streamProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionStreamProperties {
        let values = CMIOExtensionStreamProperties(dictionary: [:])
        if properties.contains(.streamActiveFormatIndex) { values.activeFormatIndex = 0 }
        if properties.contains(.streamFrameDuration) { values.frameDuration = Camera.frame }
        return values
    }
    func setStreamProperties(_ properties: CMIOExtensionStreamProperties) throws {}
    func authorizedToStartStream(for client: CMIOExtensionClient) -> Bool { true }
    func startStream() throws { owner.watching(1) }
    func stopStream() throws { owner.watching(-1) }
}

/// Where Thea.app sends finished frames.
final class Input: NSObject, CMIOExtensionStreamSource {
    private(set) var stream: CMIOExtensionStream!
    private unowned let owner: Device
    private var client: CMIOExtensionClient?, active = false
    init(owner: Device) { self.owner = owner; super.init(); stream = CMIOExtensionStream(localizedName: "Thea Camera Feed", streamID: Camera.sink, direction: .sink, clockType: .hostTime, source: self) }
    var formats: [CMIOExtensionStreamFormat] { [Camera.streamFormat] }
    var availableProperties: Set<CMIOExtensionProperty> { [.streamActiveFormatIndex, .streamFrameDuration, .streamSinkBufferQueueSize, .streamSinkBuffersRequiredForStartup] }
    func streamProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionStreamProperties {
        let values = CMIOExtensionStreamProperties(dictionary: [:])
        if properties.contains(.streamActiveFormatIndex) { values.activeFormatIndex = 0 }
        if properties.contains(.streamFrameDuration) { values.frameDuration = Camera.frame }
        if properties.contains(.streamSinkBufferQueueSize) { values.sinkBufferQueueSize = 4 }
        if properties.contains(.streamSinkBuffersRequiredForStartup) { values.sinkBuffersRequiredForStartup = 1 }
        return values
    }
    func setStreamProperties(_ properties: CMIOExtensionStreamProperties) throws {}
    func authorizedToStartStream(for client: CMIOExtensionClient) -> Bool {
        // One sender at a time, so nothing can cut in while Thea is on camera.
        let allowed = Camera.isThea(client.signingID) && (self.client == nil || self.client?.clientID == client.clientID)
        Logger(subsystem: "dev.bensinclair.thea.camera", category: "feed").notice("feed \(allowed ? "accepted" : "refused", privacy: .public) from \(client.signingID ?? "unsigned", privacy: .public)")
        if allowed { self.client = client }
        return allowed
    }
    func startStream() throws { active = true; next() }
    func stopStream() throws { active = false; client = nil }
    private func next() {
        guard active, let client else { return }
        stream.consumeSampleBuffer(from: client) { [weak self] sample, sequence, _, _, error in
            guard let self, self.active else { return }
            if let sample {
                self.owner.relay(sample)
                self.stream.notifyScheduledOutputChanged(CMIOExtensionScheduledOutput(sequenceNumber: sequence, hostTimeInNanoseconds: UInt64(CMClockGetTime(CMClockGetHostTimeClock()).seconds * 1e9)))
            }
            if error == nil { self.next() } else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self.next() } }
        }
    }
}

final class Provider: NSObject, CMIOExtensionProviderSource {
    private(set) var provider: CMIOExtensionProvider!
    private let device = Device()
    override init() { super.init(); provider = CMIOExtensionProvider(source: self, clientQueue: nil); do { try provider.addDevice(device.device) } catch { fatalError("Thea Camera: \(error.localizedDescription)") } }
    func connect(to client: CMIOExtensionClient) throws {}
    func disconnect(from client: CMIOExtensionClient) {}
    var availableProperties: Set<CMIOExtensionProperty> { [.providerManufacturer] }
    func providerProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionProviderProperties { let values = CMIOExtensionProviderProperties(dictionary: [:]); values.manufacturer = "Thea"; return values }
    func setProviderProperties(_ properties: CMIOExtensionProviderProperties) throws {}
}

let provider = Provider()
CMIOExtensionProvider.startService(provider: provider.provider)
CFRunLoopRun()

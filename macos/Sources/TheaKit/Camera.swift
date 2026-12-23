#if os(macOS)
@preconcurrency import AVFoundation
import CoreImage
import Combine
import CoreMediaIO
import SwiftUI
import SystemExtensions
import TheaFigure
import Vision

/// Puts Thea into a webcam picture, standing on the floor or flat in the corner.
public struct FigureComposer {
    public static let size = CGSize(width: 1280, height: 720)
    static let corner = CGRect(x: 1280 - 252, y: 12, width: 240, height: 270)
    public init() {}
    public func fit(_ webcam: CIImage?) -> CIImage {
        let frame = CGRect(origin: .zero, size: Self.size), blank = CIImage(color: CIColor(red: 0.07, green: 0.07, blue: 0.11)).cropped(to: frame)
        guard let webcam, webcam.extent.width > 0 else { return blank }
        let scale = max(frame.width / webcam.extent.width, frame.height / webcam.extent.height)
        return webcam.transformed(by: CGAffineTransform(translationX: -webcam.extent.midX, y: -webcam.extent.midY).concatenating(CGAffineTransform(scaleX: scale, y: scale)).concatenating(CGAffineTransform(translationX: frame.midX, y: frame.midY))).cropped(to: frame).composited(over: blank)
    }
    /// `people` is white where someone stands in front of her.
    public func image(webcam: CIImage?, pose: Pose, placement: Placement? = nil, light: RoomLight? = nil, people: CIImage? = nil, sign: WallSign? = nil) -> CIImage {
        let plain = fit(webcam), mask = people.map { Self.crisp($0, over: plain) }; var base = plain
        /// Puts the real people back on top of something added to the room.
        func behind(_ added: CIImage) -> CIImage { mask.map { plain.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: added, kCIInputMaskImageKey: $0]).cropped(to: plain.extent) } ?? added }
        if let sign { let hung = sign.layer(placement ?? Placement(), light: light).composited(over: plain); base = sign.spot.behindPeople ? behind(hung) : hung }
        if let placement, placement.inRoom, let light {
            let camera = RoomCamera(placement, size: Self.size)
            if let thea = FigureRenderer.shared?.image(pose, width: Int(camera.crop.width), height: Int(camera.crop.height), room: (camera, light)) {
                let placed = CIImage(cgImage: thea).transformed(by: CGAffineTransform(translationX: camera.crop.minX, y: Self.size.height - camera.crop.maxY)).composited(over: base)
                guard placement.behindPeople, let mask else { return placed }
                // `base` rather than the bare room, so a sign in front of people stays there.
                return (sign?.spot.behindPeople == false ? base : plain).applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: placed, kCIInputMaskImageKey: mask]).cropped(to: base.extent)
            }
        }
        guard let thea = Figure.image(pose, width: Int(Self.corner.width), height: Int(Self.corner.height)) else { return base }
        return CIImage(cgImage: thea).transformed(by: CGAffineTransform(translationX: Self.corner.minX, y: Self.corner.minY)).composited(over: base)
    }
    /// Snaps a coarse mask to edges in the real picture, tightened so no wall shows around a person.
    static func crisp(_ people: CIImage, over base: CIImage) -> CIImage {
        base.applyingFilter("CIEdgePreserveUpsampleFilter", parameters: ["inputSmallImage": people, "inputSpatialSigma": 3.2, "inputLumaSigma": 0.09])
            .applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 2.6, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 2.6, y: 0, z: 0, w: 0), "inputBVector": CIVector(x: 2.6, y: 0, z: 0, w: 0), "inputBiasVector": CIVector(x: -0.95, y: -0.95, z: -0.95, w: 0)]).applyingFilter("CIColorClamp").clampedToExtent().applyingGaussianBlur(sigma: 0.8).cropped(to: base.extent)
    }
    public func light(in webcam: CIImage?, placement: Placement, context: CIContext) -> RoomLight {
        let small = fit(webcam).applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: CGFloat(RoomLight.height) / Self.size.height, kCIInputAspectRatioKey: 1])
        var pixels = [UInt8](repeating: 0, count: RoomLight.width * RoomLight.height * 4)
        context.render(small, toBitmap: &pixels, rowBytes: RoomLight.width * 4, bounds: CGRect(x: 0, y: 0, width: RoomLight.width, height: RoomLight.height), format: .BGRA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return RoomLight(pixels: pixels, feet: placement)
    }
    /// Camera tilt and a clear bit of floor, worked out from the picture itself.
    public func fitted(_ start: Placement, webcam: CIImage, people: CIImage?, context: CIContext, sign: WallSign? = nil, keeping: Bool = false) -> (placement: Placement, foundAngle: Bool, wall: SIMD2<Double>?) {
        let w = RoomFinder.width, h = RoomFinder.height, small = CGRect(x: 0, y: 0, width: w, height: h)
        var pixels = [UInt8](repeating: 0, count: w * h * 4), mask: [UInt8]?
        context.render(fit(webcam).transformed(by: CGAffineTransform(scaleX: CGFloat(w) / Self.size.width, y: CGFloat(h) / Self.size.height)), toBitmap: &pixels, rowBytes: w * 4, bounds: small, format: .BGRA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        if let people { var one = [UInt8](repeating: 0, count: w * h); context.render(people.transformed(by: CGAffineTransform(scaleX: CGFloat(w) / people.extent.width, y: CGFloat(h) / people.extent.height)), toBitmap: &one, rowBytes: w, bounds: small, format: .R8, colorSpace: nil); mask = one }
        let finder = RoomFinder(pixels: pixels, people: mask), horizon = finder.horizon()
        var next = start; next.inRoom = true; next.lamp = nil; if let horizon { next.horizon = horizon }
        let stands = finder.place(next.valid); return (stands, horizon != nil, sign.flatMap { finder.wall(width: 0.235 * $0.size, aspect: Double($0.aspect), avoiding: keeping ? start : stands) })
    }
    /// Finds people in the picture, on this Mac only.
    public static func people(in buffer: CVPixelBuffer) -> CIImage? {
        // A new request each time: a reused one smooths over time, which trails behind fast movement.
        let request = VNGeneratePersonSegmentationRequest(); request.qualityLevel = .balanced; request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        try? VNImageRequestHandler(cvPixelBuffer: buffer).perform([request])
        return request.results?.first.map { CIImage(cvPixelBuffer: $0.pixelBuffer) }
    }
}

/// Webcam plus Thea, delivered to the "Thea Camera" virtual webcam and to the preview in Thea's window.
/// The real webcam is on only while one of those is in use.
@MainActor public final class TheaCamera: NSObject, ObservableObject {
    @Published public private(set) var picture: CGImage?
    @Published public private(set) var error: String?
    @Published public private(set) var cameras: [(id: String, name: String)] = []
    @Published public private(set) var installed = false
    @Published public private(set) var watched = false
    @Published public private(set) var installing = false
    @Published public var selected: String { didSet { defaults.set(selected, forKey: "camera.webcam"); if engine.running { engine.stop(); update() } } }
    /// Where she stands. Changed by dragging her in the preview.
    @Published public var placement: Placement { didSet { engine.placement = placement.valid; defaults.set(try? JSONEncoder().encode(placement.valid), forKey: "camera.placement"); if words != nil { drawCaption() }; if board != nil { drawBoard() } } }
    @Published public var previewing = false { didSet { update() } }
    /// Kept on this Mac, so it works at once and never appears on another Mac by surprise.
    @Published public var bannerOn: Bool { didSet { defaults.set(bannerOn, forKey: "camera.banner"); drawBanner() } }
    var banner = Banner() { didSet { if banner != oldValue { drawBanner() } } }
    /// Where the sign hangs in this room.
    @Published public var signSpot: SignSpot { didSet { defaults.set(try? JSONEncoder().encode(signSpot.valid), forKey: "camera.sign"); if var sign = engine.sign { sign.spot = signSpot.valid; engine.sign = sign } } }
    /// Moves whichever is under the pointer: the sign, or Thea.
    enum Held { case thea, sign }
    func grab(_ point: CGPoint) -> Held? { if let sign = engine.sign, sign.contains(point, placement) { return .sign }; return placement.inRoom ? .thea : nil }
    private func drawBanner() {
        let sign = bannerOn && banner.shape == .sign; engine.sign = sign ? WallSign(banner, spot: signSpot.valid) : nil
        engine.banner = bannerOn && !sign ? banner.image().map { CIImage(cgImage: $0) } : nil; drawCaption(); if board != nil { drawBoard() }
    }

    var board: Board? { didSet { if board != oldValue { ticking?.invalidate(); ticking = nil; drawBoard(); if board?.ends != nil { ticking = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.drawBoard() } } } } } }
    private var ticking: Timer?
    private func drawBoard() {
        engine.board = board.flatMap { BoardArt($0, placement: placement, look: Figure.look, clear: engine.banner?.extent.height ?? 0, foot: captionsOn && captionPlace == .bottom ? 140 : 0) }?.layer
        if board?.remaining() == 0 { ticking?.invalidate(); ticking = nil }
    }
    @Published public var captionsOn: Bool { didSet { defaults.set(captionsOn, forKey: "camera.captions"); captionsOn ? sample() : say(nil) } }
    @Published public var captionPlace: Caption.Place { didSet { defaults.set(captionPlace.rawValue, forKey: "camera.captionPlace"); sample() } }
    private var words: String?, fading: Task<Void, Never>?
    /// What Thea is saying right now. It clears a few seconds after her last word.
    func say(_ text: String?) {
        fading?.cancel(); let next = captionsOn ? text : nil; if next != words { words = next; drawCaption() }
        guard next != nil else { return }
        fading = Task { [weak self] in try? await Task.sleep(for: .seconds(3.5)); guard let self, !Task.isCancelled else { return }; self.words = nil; self.drawCaption() }
    }
    /// Shows where her words will be, when choosing it in the preview and she is not talking.
    private func sample() { if previewing, captionsOn, !watched { say("My words will appear here while I am talking.") } else { drawCaption() } }
    private func drawCaption() { engine.caption = words.flatMap { Caption($0, place: captionPlace, placement: placement, look: Figure.look, clear: engine.banner?.extent.height ?? 0) }?.layer }
    /// What Thea is doing, shown by her figure.
    var mood: Mood { get { engine.mood } set { engine.mood = newValue } }
    private let speech: SpeechLevel, defaults: UserDefaults, engine = CameraEngine()
    private var timer: Timer?, following: AnyCancellable?, removing = false

    /// Present only in builds signed with a developer team.
    public static var included: Bool { FileManager.default.fileExists(atPath: Bundle.main.bundlePath + "/Contents/Library/SystemExtensions/\(extensionID).systemextension") }
    private static var bundledVersion: String? { NSDictionary(contentsOfFile: Bundle.main.bundlePath + "/Contents/Library/SystemExtensions/\(extensionID).systemextension/Contents/Info.plist")?["CFBundleVersion"] as? String }
    nonisolated static let extensionID = "dev.bensinclair.thea.camera"

    public init(speech: SpeechLevel, defaults: UserDefaults = .standard) {
        self.speech = speech; self.defaults = defaults; selected = defaults.string(forKey: "camera.webcam") ?? ""; bannerOn = defaults.bool(forKey: "camera.banner"); captionsOn = defaults.bool(forKey: "camera.captions"); signSpot = defaults.data(forKey: "camera.sign").flatMap { try? JSONDecoder().decode(SignSpot.self, from: $0) } ?? SignSpot(); captionPlace = defaults.string(forKey: "camera.captionPlace").flatMap(Caption.Place.init) ?? .bubble
        placement = defaults.data(forKey: "camera.placement").flatMap { try? JSONDecoder().decode(Placement.self, from: $0) } ?? Placement()
        super.init()
        engine.placement = placement.valid; drawBanner()
        following = speech.$value.sink { [engine] in engine.level = $0 }
        engine.onPicture = { [weak self] picture in Task { @MainActor in if self?.previewing == true { self?.picture = picture } } }
    }
    public func start() {
        guard timer == nil else { return }
        // Without this, a camera installed while Thea is open stays invisible until she restarts.
        VirtualCamera.followChanges { [weak self] in self?.refresh(); self?.update() }
        refresh(); update()
        // The camera is part of the app, so keep an installed one in step with it.
        if installed, let bundled = Self.bundledVersion, defaults.string(forKey: "camera.version") != bundled { install() }
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.update() } }
    }
    public func refresh() {
        let found = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera], mediaType: .video, position: .unspecified).devices.filter { !VirtualCamera.isOurs($0.uniqueID) }.map { ($0.uniqueID, $0.localizedName) }
        if found.map(\.0) != cameras.map(\.id) { cameras = found }
    }
    private func update() {
        let camera = VirtualCamera.find(), viewers = camera?.viewers ?? 0
        if installed != (camera != nil) { installed = camera != nil }
        if watched != (viewers > 0) { watched = viewers > 0 }
        engine.publish(to: watched ? camera : nil); engine.preview = previewing
        guard watched || previewing else { if engine.running { engine.stop() }; if picture != nil { picture = nil }; return }
        guard !engine.running else { return }
        error = nil; engine.start()
        Task {
            guard await AVCaptureDevice.requestAccess(for: .video) else { error = "Camera access is off. Allow Thea in System Settings → Privacy & Security → Camera."; return }
            refresh()
            let preferred = AVCaptureDevice.systemPreferredCamera.flatMap { VirtualCamera.isOurs($0.uniqueID) ? nil : $0 }
            guard engine.running, let device = AVCaptureDevice(uniqueID: selected) ?? preferred ?? cameras.first.flatMap({ AVCaptureDevice(uniqueID: $0.id) }), let input = try? AVCaptureDeviceInput(device: device) else { error = "No webcam is available. Showing Thea only."; return }
            engine.use(input)
        }
    }
    @Published public private(set) var fitting = false
    @Published public private(set) var fitNote: String?
    public func fitToRoom() {
        guard !fitting else { return }
        fitting = true; fitNote = nil
        Task {
            if let found = await engine.fit(placement) { placement = found.placement; if let wall = found.wall { signSpot.x = wall.x; signSpot.y = wall.y }; fitNote = found.foundAngle ? "Fitted to this room. Drag her if you would like her somewhere else." : "Placed on clear floor, but there were too few upright lines to read the camera angle. Adjust it below." }
            else { fitNote = "Turn on the preview first." }
            fitting = false
        }
    }
    @Published public private(set) var signNote: String?
    /// Looks for plain wall for the sign, leaving Thea where she is.
    public func hangSign() {
        guard !fitting else { return }
        fitting = true; signNote = nil
        Task {
            if let found = await engine.fit(placement, keeping: true) { if let wall = found.wall { signSpot.x = wall.x; signSpot.y = wall.y; if found.foundAngle { placement.horizon = found.placement.horizon }; signNote = "Hung on the clearest wall." } else { signNote = "There is no clear wall big enough. Make it smaller, or drag it where you want." } }
            else { signNote = "Turn on the preview first." }
            fitting = false
        }
    }
    public func install() { request(.activationRequest(forExtensionWithIdentifier: Self.extensionID, queue: .main)) }
    public func uninstall() { removing = true; request(.deactivationRequest(forExtensionWithIdentifier: Self.extensionID, queue: .main)) }
    private func request(_ request: OSSystemExtensionRequest) { installing = true; error = nil; request.delegate = self; OSSystemExtensionManager.shared.submitRequest(request) }
}
extension TheaCamera: OSSystemExtensionRequestDelegate {
    public nonisolated func request(_ request: OSSystemExtensionRequest, actionForReplacingExtension existing: OSSystemExtensionProperties, withExtension replacement: OSSystemExtensionProperties) -> OSSystemExtensionRequest.ReplacementAction { .replace }
    public nonisolated func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) { Task { @MainActor in self.error = "Allow Thea Camera in System Settings → General → Login Items & Extensions → Camera Extensions." } }
    public nonisolated func request(_ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result) { Task { @MainActor in
        self.installing = false; self.error = result == .willCompleteAfterReboot ? "Restart your Mac to finish." : nil
        self.defaults.set(Self.bundledVersion, forKey: "camera.version")
        for _ in 0..<10 where !self.installed && !self.removing { try? await Task.sleep(for: .milliseconds(500)); self.update() }
        if !self.installed, !self.removing, self.error == nil { self.error = "Thea Camera is installed. Quit and reopen Thea to start using it." }
        self.removing = false
    } }
    public nonisolated func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        let code = (error as? OSSystemExtensionError)?.code
        let text = code == .unsupportedParentBundleLocation ? "Move Thea to the Applications folder first." : code == .missingEntitlement ? "macOS refused Thea Camera: it needs an app signed with a paid Apple Developer account." : code == .forbiddenBySystemPolicy ? "This Mac's company policy does not allow Thea Camera." : "Thea Camera could not be changed: \(error.localizedDescription)"
        Task { @MainActor in self.installing = false; self.error = text }
    }
}

/// Captures, draws and delivers frames away from the main thread.
final class CameraEngine: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    var onPicture: (CGImage) -> Void = { _ in }
    private let queue = DispatchQueue(label: "thea.camera", qos: .userInteractive), session = AVCaptureSession()
    private let composer = FigureComposer(), context = CIContext(options: [.cacheIntermediates: false])
    // Everything below is touched only on `queue`, apart from these locked values.
    private let lock = NSLock()
    private var _level: Float = 0, _mood = Mood.asleep, _placement = Placement(), _seen: (frame: CVPixelBuffer, people: CIImage)?, _looking = false, _preview = false, _running = false, _banner: CIImage?, _caption: CIImage?, _board: CIImage?, _sign: WallSign?
    var sign: WallSign? { get { lock.withLock { _sign } } set { lock.withLock { _sign = newValue } } }
    var board: CIImage? { get { lock.withLock { _board } } set { lock.withLock { _board = newValue } } }
    var caption: CIImage? { get { lock.withLock { _caption } } set { lock.withLock { _caption = newValue } } }
    var banner: CIImage? { get { lock.withLock { _banner } } set { lock.withLock { _banner = newValue } } }
    var level: Float { get { lock.withLock { _level } } set { lock.withLock { _level = newValue } } }
    var mood: Mood { get { lock.withLock { _mood } } set { lock.withLock { _mood = newValue } } }
    var placement: Placement { get { lock.withLock { _placement } } set { lock.withLock { _placement = newValue } } }
    var preview: Bool { get { lock.withLock { _preview } } set { lock.withLock { _preview = newValue } } }
    private(set) var running: Bool { get { lock.withLock { _running } } set { lock.withLock { _running = newValue } } }
    private let vision = DispatchQueue(label: "thea.people", qos: .userInitiated)
    private var light: RoomLight?
    private var latest: CVPixelBuffer?, timer: DispatchSourceTimer?, animator = Animator(), pool: CVPixelBufferPool?, target: VirtualCamera.Feed?, count = 0

    func publish(to camera: VirtualCamera?) {
        queue.async { [self] in
            guard camera?.device != target?.camera.device else { return }
            target?.stop(); target = camera.flatMap { VirtualCamera.Feed(camera: $0) }
        }
    }
    func start() {
        running = true
        queue.async { [self] in
            guard timer == nil else { return }
            let made = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
            made.schedule(deadline: .now(), repeating: 1.0 / 30); made.setEventHandler { [weak self] in self?.draw() }; made.resume(); timer = made
        }
    }
    func use(_ input: AVCaptureDeviceInput) {
        nonisolated(unsafe) let input = input
        queue.async { [self] in
            guard running else { return }
            session.beginConfiguration()
            session.inputs.forEach(session.removeInput); session.outputs.forEach(session.removeOutput)
            if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
            let output = AVCaptureVideoDataOutput(); output.alwaysDiscardsLateVideoFrames = true; output.setSampleBufferDelegate(self, queue: queue)
            if session.canAddInput(input) { session.addInput(input) }
            if session.canAddOutput(output) { session.addOutput(output) }
            session.commitConfiguration(); session.startRunning()
        }
    }
    func stop() { running = false; queue.async { [self] in timer?.cancel(); timer = nil; session.stopRunning(); latest = nil; light = nil; lock.withLock { _seen = nil }; target?.stop(); target = nil } }
    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) { if let frame = sample.imageBuffer { latest = frame } }

    private func draw() {
        count += 1
        let placement = placement, sign = sign, wantsPeople = placement.inRoom && placement.behindPeople || sign?.spot.behindPeople == true, seen = wantsPeople ? lock.withLock { _seen } : nil
        // A mask only fits the frame it was made from, so draw that frame.
        let webcam = (seen?.frame ?? latest).map { CIImage(cvPixelBuffer: $0) }
        if placement.inRoom || sign != nil, let latest {
            if light == nil || count % 10 == 0 { let now = composer.light(in: webcam, placement: placement, context: context); var next = light?.blended(toward: now, 0.25) ?? now; if placement.lamp != nil { next.toward = now.toward }; light = next }
            if wantsPeople { findPeople(in: latest) }
        }
        let pose = animator.step(mood, level: Double(level), time: CACurrentMediaTime())
        var image = composer.image(webcam: webcam, pose: pose, placement: placement, light: light, people: seen?.people, sign: sign)
        // Last, so nobody and nothing in the room can cover them.
        if let board { image = board.composited(over: image) }
        if let caption { image = caption.composited(over: image) }
        if let banner { image = banner.transformed(by: CGAffineTransform(translationX: 0, y: FigureComposer.size.height - banner.extent.height)).composited(over: image) }
        if let target, let buffer = render(image) { target.send(buffer) }
        // The preview does not need every frame.
        if preview, count % 2 == 0, let picture = context.createCGImage(image, from: CGRect(origin: .zero, size: FigureComposer.size)) { onPicture(picture) }
    }
    /// Looks at the room as it is now. Nil until a webcam picture has arrived.
    func fit(_ start: Placement, keeping: Bool = false) async -> (placement: Placement, foundAngle: Bool, wall: SIMD2<Double>?)? {
        await withCheckedContinuation { done in queue.async { [self] in
            guard let latest else { done.resume(returning: nil); return }
            nonisolated(unsafe) let frame = latest
            vision.async { [self] in let picture = CIImage(cvPixelBuffer: frame), people = maskBuffer(composer.fit(picture)).flatMap(FigureComposer.people); done.resume(returning: composer.fitted(start, webcam: picture, people: people, context: maskContext, sign: sign, keeping: keeping)) }
        } }
    }
    /// Runs beside the drawing, one picture at a time, so a slow Mac drops masks rather than frames.
    private func findPeople(in buffer: CVPixelBuffer) {
        guard lock.withLock({ let free = !_looking && _seen?.frame !== buffer; if free { _looking = true }; return free }) else { return }
        nonisolated(unsafe) let buffer = buffer
        vision.async { [self] in
            let fitted = composer.fit(CIImage(cvPixelBuffer: buffer)), found = maskBuffer(fitted).flatMap(FigureComposer.people)
            lock.withLock { if let found { _seen = (buffer, found) }; _looking = false }
        }
    }
    private let maskContext = CIContext(options: [.cacheIntermediates: false]); private var maskPool: CVPixelBufferPool?
    /// The same crop as the final picture, at half size.
    private func maskBuffer(_ image: CIImage) -> CVPixelBuffer? {
        if maskPool == nil { CVPixelBufferPoolCreate(nil, nil, [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey: 640, kCVPixelBufferHeightKey: 360, kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &maskPool) }
        var out: CVPixelBuffer?; guard let maskPool, CVPixelBufferPoolCreatePixelBuffer(nil, maskPool, &out) == kCVReturnSuccess, let out else { return nil }
        maskContext.render(image.transformed(by: CGAffineTransform(scaleX: 0.5, y: 0.5)), to: out); return out
    }
    func render(_ image: CIImage) -> CVPixelBuffer? {
        if pool == nil { CVPixelBufferPoolCreate(nil, nil, [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey: 1280, kCVPixelBufferHeightKey: 720, kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pool) }
        var buffer: CVPixelBuffer?
        guard let pool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer else { return nil }
        context.render(image, to: buffer); return buffer
    }
}

/// The installed camera extension, seen from Thea.app.
struct VirtualCamera {
    static let uid = "7A0B6E0C-5D1F-4C55-9A2E-2C6E54414D01"
    static func isOurs(_ id: String) -> Bool { id.caseInsensitiveCompare(uid) == .orderedSame }
    let device: CMIOObjectID

    private static func address(_ selector: Int, _ scope: Int = kCMIOObjectPropertyScopeGlobal) -> CMIOObjectPropertyAddress { CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(selector), mScope: CMIOObjectPropertyScope(scope), mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)) }
    private static func ids(_ object: CMIOObjectID, _ selector: Int) -> [CMIOObjectID] {
        var address = address(selector), size: UInt32 = 0, used: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(object, &address, 0, nil, &size) == 0, size > 0 else { return [] }
        var found = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        return CMIOObjectGetPropertyData(object, &address, 0, nil, size, &used, &found) == 0 ? found : []
    }
    private static func text(_ object: CMIOObjectID, _ selector: Int) -> String? {
        var address = address(selector), used: UInt32 = 0, value: Unmanaged<CFString>?
        guard CMIOObjectHasProperty(object, &address), CMIOObjectGetPropertyData(object, &address, 0, nil, UInt32(MemoryLayout<Unmanaged<CFString>?>.size), &used, &value) == 0 else { return nil }
        return value?.takeRetainedValue() as String?
    }
    static func followChanges(_ changed: @escaping @MainActor () -> Void) {
        var devices = address(kCMIOHardwarePropertyDevices)
        CMIOObjectAddPropertyListenerBlock(CMIOObjectID(kCMIOObjectSystemObject), &devices, .main) { _, _ in MainActor.assumeIsolated { changed() } }
    }
    static func find() -> VirtualCamera? { ids(CMIOObjectID(kCMIOObjectSystemObject), kCMIOHardwarePropertyDevices).first { text($0, kCMIODevicePropertyDeviceUID).map(isOurs) == true }.map { VirtualCamera(device: $0) } }
    /// 'view' matches the extension's custom property.
    var viewers: Int { Self.text(device, 0x76696577).flatMap(Int.init) ?? 0 }

    final class Feed {
        let camera: VirtualCamera
        private let stream: CMIOStreamID, buffers: CMSimpleQueue
        private var format: CMFormatDescription?
        init?(camera: VirtualCamera) {
            // Direction 0 is the stream that accepts frames.
            guard let stream = VirtualCamera.ids(camera.device, kCMIODevicePropertyStreams).first(where: { id in
                var address = VirtualCamera.address(kCMIOStreamPropertyDirection), used: UInt32 = 0, direction: UInt32 = 1
                return CMIOObjectGetPropertyData(id, &address, 0, nil, 4, &used, &direction) == 0 && direction == 0
            }) else { return nil }
            var queue: Unmanaged<CMSimpleQueue>?
            guard CMIOStreamCopyBufferQueue(stream, { _, _, _ in }, nil, &queue) == 0, let queue, CMIODeviceStartStream(camera.device, stream) == 0 else { return nil }
            self.camera = camera; self.stream = stream; buffers = queue.takeRetainedValue()
        }
        func send(_ image: CVPixelBuffer) {
            guard CMSimpleQueueGetCount(buffers) < CMSimpleQueueGetCapacity(buffers) else { return }
            if format == nil { CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: image, formatDescriptionOut: &format) }
            guard let format else { return }
            var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30), presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid), sample: CMSampleBuffer?
            guard CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: image, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample) == 0, let sample else { return }
            let held = Unmanaged.passRetained(sample)
            if CMSimpleQueueEnqueue(buffers, element: held.toOpaque()) != 0 { held.release() }
        }
        func stop() { CMIODeviceStopStream(camera.device, stream) }
    }
}

public struct CameraPicture: View {
    @ObservedObject var camera: TheaCamera
    public init(camera: TheaCamera) { self.camera = camera }
    public var body: some View {
        ZStack { Color.black; if let picture = camera.picture { Image(decorative: picture, scale: 1).resizable().aspectRatio(contentMode: .fit) } }
            .aspectRatio(16 / 9, contentMode: .fit).accessibilityLabel("Your webcam with Thea in the corner")
    }
}
#endif

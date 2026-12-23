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
    public func image(webcam: CIImage?, pose: Pose, placement: Placement? = nil, light: RoomLight? = nil, people: CIImage? = nil, faces: [CGRect] = [], items: [(layer: CIImage, depth: Depth)] = []) -> CIImage {
        let plain = fit(webcam), mask = people.map { Self.crisp($0, over: plain) }; var base = plain
        /// Puts the real people back on top of something added to the room.
        func behind(_ added: CIImage) -> CIImage { mask.map { plain.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: added, kCIInputMaskImageKey: $0]).cropped(to: plain.extent) } ?? added }
        // From the wall forwards, putting back whatever part of the people belongs in front each time.
        for item in items where item.depth == .back { base = item.layer.composited(over: base) }
        if items.contains(where: { $0.depth == .back }) { base = behind(base) }
        if items.contains(where: { $0.depth == .head }) {
            for item in items where item.depth == .head { base = item.layer.composited(over: base) }
            if let mask, let heads = Self.heads(faces) { let shown = heads.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: mask]); base = plain.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: base, kCIInputMaskImageKey: shown]).cropped(to: plain.extent) }
        }
        for item in items where item.depth == .front { base = item.layer.composited(over: base) }
        if let placement, placement.inRoom, let light {
            let camera = RoomCamera(placement, size: Self.size)
            if let thea = FigureRenderer.shared?.image(pose, width: Int(camera.crop.width), height: Int(camera.crop.height), room: (camera, light)) {
                let placed = CIImage(cgImage: thea).transformed(by: CGAffineTransform(translationX: camera.crop.minX, y: Self.size.height - camera.crop.maxY)).composited(over: base)
                guard placement.behindPeople, let mask else { return placed }
                // `base` rather than the bare room, so anything in front of people stays there.
                return (items.contains { $0.depth != .back } ? base : plain).applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: placed, kCIInputMaskImageKey: mask]).cropped(to: base.extent)
            }
        }
        guard let thea = Figure.image(pose, width: Int(Self.corner.width), height: Int(Self.corner.height)) else { return base }
        return CIImage(cgImage: thea).transformed(by: CGAffineTransform(translationX: Self.corner.minX, y: Self.corner.minY)).composited(over: base)
    }
    /// White around each head, hair and chin included, fading out over the neck.
    static func heads(_ faces: [CGRect]) -> CIImage? {
        var sum: CIImage?
        for face in faces {
            let r = max(face.width, face.height) * 0.88
            guard let disc = CIFilter(name: "CIRadialGradient", parameters: ["inputCenter": CIVector(x: 0, y: 0), "inputRadius0": r * 0.86, "inputRadius1": r, "inputColor0": CIColor.white, "inputColor1": CIColor.black])?.outputImage else { continue }
            let head = disc.transformed(by: CGAffineTransform(scaleX: 1, y: 1.2)).transformed(by: CGAffineTransform(translationX: face.midX, y: face.midY + face.height * 0.36)).cropped(to: CGRect(origin: .zero, size: size))
            sum = sum.map { head.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: $0]) } ?? head
        }
        return sum
    }
    /// Faces in picture points from the bottom left, found on this Mac only.
    public static func faces(in buffer: CVPixelBuffer) -> [CGRect] {
        let request = VNDetectFaceRectanglesRequest(); try? VNImageRequestHandler(cvPixelBuffer: buffer).perform([request])
        return (request.results ?? []).map { VNImageRectForNormalizedRect($0.boundingBox, Int(size.width), Int(size.height)) }
    }
    /// Snaps a coarse mask to edges in the real picture, tightened so no wall shows around a person.
    static func crisp(_ people: CIImage, over base: CIImage) -> CIImage {
        base.applyingFilter("CIEdgePreserveUpsampleFilter", parameters: ["inputSmallImage": people, "inputSpatialSigma": 3.2, "inputLumaSigma": 0.09])
            .applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 2.6, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 2.6, y: 0, z: 0, w: 0), "inputBVector": CIVector(x: 2.6, y: 0, z: 0, w: 0), "inputBiasVector": CIVector(x: -0.95, y: -0.95, z: -0.95, w: 0)]).applyingFilter("CIColorClamp").clampedToExtent().applyingGaussianBlur(sigma: 0.8).cropped(to: base.extent)
    }
    /// The fine moving noise every webcam has. Without it, something added looks painted on.
    public static func grainy(_ layer: CIImage, frame: Int) -> CIImage {
        guard let noise = CIFilter(name: "CIRandomGenerator")?.outputImage else { return layer }; let area = layer.extent, k = 0.026
        let fine = noise.transformed(by: CGAffineTransform(translationX: CGFloat(frame * 97 % 499), y: CGFloat(frame * 53 % 487))).cropped(to: area).applyingGaussianBlur(sigma: 0.6).applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: k, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: k, y: 0, z: 0, w: 0), "inputBVector": CIVector(x: k * 0.7, y: k * 0.4, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBiasVector": CIVector(x: -k / 2, y: -k / 2, z: -k * 0.55, w: 1)])
        // Only on the object itself, never on the shadow around it.
        let held = fine.applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: layer]).applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0)])
        return held.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: layer]).cropped(to: area)
    }
    public func light(in webcam: CIImage?, placement: Placement, context: CIContext) -> RoomLight {
        let small = fit(webcam).applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: CGFloat(RoomLight.height) / Self.size.height, kCIInputAspectRatioKey: 1])
        var pixels = [UInt8](repeating: 0, count: RoomLight.width * RoomLight.height * 4)
        context.render(small, toBitmap: &pixels, rowBytes: RoomLight.width * 4, bounds: CGRect(x: 0, y: 0, width: RoomLight.width, height: RoomLight.height), format: .BGRA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return RoomLight(pixels: pixels, feet: placement)
    }
    /// Camera tilt and a clear bit of floor, worked out from the picture itself.
    public func fitted(_ start: Placement, webcam: CIImage, people: CIImage?, context: CIContext, item: WallItem? = nil, keeping: Bool = false) -> (placement: Placement, foundAngle: Bool, wall: SIMD2<Double>?) {
        let w = RoomFinder.width, h = RoomFinder.height, small = CGRect(x: 0, y: 0, width: w, height: h)
        var pixels = [UInt8](repeating: 0, count: w * h * 4), mask: [UInt8]?
        context.render(fit(webcam).transformed(by: CGAffineTransform(scaleX: CGFloat(w) / Self.size.width, y: CGFloat(h) / Self.size.height)), toBitmap: &pixels, rowBytes: w * 4, bounds: small, format: .BGRA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        if let people { var one = [UInt8](repeating: 0, count: w * h); context.render(people.transformed(by: CGAffineTransform(scaleX: CGFloat(w) / people.extent.width, y: CGFloat(h) / people.extent.height)), toBitmap: &one, rowBytes: w, bounds: small, format: .R8, colorSpace: nil); mask = one }
        let finder = RoomFinder(pixels: pixels, people: mask), horizon = finder.horizon()
        var next = start; next.inRoom = true; next.lamp = nil; if let horizon { next.horizon = horizon }
        let stands = finder.place(next.valid); return (stands, horizon != nil, item.flatMap { finder.wall(width: $0.width, aspect: $0.aspect, avoiding: keeping ? start : stands) })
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
    /// Kept apart, so a new picture does not redraw every control beside it.
    public let stage = StagePicture()
    @Published public private(set) var error: String?
    @Published public private(set) var cameras: [(id: String, name: String)] = []
    @Published public private(set) var installed = false
    @Published public private(set) var watched = false
    @Published public private(set) var installing = false
    @Published public var selected: String { didSet { defaults.set(selected, forKey: "camera.webcam"); if seeing { seeing = false; engine.drop(); update() } } }
    /// Where she stands. Changed by dragging her in the preview.
    @Published public var placement: Placement { didSet { engine.placement = placement.valid; defaults.set(try? JSONEncoder().encode(placement.valid), forKey: "camera.placement"); if words != nil { drawCaption() }; placeAnnotation() } }
    /// The Camera page is open. It shows an empty room until the webcam is asked for.
    @Published public var staging = false { didSet { if staging != oldValue { update(); settle() } } }
    /// The webcam is on for the Camera page.
    @Published public var previewing = false { didSet { if previewing != oldValue { update() } } }
    /// What the Camera page is editing.
    public enum Element: String, CaseIterable { case thea, banner, whiteboard, captions }
    @Published public var chosen = Element.thea { didSet { if chosen != oldValue { settle() } } }
    /// Kept on this Mac, so it works at once and never appears on another Mac by surprise.
    @Published public var bannerOn: Bool { didSet { defaults.set(bannerOn, forKey: "camera.banner"); drawBanner() } }
    var banner = Banner() { didSet { if banner != oldValue { drawBanner() } } }
    /// Things that can hang on the wall. Where they hang belongs to this room.
    public enum Hung: String, CaseIterable { case sign, annotation; var start: WallSpot { self == .sign ? WallSpot() : WallSpot(x: 0.24, y: 0.27) } }
    @Published public var signSpot: WallSpot { didSet { keep(signSpot, .sign) } }
    @Published public var annotationSpot: WallSpot { didSet { keep(annotationSpot, .annotation) } }
    @Published public var annotationPlace: AnnotationPlace { didSet { defaults.set(annotationPlace.rawValue, forKey: "camera.annotationPlace"); drawAnnotation() } }
    @Published public var annotationSize: Double { didSet { defaults.set(annotationSize, forKey: "camera.annotationSize"); placeAnnotation() } }
    @Published public var annotationDepth: Depth { didSet { defaults.set(annotationDepth.rawValue, forKey: "camera.annotationDepth"); engine.panelDepth = annotationDepth } }
    private func keep(_ spot: WallSpot, _ thing: Hung) { defaults.set(try? JSONEncoder().encode(spot.valid), forKey: "camera.spot." + thing.rawValue); engine.move(thing, to: spot.valid) }
    /// Where something is in the picture, from its top left. Nil when it is not showing.
    func frame(of element: Element) -> CGRect? {
        let size = FigureComposer.size
        func flipped(_ image: CIImage?) -> CGRect? { image.map { CGRect(x: $0.extent.minX, y: size.height - $0.extent.maxY, width: $0.extent.width, height: $0.extent.height) } }
        switch element {
        case .thea: let look = Figure.look, head = Caption.head(placement.valid, look: look), half = head.radius * max(1, look.body / look.skull), top = head.center.y - head.radius, feet = placement.inRoom ? placement.valid.y * size.height : size.height - FigureComposer.corner.minY - 22; return CGRect(x: head.center.x - half, y: top, width: half * 2, height: max(1, feet - top))
        case .banner: return engine.items[.sign]?.bounds(placement) ?? engine.banner.map { CGRect(x: 0, y: 0, width: size.width, height: $0.extent.height) }
        case .whiteboard: return engine.items[.annotation]?.bounds(placement) ?? flipped(engine.panel)
        case .captions: return flipped(engine.caption)
        }
    }
    /// What is under a point, front to back. What is already chosen wins, so it can be moved from behind something.
    func element(at point: CGPoint) -> Element? {
        let near = { (element: Element) in self.frame(of: element)?.insetBy(dx: -10, dy: -10).contains(point) == true }, overAll = chosen == .whiteboard && annotationPlace == .camera
        if near(chosen), !overAll { return chosen }
        return [.captions, .thea, .banner, .whiteboard].first(where: near)
    }
    /// The chosen thing's own point: her feet, or the middle of what hangs. Nil when it cannot be moved.
    var position: CGPoint? {
        switch chosen {
        case .thea: placement.inRoom ? CGPoint(x: placement.x, y: placement.y) : nil
        case .banner: engine.items[.sign].map { CGPoint(x: $0.spot.x, y: $0.spot.y) }
        case .whiteboard: engine.items[.annotation].map { CGPoint(x: $0.spot.x, y: $0.spot.y) }
        case .captions: nil
        }
    }
    func move(to point: CGPoint) {
        guard position != nil else { return }
        switch chosen {
        case .thea: var next = placement; next.x = point.x; next.y = point.y; placement = next.valid
        case .banner: var next = signSpot; next.x = point.x; next.y = point.y; signSpot = next.valid
        case .whiteboard: var next = annotationSpot; next.x = point.x; next.y = point.y; annotationSpot = next.valid
        case .captions: break
        }
    }
    private func drawBanner() {
        let sign = bannerOn && banner.shape == .sign; engine.items[.sign] = sign ? banner.wallItem(signSpot.valid) : nil
        engine.banner = bannerOn && !sign ? banner.image().map { CIImage(cgImage: $0) } : nil; drawCaption(); placeAnnotation()
    }

    var annotation: Annotation? { didSet { if annotation != oldValue { drawAnnotation() } } }
    private let page = AnnotationPage()
    private var picture_: CGImage?, drawing: Task<Void, Never>?
    private func drawAnnotation() {
        drawing?.cancel(); guard let wanted = annotation else { picture_ = nil; placeAnnotation(); return }
        drawing = Task { [weak self] in
            guard let self, !Task.isCancelled, let made = await self.page.draw(wanted, on: self.annotationPlace == .wall ? .board : .glass), !Task.isCancelled else { return }
            self.picture_ = made; self.placeAnnotation()
        }
    }
    private func placeAnnotation() {
        guard let page = picture_ else { engine.panel = nil; engine.items[.annotation] = nil; return }
        if annotationPlace == .wall { engine.panel = nil; engine.items[.annotation] = WallItem(face: page, kind: .whiteboard, spot: annotationSpot.valid, width: 0.36 * annotationSize) }
        else { engine.items[.annotation] = nil; engine.panel = AnnotationPage.glass(page, placement: placement, look: Figure.look, size: annotationSize, clear: engine.banner?.extent.height ?? 0) }
    }
    @Published public var captionsOn: Bool { didSet { defaults.set(captionsOn, forKey: "camera.captions"); say(nil) } }
    @Published public var captionPlace: Caption.Place { didSet { defaults.set(captionPlace.rawValue, forKey: "camera.captionPlace"); drawCaption() } }
    private var words: String?, speaking = false, fading: Task<Void, Never>?
    /// Shows where her words will be, only while captions are being edited and nobody is watching.
    private var example: String? { staging && chosen == .captions && !watched ? "My words will appear here while I am talking." : nil }
    /// What Thea is saying right now. It clears a few seconds after her last word.
    func say(_ text: String?) {
        fading?.cancel(); speaking = captionsOn && text != nil; let next = captionsOn ? text ?? example : nil; if next != words { words = next; drawCaption() }
        guard speaking else { return }
        fading = Task { [weak self] in try? await Task.sleep(for: .seconds(3.5)); guard let self, !Task.isCancelled else { return }; self.say(nil) }
    }
    private func settle() { if !speaking { say(nil) } }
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
        self.speech = speech; self.defaults = defaults; selected = defaults.string(forKey: "camera.webcam") ?? ""; bannerOn = defaults.bool(forKey: "camera.banner"); captionsOn = defaults.bool(forKey: "camera.captions"); func spot(_ thing: Hung) -> WallSpot { defaults.data(forKey: "camera.spot." + thing.rawValue).flatMap { try? JSONDecoder().decode(WallSpot.self, from: $0) } ?? thing.start }; signSpot = spot(.sign); annotationSpot = spot(.annotation); annotationPlace = defaults.string(forKey: "camera.annotationPlace").flatMap(AnnotationPlace.init) ?? .camera; annotationSize = defaults.object(forKey: "camera.annotationSize") as? Double ?? 1; annotationDepth = defaults.string(forKey: "camera.annotationDepth").flatMap(Depth.init) ?? .head; captionPlace = defaults.string(forKey: "camera.captionPlace").flatMap(Caption.Place.init) ?? .bubble
        placement = defaults.data(forKey: "camera.placement").flatMap { try? JSONDecoder().decode(Placement.self, from: $0) } ?? Placement()
        super.init()
        engine.placement = placement.valid; engine.panelDepth = annotationDepth; drawBanner()
        following = speech.$value.sink { [engine] in engine.level = $0 }
        engine.onPicture = { [weak self] picture in Task { @MainActor in if self?.staging == true { self?.stage.image = picture } } }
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
        if watched != (viewers > 0) { watched = viewers > 0; settle() }
        engine.publish(to: watched ? camera : nil); engine.preview = staging
        guard watched || staging else { seeing = false; if engine.running { engine.stop() }; if stage.image != nil { stage.image = nil }; return }
        if !engine.running { engine.start() }
        guard watched || previewing else { if seeing { seeing = false; error = nil; engine.drop() }; return }
        guard !seeing else { return }
        seeing = true; error = nil
        Task {
            guard await AVCaptureDevice.requestAccess(for: .video) else { error = "Camera access is off. Allow Thea in System Settings → Privacy & Security → Camera."; return }
            refresh()
            let preferred = AVCaptureDevice.systemPreferredCamera.flatMap { VirtualCamera.isOurs($0.uniqueID) ? nil : $0 }
            guard seeing, let device = AVCaptureDevice(uniqueID: selected) ?? preferred ?? cameras.first.flatMap({ AVCaptureDevice(uniqueID: $0.id) }), let input = try? AVCaptureDeviceInput(device: device) else { if seeing { error = "No webcam is available. Showing Thea only." }; return }
            engine.use(input)
        }
    }
    /// The real webcam is wanted, by an app or by the Camera page.
    private var seeing = false
    /// Shown on the Camera page until the webcam is on.
    public var emptyRoom: CIImage { get { engine.emptyRoom } set { engine.emptyRoom = newValue } }
    /// Looks at the room, turning the webcam on for it if the Camera page has not already.
    private func look(keeping: Bool, _ thing: Hung) async -> (placement: Placement, foundAngle: Bool, wall: SIMD2<Double>?)? {
        if staging, !watched { previewing = true }
        for _ in 0..<24 { if let found = await engine.fit(placement, keeping: keeping, item: thing) { return found }; guard previewing || watched, error == nil else { return nil }; try? await Task.sleep(for: .milliseconds(250)) }
        return nil
    }
    @Published public private(set) var fitting = false
    @Published public private(set) var fitNote: String?
    public func fitToRoom() {
        guard !fitting else { return }
        fitting = true; fitNote = nil
        Task {
            if let found = await look(keeping: false, .sign) { placement = found.placement; if let wall = found.wall { signSpot.x = wall.x; signSpot.y = wall.y }; fitNote = found.foundAngle ? "Fitted to this room. Drag her if you would like her somewhere else." : "Placed on clear floor, but there were too few upright lines to read the camera angle. Set it under Fine tuning." }
            else { fitNote = "There was no webcam picture to look at." }
            fitting = false
        }
    }
    @Published public private(set) var hangNote: (thing: Hung, text: String)?
    /// Looks for plain wall, leaving Thea where she is.
    public func hang(_ thing: Hung) {
        guard !fitting else { return }
        fitting = true; hangNote = nil
        Task {
            let text: String
            if engine.items[thing] == nil { text = "Switch it on first, so there is something to hang." }
            else if let found = await look(keeping: true, thing) {
                if found.foundAngle { placement.horizon = found.placement.horizon }
                if let wall = found.wall { if thing == .sign { signSpot.x = wall.x; signSpot.y = wall.y } else { annotationSpot.x = wall.x; annotationSpot.y = wall.y }; text = "Hung on the clearest wall." } else { text = "There is no clear wall big enough. Make it smaller, or drag it where you want." }
            } else { text = "There was no webcam picture to look at." }
            hangNote = (thing, text); fitting = false
        }
    }
    public func install() { request(.activationRequest(forExtensionWithIdentifier: Self.extensionID, queue: .main)) }
    public func uninstall() { removing = true; request(.deactivationRequest(forExtensionWithIdentifier: Self.extensionID, queue: .main)) }
    private func request(_ request: OSSystemExtensionRequest) { installing = true; error = nil; AppIcon.pause(); request.delegate = self; OSSystemExtensionManager.shared.submitRequest(request) }
}
extension TheaCamera: OSSystemExtensionRequestDelegate {
    public nonisolated func request(_ request: OSSystemExtensionRequest, actionForReplacingExtension existing: OSSystemExtensionProperties, withExtension replacement: OSSystemExtensionProperties) -> OSSystemExtensionRequest.ReplacementAction { .replace }
    public nonisolated func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) { Task { @MainActor in self.error = "Allow Thea Camera in System Settings → General → Login Items & Extensions → Camera Extensions." } }
    public nonisolated func request(_ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result) { Task { @MainActor in
        self.installing = false; AppIcon.resume(); self.error = result == .willCompleteAfterReboot ? "Restart your Mac to finish." : nil
        self.defaults.set(Self.bundledVersion, forKey: "camera.version")
        for _ in 0..<10 where !self.installed && !self.removing { try? await Task.sleep(for: .milliseconds(500)); self.update() }
        if !self.installed, !self.removing, self.error == nil { self.error = "Thea Camera is installed. Quit and reopen Thea to start using it." }
        self.removing = false
    } }
    public nonisolated func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        let code = (error as? OSSystemExtensionError)?.code
        let text = code == .unsupportedParentBundleLocation ? "Move Thea to the Applications folder first." : code == .missingEntitlement ? "macOS refused Thea Camera: it needs an app signed with a paid Apple Developer account." : code == .forbiddenBySystemPolicy ? "This Mac's company policy does not allow Thea Camera." : "Thea Camera could not be changed: \(error.localizedDescription)"
        Task { @MainActor in self.installing = false; AppIcon.resume(); self.error = text }
    }
}

/// Captures, draws and delivers frames away from the main thread.
final class CameraEngine: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    var onPicture: (CGImage) -> Void = { _ in }
    private let queue = DispatchQueue(label: "thea.camera", qos: .userInteractive), session = AVCaptureSession()
    private let composer = FigureComposer(), context = CIContext(options: [.cacheIntermediates: false])
    // Everything below is touched only on `queue`, apart from these locked values.
    private let lock = NSLock()
    private var _level: Float = 0, _mood = Mood.asleep, _placement = Placement(), _seen: (frame: CVPixelBuffer, people: CIImage, faces: [CGRect])?, _looking = false, _preview = false, _running = false, _banner: CIImage?, _caption: CIImage?, _panel: CIImage?, _panelDepth = Depth.head, _emptyRoom = CameraEngine.plainRoom, _items: [TheaCamera.Hung: WallItem] = [:]
    var panel: CIImage? { get { lock.withLock { _panel } } set { lock.withLock { _panel = newValue } } }
    var panelDepth: Depth { get { lock.withLock { _panelDepth } } set { lock.withLock { _panelDepth = newValue } } }
    var items: [TheaCamera.Hung: WallItem] { get { lock.withLock { _items } } set { lock.withLock { _items = newValue } } }
    func move(_ thing: TheaCamera.Hung, to spot: WallSpot) { lock.withLock { _items[thing]?.spot = spot } }
    private let painters: [TheaCamera.Hung: WallPainter] = Dictionary(uniqueKeysWithValues: TheaCamera.Hung.allCases.map { ($0, WallPainter()) })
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
    /// Turns the webcam off but keeps drawing.
    func drop() { queue.async { [self] in session.stopRunning(); session.beginConfiguration(); session.inputs.forEach(session.removeInput); session.commitConfiguration(); latest = nil; light = nil; lock.withLock { _seen = nil } } }
    var emptyRoom: CIImage { get { lock.withLock { _emptyRoom } } set { lock.withLock { _emptyRoom = newValue } } }
    /// A pale wall and a floor, so there is somewhere to put things.
    private static let plainRoom: CIImage = {
        let all = CGRect(origin: .zero, size: FigureComposer.size), floor = all.height * 0.3
        func shade(_ from: CGFloat, _ to: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CIImage { CIFilter(name: "CISmoothLinearGradient", parameters: ["inputPoint0": CIVector(x: 0, y: low), "inputPoint1": CIVector(x: 0, y: high), "inputColor0": CIColor(red: from, green: from * 0.99, blue: from * 0.97), "inputColor1": CIColor(red: to, green: to * 0.99, blue: to * 0.98)])!.outputImage! }
        let skirting = CIImage(color: CIColor(red: 0.8, green: 0.795, blue: 0.785)).cropped(to: CGRect(x: 0, y: floor, width: all.width, height: 13))
        return skirting.composited(over: shade(0.42, 0.52, 0, floor).cropped(to: CGRect(x: 0, y: 0, width: all.width, height: floor))).composited(over: shade(0.64, 0.75, floor, all.height)).cropped(to: all)
    }()
    func stop() { running = false; queue.async { [self] in timer?.cancel(); timer = nil; session.stopRunning(); latest = nil; light = nil; lock.withLock { _seen = nil }; target?.stop(); target = nil } }
    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) { if let frame = sample.imageBuffer { latest = frame } }

    private func draw() {
        count += 1
        let placement = placement, items = items, panel = panel, depth = panelDepth, wantsPeople = panel != nil && depth != .front || placement.inRoom && placement.behindPeople || items.values.contains { $0.spot.behindPeople }, seen = wantsPeople ? lock.withLock { _seen } : nil
        // A mask only fits the frame it was made from, so draw that frame.
        // The stand-in room is only for the Camera page, never for an app.
        let webcam = (seen?.frame ?? latest).map { CIImage(cvPixelBuffer: $0) } ?? (target == nil ? emptyRoom : nil)
        if placement.inRoom || !items.isEmpty, webcam != nil {
            if light == nil || count % 10 == 0 { let now = composer.light(in: webcam, placement: placement, context: context); var next = light?.blended(toward: now, 0.25) ?? now; if placement.lamp != nil { next.toward = now.toward }; light = next }
            if wantsPeople, let latest { findPeople(in: latest) }
        }
        let pose = animator.step(mood, level: Double(level), time: CACurrentMediaTime())
        var wall = TheaCamera.Hung.allCases.compactMap { thing in items[thing].flatMap { item in painters[thing]?.layer(item, placement: placement, light: light).map { (layer: FigureComposer.grainy($0, frame: count), depth: item.spot.behindPeople ? Depth.back : .front) } } }
        if let panel { wall.append((panel, depth)) }
        var image = composer.image(webcam: webcam, pose: pose, placement: placement, light: light, people: seen?.people, faces: seen?.faces ?? [], items: wall)
        // Last, so nobody and nothing in the room can cover them.
        if let caption { image = caption.composited(over: image) }
        if let banner { image = banner.transformed(by: CGAffineTransform(translationX: 0, y: FigureComposer.size.height - banner.extent.height)).composited(over: image) }
        if let target, let buffer = render(image) { target.send(buffer) }
        // The preview does not need every frame.
        if preview, count % 2 == 0, let picture = context.createCGImage(image, from: CGRect(origin: .zero, size: FigureComposer.size)) { onPicture(picture) }
    }
    /// Looks at the room as it is now. Nil until a webcam picture has arrived.
    func fit(_ start: Placement, keeping: Bool = false, item thing: TheaCamera.Hung? = nil) async -> (placement: Placement, foundAngle: Bool, wall: SIMD2<Double>?)? {
        await withCheckedContinuation { done in queue.async { [self] in
            guard let latest else { done.resume(returning: nil); return }
            nonisolated(unsafe) let frame = latest
            vision.async { [self] in let picture = CIImage(cvPixelBuffer: frame), people = maskBuffer(composer.fit(picture)).flatMap(FigureComposer.people); done.resume(returning: composer.fitted(start, webcam: picture, people: people, context: maskContext, item: thing.flatMap { items[$0] }, keeping: keeping)) }
        } }
    }
    /// Runs beside the drawing, one picture at a time, so a slow Mac drops masks rather than frames.
    private func findPeople(in buffer: CVPixelBuffer) {
        guard lock.withLock({ let free = !_looking && _seen?.frame !== buffer; if free { _looking = true }; return free }) else { return }
        nonisolated(unsafe) let buffer = buffer
        vision.async { [self] in
            let fitted = composer.fit(CIImage(cvPixelBuffer: buffer)), small = maskBuffer(fitted), found = small.flatMap(FigureComposer.people), faces = found != nil && panel != nil && panelDepth == .head ? small.map(FigureComposer.faces) ?? [] : []
            lock.withLock { if let found { _seen = (buffer, found, faces) }; _looking = false }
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

public final class StagePicture: ObservableObject { @Published public internal(set) var image: CGImage? }
public struct CameraPicture: View {
    @ObservedObject var stage: StagePicture
    public init(camera: TheaCamera) { stage = camera.stage }
    public var body: some View {
        ZStack { well; if let image = stage.image { Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit) } }
            .aspectRatio(16 / 9, contentMode: .fit).accessibilityLabel("What Thea Camera shows")
    }
}
#endif

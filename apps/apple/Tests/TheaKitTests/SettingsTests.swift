import CoreImage
import simd
import TheaFigure
import XCTest
@testable import TheaKit

final class SettingsTests: XCTestCase {
    func testAudioDevicesAreOnlyReplacedWhenTheyChanged() { XCTAssertFalse(DeviceAudio.outdated(nil, "00f482caed561a16")); XCTAssertTrue(DeviceAudio.outdated(nil, "new")); XCTAssertFalse(DeviceAudio.outdated("new", "new")); XCTAssertFalse(DeviceAudio.outdated("old", nil)) }
    func testServerAddressesPeopleType() throws {
        for (typed, expected) in ["4310": "http://127.0.0.1:4310", "localhost:4310": "http://127.0.0.1:4310", " http://localhost:4311/ ": "http://127.0.0.1:4311", "thea.example.com": "https://thea.example.com", "https://thea.example.com:8443/path?x=1#y": "https://thea.example.com:8443"] { XCTAssertEqual(try Server.parse(typed).absoluteString, expected, typed) }
        for bad in ["", "   ", "http://thea.example.com", "ftp://127.0.0.1", "https://user:secret@thea.example.com", "not a url"] { XCTAssertThrowsError(try Server.parse(bad), bad) }
    }
    @MainActor func testFailedSwitchKeepsTheCurrentServer() async {
        let name = "thea.tests." + UUID().uuidString, defaults = UserDefaults(suiteName: name)!; defer { defaults.removePersistentDomain(forName: name) }
        let model = AppModel(defaults: defaults)
        do { try await model.use(server: URL(string: "http://127.0.0.1:9")!); XCTFail("nothing is listening there") } catch { XCTAssertTrue(error.localizedDescription.contains("No answer")) }
        XCTAssertEqual(model.server, API.defaultBase); XCTAssertNil(defaults.string(forKey: Server.key))
        defaults.set("https://thea.example.com", forKey: Server.key); XCTAssertEqual(AppModel(defaults: defaults).server.absoluteString, "https://thea.example.com")
    }
    @MainActor func testSoundIsOnlyReportedWhenTheTwoSidesAreSeparate() {
        let name = "thea.tests." + UUID().uuidString, defaults = UserDefaults(suiteName: name)!; defer { defaults.removePersistentDomain(forName: name) }
        let model = AppModel(defaults: defaults); XCTAssertNil(model.audio.takeSound()); XCTAssertFalse(model.meeting)
        model.setMeeting(true); XCTAssertTrue(model.meeting); XCTAssertTrue(model.voice.meeting); model.setMeeting(false); XCTAssertFalse(model.voice.meeting)
    }
    func testVirtualCameraFramesAreTheAdvertisedFormatAndNeverUseItselfAsAWebcam() throws {
        let buffer = try XCTUnwrap(CameraEngine().render(FigureComposer().image(webcam: nil, pose: .still(.talking))))
        XCTAssertEqual(CVPixelBufferGetPixelFormatType(buffer), kCVPixelFormatType_32BGRA); XCTAssertEqual(CVPixelBufferGetWidth(buffer), 1280); XCTAssertEqual(CVPixelBufferGetHeight(buffer), 720); XCTAssertNotNil(CVPixelBufferGetIOSurface(buffer))
        XCTAssertTrue(VirtualCamera.isOurs(VirtualCamera.uid.lowercased())); XCTAssertFalse(VirtualCamera.isOurs("built-in"))
    }
    func testTheaStaysInHerCornerOfTheWebcamAndMovesWhenSheTalks() {
        let context = CIContext(options: [.workingColorSpace: NSNull()]), grey = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: CGRect(x: 0, y: 0, width: 640, height: 480))
        func draw(_ mood: Mood) -> [UInt8] { var pixels = [UInt8](repeating: 0, count: 1280 * 720 * 4); context.render(FigureComposer().image(webcam: grey, pose: .still(mood)), toBitmap: &pixels, rowBytes: 5120, bounds: CGRect(x: 0, y: 0, width: 1280, height: 720), format: .RGBA8, colorSpace: nil); return pixels }
        let quiet = draw(.listening), talking = draw(.talking); var changed = 0, purple = 0
        for y in 0..<720 { for x in 0..<1280 { let i = (y * 1280 + x) * 4
            if x < 1028 || y < 720 - 282 { if abs(Int(quiet[i]) - 128) > 3 || abs(Int(talking[i]) - 128) > 3 { return XCTFail("drew over the webcam at \(x),\(y)") } }
            else { if quiet[i] != talking[i] { changed += 1 }; if Int(quiet[i + 2]) > Int(quiet[i + 1]) + 25 { purple += 1 } }
        } }
        XCTAssertGreaterThan(purple, 5000); XCTAssertGreaterThan(changed, 3000)
    }
    func testMovementFollowsHerVoiceAndNeverJumps() {
        var animator = Animator(), last = animator.step(.listening, level: 0, time: 0), t = 0.0
        for (mood, level) in [(Mood.listening, 0.0), (.talking, 0.0), (.talking, 1), (.asleep, 0), (.happy, 0), (.thinking, 0)] { for _ in 0..<60 { t += 1 / 30; let now = animator.step(mood, level: level, time: t); XCTAssertLessThan(abs(now.headY - last.headY) + abs(now.headX - last.headX), 14, "\(mood)"); last = now
            if mood == .talking, level == 0 { XCTAssertLessThan(now.mouth, 0.05, "no talking without sound") } } }
        for _ in 0..<60 { t += 1 / 30; last = animator.step(.talking, level: 1, time: t) }; XCTAssertGreaterThan(last.mouth, 0.8)
        for _ in 0..<60 { t += 1 / 30; last = animator.step(.asleep, level: 0, time: t) }; XCTAssertLessThan(last.eyes, 0.05)
    }
    func testSheStandsWherePlacedAndKeepsHerShapeAnywhereInTheRoom() {
        let size = CGSize(width: 1280, height: 720); var place = Placement(), sizes: [Double] = []
        for (x, y) in [(0.5, 0.95), (0.89, 0.88), (0.06, 0.8), (0.95, 0.6)] {
            place.x = x; place.y = y; let camera = RoomCamera(place, size: size), feet = camera.project(.zero), head = camera.project(SIMD3(0, 178, 0))
            XCTAssertEqual(feet.x, x * 1280, accuracy: 0.5); XCTAssertEqual(feet.y, y * 720, accuracy: 0.5); XCTAssertLessThan(head.y, feet.y - 40)
            // A ball must look round even at the edge of a wide lens: compare its width with its height.
            let c = SIMD3(0.0, 60, 0), toEye = simd_normalize(camera.eye - c), side = simd_normalize(simd_cross(SIMD3(0, 1, 0), toEye)), over = simd_cross(toEye, side)
            func span(_ d: SIMD3<Double>) -> Double { let a = camera.project(c + d * 52), b = camera.project(c - d * 52); return hypot(a.x - b.x, a.y - b.y) }
            XCTAssertEqual(span(side) / span(over), 1, accuracy: 0.02); XCTAssertTrue(CGRect(origin: .zero, size: size).contains(camera.crop)); sizes.append(feet.y - head.y)
        }
        XCTAssertGreaterThan(sizes[0], sizes[3], "further away is smaller")
        place.y = 0.05; XCTAssertGreaterThan(place.valid.y, place.valid.horizon + 0.2, "never above the floor")
    }
    func testAutoFitReadsTheCameraAngleOfAnyRoom() {
        // Upright posts seen by cameras at different tilts, with sloping lines and noise to distract it.
        func room(_ tilt: Double) -> [UInt8] {
            let w = RoomFinder.width, h = RoomFinder.height, context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            context.setFillColor(CGColor(gray: 0.75, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: w, height: h)); context.translateBy(x: 0, y: CGFloat(h)); context.scaleBy(x: 1, y: -1); context.setLineWidth(4); context.setStrokeColor(CGColor(gray: 0.25, alpha: 1))
            let f = Double(h) * 1.04, a = tilt * .pi / 180
            func see(_ x: Double, _ y: Double, _ z: Double) -> CGPoint { let depth = z * cos(a) - y * sin(a), up = y * cos(a) + z * sin(a); return CGPoint(x: Double(w) / 2 + x * f / depth, y: Double(h) / 2 - up * f / depth) }
            for (x, z) in [(-1.6, 3.0), (-0.9, 2.6), (0.5, 3.2), (1.3, 2.5), (1.9, 3.4), (-2.2, 3.6)] { context.move(to: see(x, -1.2, z)); context.addLine(to: see(x, 0.7, z)); context.strokePath() }
            context.setLineWidth(2); for i in 0..<5 { context.move(to: CGPoint(x: i * 130, y: 300)); context.addLine(to: CGPoint(x: i * 130 + 120, y: 230 + i * 9)); context.strokePath() }
            return Array(UnsafeBufferPointer(start: context.data!.assumingMemoryBound(to: UInt8.self), count: w * h * 4))
        }
        for tilt in [0.0, 8, 18, 30] { let expected = 0.5 - tan(tilt * .pi / 180) * 1.04; XCTAssertEqual(RoomFinder(pixels: room(tilt)).horizon() ?? 99, expected, accuracy: 0.06, "tilt \(tilt)") }
        XCTAssertNil(RoomFinder(pixels: [UInt8](repeating: 128, count: RoomFinder.width * RoomFinder.height * 4)).horizon(), "admits when it cannot tell")
    }
    func testAutoFitAvoidsPeople() {
        let w = RoomFinder.width, h = RoomFinder.height; var people = [UInt8](repeating: 0, count: w * h)
        for y in h / 4..<h { for x in 0..<w where x > w / 3 { people[y * w + x] = 255 } }
        XCTAssertLessThan(RoomFinder(pixels: [UInt8](repeating: 150, count: w * h * 4), people: people).place(Placement()).x, 0.33)
    }
    @MainActor func testDraggingHerIsNotAClick() {
        var press = FloatingThea.Press(mouse: NSPoint(x: 100, y: 100), window: NSPoint(x: 10, y: 20))
        XCTAssertNil(press.moved(to: NSPoint(x: 102, y: 101))); XCTAssertFalse(press.dragging, "a slightly shaky click is still a click")
        XCTAssertEqual(press.moved(to: NSPoint(x: 150, y: 90)), NSPoint(x: 60, y: 10)); _ = press.moved(to: NSPoint(x: 100, y: 100)); XCTAssertTrue(press.dragging, "returning to the start is still a drag")
    }
    func testLightCanBeSetByHandAndOldSettingsStillLoad() throws {
        var place = Placement(); place.lamp = .init(around: 90, high: 30); let grey = [UInt8](repeating: 140, count: RoomLight.width * RoomLight.height * 4)
        XCTAssertGreaterThan(RoomLight(pixels: grey, feet: place).toward.x, 0.8)
        let old = try JSONDecoder().decode(Placement.self, from: Data(#"{"inRoom":true,"x":0.3,"y":0.9,"height":0.6,"horizon":0.2}"#.utf8)); XCTAssertEqual(old.x, 0.3); XCTAssertTrue(old.behindPeople); XCTAssertNil(old.lamp)
        XCTAssertEqual(try JSONDecoder().decode(Placement.self, from: JSONEncoder().encode(place)), place)
    }
    func testLightComesFromTheWindow() {
        func room(_ bright: Range<Int>) -> RoomLight { var p = [UInt8](repeating: 140, count: RoomLight.width * RoomLight.height * 4); for y in 0..<RoomLight.height { for x in bright { for c in 0..<4 { p[(y * RoomLight.width + x) * 4 + c] = 255 } } }; return RoomLight(pixels: p, feet: Placement()) }
        XCTAssertLessThan(room(0..<6).toward.x, -0.4); XCTAssertGreaterThan(room(42..<48).toward.x, 0.4); XCTAssertEqual(room(0..<0).toward.x, 0, accuracy: 0.01)
    }
    @MainActor func testFloatingTheaFollowsHerSettingAndStaysReachable() {
        let name = "thea.tests." + UUID().uuidString, defaults = UserDefaults(suiteName: name)!; defer { defaults.removePersistentDomain(forName: name) }
        let floating = FloatingThea(model: AppModel(defaults: defaults), defaults: defaults) {}; XCTAssertFalse(floating.isShown, "off until chosen")
        let area = NSRect(x: 0, y: 0, width: 1000, height: 800); XCTAssertEqual(FloatingThea.keep(NSRect(x: 5000, y: -900, width: 160, height: 180), inside: area).origin, NSPoint(x: 840, y: 0))
    }
    func testSheIsNeverStillInAnyMood() {
        for mood in [Mood.asleep, .listening, .thinking, .talking, .happy] {
            var animator = Animator(), t = 100.0, last = animator.step(mood, level: 0, time: t), quietest = Double.infinity
            for _ in 0..<90 { t += 1 / 30; last = animator.step(mood, level: 0, time: t) }
            for _ in 0..<60 { var moved = 0.0; for _ in 0..<30 { t += 1 / 30; let now = animator.step(mood, level: 0, time: t)
                moved += abs(now.headX - last.headX) + abs(now.headY - last.headY) + abs(now.tilt - last.tilt) * 0.5 + abs(now.lift - last.lift) + abs(now.sway - last.sway) + abs(now.tall - last.tall) * 52
                XCTAssertLessThan(abs(now.headX) + abs(now.sway), 40); XCTAssertLessThan(now.lift - now.headY, 60, "stays in frame"); last = now }; quietest = min(quietest, moved) }
            XCTAssertGreaterThan(quietest, 6, "\(mood) must visibly move in every second, even in silence")
        }
    }
    @MainActor func testSheLooksAsleepUnlessSheCanHear() {
        let model = AppModel(); XCTAssertEqual(model.mood, .asleep)
        model.online = true; XCTAssertEqual(model.mood, .asleep, "not on a call"); XCTAssertEqual(model.icon, .idle)
        model.state = .listening; XCTAssertEqual(model.mood, .listening); model.state = .speaking; XCTAssertEqual(model.mood, .talking); XCTAssertEqual(model.icon, .live)
        model.muted = true; XCTAssertEqual(model.mood, .asleep); XCTAssertEqual(model.icon, .muted)
    }
    @MainActor func testBuiltInTailscaleStaysOffUntilAskedAndReadsLinesWhole() async throws {
        let defaults = UserDefaults(suiteName: "tailnet-test")!; defaults.removePersistentDomain(forName: "tailnet-test")
        let net = Tailnet(defaults: defaults); net.resume(); XCTAssertEqual(net.status.state, "stopped"); XCTAssertFalse(net.wanted)
        XCTAssertEqual(Tailnet.parse(#"{"state":"running","address":"a.ts.net","servers":["thea.a.ts.net"]}"#).servers, ["thea.a.ts.net"]); XCTAssertEqual(Tailnet.parse("nonsense").state, "stopped")
        var request = URLRequest(url: URL(string: "https://thea.a.ts.net/health")!, timeoutInterval: 2); request.httpMethod = "GET"
        do { _ = try await Tailnet.open(request); XCTFail("must not work before signing in") } catch { XCTAssertEqual(error.localizedDescription, "Tailscale is not connected.") }
        var lines = Lines(); let bytes = Data("data: é one\r\ndata: tw".utf8)
        XCTAssertEqual(lines.add(bytes.prefix(7)), []); XCTAssertEqual(lines.add(bytes.dropFirst(7)), ["data: é one"]); XCTAssertEqual(lines.add(Data("o\n\n".utf8)), ["data: two", ""])
    }
}

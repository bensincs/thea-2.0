import CoreImage
import Metal
import TheaFigure
import SwiftUI
import XCTest
@testable import TheaKit

final class TheaKitTests: XCTestCase {
    private func job(_ state: String, question: String? = nil, updated: Int = 1797943287393) -> String {
        #"{"id":"j1","title":"Export","repo":"/tmp","prompt":"Do it","state":"\#(state)","taskId":3,"updated":\#(updated),"update":"Working","approvalRequired":false\#(question.map { #","question":{"id":"q1","text":"\#($0)","kind":"question"}"# } ?? "")}"#
    }
    private func event(_ type: String, _ data: String) -> ServerUpdate { API.parse(#"data: {"type":"\#(type)","data":\#(data),"id":7}"#)! }

    func testParsesServerEventsAndIgnoresNoise() {
        for noise in ["", ": heartbeat", "id: 4", "event: update", "data: not json"] { XCTAssertNil(API.parse(noise)) }
        guard case .voice(let voice) = event("voice", #"{"state":"listening","session":"s","reconnect":true}"#) else { return XCTFail() }
        XCTAssertEqual(voice.state, .listening); XCTAssertEqual(voice.reconnect, true)
        guard case .job(let value) = event("job", job("needs_you", question: "Which?")) else { return XCTFail() }
        XCTAssertEqual(value.updated, 1797943287393, "approval revisions must survive exactly"); XCTAssertEqual(value.column, .needsYou); XCTAssertFalse(value.canApprove)
        guard case .other = event("release", "{}") else { return XCTFail("unknown updates must not break the stream") }
    }
    @MainActor func testTurnsUpdateInPlaceAndStayBounded() {
        let model = AppModel()
        for index in 0..<60 { model.receive(event("turn", #"{"id":"\#(index)","session":"s","speaker":"user","text":"a","time":1,"complete":false}"#)) }
        XCTAssertEqual(model.turns.count, 50)
        model.receive(event("turn", #"{"id":"59","session":"s","speaker":"user","text":"done","time":1,"complete":true}"#))
        XCTAssertEqual(model.turns.count, 50); XCTAssertEqual(model.turns.last?.text, "done")
    }
    @MainActor func testNotifiesOnceForFinishedAndOnlyForQuestionsTheaLeavesOpen() async throws {
        let model = AppModel(); var notices: [Notice] = []
        model.notify = { notices.append($0) }; model.attentionDelay = .milliseconds(60)
        model.receive(event("job", job("running")))
        model.receive(event("job", job("needs_you", question: "Which?"))); model.receive(event("job", job("running")))
        try await Task.sleep(for: .milliseconds(150)); XCTAssertEqual(notices, [], "Thea answered it herself")
        model.receive(event("job", job("needs_you", question: "Which one?")))
        for _ in 0..<100 where notices.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        try await Task.sleep(for: .milliseconds(150)); XCTAssertEqual(notices.map(\.body), ["Which one?"])
        model.receive(event("job", job("done"))); model.receive(event("job", job("done", updated: 2)))
        XCTAssertEqual(notices.count, 2); XCTAssertEqual(notices.last?.title, "Finished: Export")
    }
    @MainActor func testSharingWaitsForACallAndNeverStartsCapture() async {
        let model = AppModel(); var feeds = 0
        model.voice.makeFeed = { _ in feeds += 1; return CameraFeed() }
        await model.voice.toggleShare(.camera)
        XCTAssertEqual(feeds, 0); XCTAssertNotNil(model.share.message); XCTAssertFalse(model.inCall)
    }
    @MainActor func testMicrophoneDenialReportsAndLeavesNoCall() async {
        let model = AppModel(api: API(base: URL(string: "http://127.0.0.1:9")!))
        model.voice.requestMicrophone = { false }
        await model.voice.connect()
        XCTAssertNil(model.voice.session); XCTAssertEqual(model.state, .error); XCTAssertTrue(model.message?.contains("Microphone") == true)
    }
    @MainActor func testShowsACallOnAnotherDeviceAndNeverTakesItWithoutAsking() {
        let model = AppModel(defaults: UserDefaults(suiteName: "elsewhere-test")!); var asked = 0; model.onElsewhere = { asked += 1 }; model.online = true
        model.receive(event("voice", #"{"state":"speaking","session":"p","device":"iphone"}"#))
        XCTAssertEqual(model.label, "Live on your iPhone"); XCTAssertEqual(model.mood, .talking); XCTAssertEqual(model.moodHere, .asleep, "her webcam must not look attentive"); XCTAssertEqual(model.icon, .elsewhere); XCTAssertFalse(model.inCall)
        model.talk(); XCTAssertEqual(asked, 1); XCTAssertNil(model.voice.session, "talking here must not take the call"); XCTAssertTrue(model.canMoveHere)
        model.receive(event("voice", #"{"state":"listening","session":"p","device":"iphone","muted":true}"#)); XCTAssertEqual(model.mood, .asleep); XCTAssertTrue(model.elsewhereHint.hasPrefix("Muted there"))
        model.receive(event("voice", #"{"state":"listening","session":"p","device":"iphone","meeting":true}"#)); XCTAssertFalse(model.canMoveHere)
        model.receive(event("voice", #"{"state":"listening","session":"q"}"#)); XCTAssertEqual(model.label, "Live on another device")
        model.online = false; XCTAssertNil(model.elsewhere, "old news is not shown as live"); XCTAssertEqual(model.label, "Reconnecting"); model.online = true
        model.receive(event("voice", #"{"state":"off","session":"q"}"#)); XCTAssertNil(model.elsewhere); XCTAssertEqual(model.label, "Ready")
    }
    @MainActor func testShowsDueRemindersAndAShortcutNeverTakesACallFromAnotherDevice() async throws {
        let model = AppModel(defaults: UserDefaults(suiteName: "reminder-test")!); var notices: [Notice] = []; model.notify = { notices.append($0) }
        model.receive(event("reminder", #"{"id":"1:2","text":"Reminder: Call the dentist"}"#)); XCTAssertEqual(notices.map(\.body), ["Reminder: Call the dentist"])
        model.online = true; model.receive(event("voice", #"{"state":"listening","session":"p","device":"mac"}"#))
        model.talkWhenReady(); try await Task.sleep(for: .milliseconds(80)); XCTAssertNil(model.voice.session); XCTAssertEqual(model.state, .off)
    }
    func testTodaySaysWhatMattersFirst() {
        guard case .job(let asking) = event("job", job("needs_you", question: "Which copy?")), case .job(let running) = event("job", job("running")) else { return XCTFail() }; XCTAssertEqual(asking.outline, "Which copy?"); XCTAssertEqual(running.outline, "Working")
        XCTAssertEqual(TodayPage.greeting(9, name: "Priya"), "Good morning, Priya"); XCTAssertEqual(TodayPage.greeting(2, name: nil), "Still up?"); XCTAssertEqual(TodayPage.greeting(20, name: nil), "Good evening")
        XCTAssertEqual(TodayPage.summary(waiting: 0, active: 0, next: nil), "Nothing needs you right now."); XCTAssertEqual(TodayPage.summary(waiting: 1, active: 2, next: "tomorrow"), "1 thing needs you · 2 jobs under way"); XCTAssertEqual(TodayPage.summary(waiting: 0, active: 0, next: "Thursday"), "Next reminder Thursday")
    }
    @MainActor func testHerLookFollowsTheServerButNotWhileItIsBeingChangedHere() {
        let defaults = UserDefaults(suiteName: "style-test")!; defaults.removePersistentDomain(forName: "style-test"); defer { Appearance.shared.look = .standard }
        let model = AppModel(defaults: defaults), news = event("style", ##"{"look":{"color":"#2FD3C4","head":0.8},"banner":{"text":"Hi","color":"#E5484D","size":1,"shape":"pill","icon":false}}"##)
        model.receive(news); XCTAssertEqual(model.style.look.color, "#2FD3C4"); XCTAssertEqual(Figure.look.head, 0.8); XCTAssertEqual(model.camera.banner.shape, .pill)
        XCTAssertEqual(AppModel(defaults: defaults).style.look.color, "#2FD3C4", "known before connecting next time")
        model.restyle { $0.look.color = "#FF5C8A" }; model.receive(news); XCTAssertEqual(model.style.look.color, "#FF5C8A", "an echo must not undo a change being made")
    }
    func testTheIconWearsTheClosestColour() {
        for (name, color) in Look.colors { XCTAssertEqual(Look(color: color).nearest, name) }
        for (color, name) in [("#0B5D1E", "Green"), ("#1746A2", "Blue"), ("#FFFFFF", "White"), ("#000000", "Black"), ("#C2185B", "Pink"), ("#5B2BE0", "Violet"), ("#FFE27A", "Yellow"), ("nonsense", "Violet")] { XCTAssertEqual(Look(color: color).nearest, name, color) }
        func corner(_ style: Figure.IconStyle) -> Int { let made = Figure.appIcon(64, full: true, look: Look(color: "#2FD3C4"), style: style)!, c = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!; c.draw(made.cropping(to: CGRect(x: 2, y: 2, width: 1, height: 1))!, in: CGRect(x: 0, y: 0, width: 1, height: 1)); let p = c.data!.assumingMemoryBound(to: UInt8.self); return Int(p[0]) + Int(p[1]) + Int(p[2]) }
        XCTAssertGreaterThan(corner(.light), 560); XCTAssertLessThan(corner(.dark), 200)
    }
    func testLookKeepsHerHeightAndHerOriginalColour() {
        for head in [0.4, 0.635, 1.2] { let look = Look(head: head); XCTAssertEqual(look.body + look.skull, 85, accuracy: 0.001); XCTAssertEqual(look.skull / look.body, head, accuracy: 0.001) }
        XCTAssertEqual(Look().body, 52, accuracy: 0.05); XCTAssertEqual(Look(color: "nonsense", head: 9).valid, Look(head: 1.2)); XCTAssertEqual(Look.hex(Look.rgb("#2FD3C4")!), "#2FD3C4")
        for color in ["#FFFFFF", "#FFC53D", "#2FD3C4", "#000000", "#23262F", "#FF5C8A", "#0000FF"] {
            func light(_ c: SIMD3<Double>) -> Double { 0.2126 * pow(c.x, 2.2) + 0.7152 * pow(c.y, 2.2) + 0.0722 * pow(c.z, 2.2) }
            let look = Look(color: color); XCTAssertGreaterThan(1.05 / (light(look.accent) + 0.05), 4.4, "white words on \(color)"); XCTAssertGreaterThan((light(look.accent) + 0.05) / 0.056, 1.9, "\(color) shows on the window"); XCTAssertGreaterThan((light(look.pale) + 0.05) / 0.056, 7, "\(color) words")
        }
        let white = Look(color: "#2FD3C4").paint(SIMD3(1, 1, 1)); XCTAssertEqual(white.min(), 1, accuracy: 0.001, "highlights stay white")
        XCTAssertEqual(Banner.ink(on: "#FFB020"), .black); XCTAssertEqual(Banner.ink(on: "#16181F"), .white)
        var long = Banner(); long.text = String(repeating: "word ", count: 24); long.size = 1.8; XCTAssertEqual(long.image()?.width, 1280); XCTAssertLessThan(long.image()!.height, 110)
    }
    @MainActor func testCaptionsShowOnlyHerOwnWordsFromThisMacsCall() {
        func turn(_ session: String, _ speaker: String) -> Turn { guard case .turn(let turn) = event("turn", #"{"id":"1","session":"\#(session)","speaker":"\#(speaker)","text":"Private","time":1,"complete":false}"#) else { fatalError() }; return turn }
        XCTAssertTrue(AppModel.canCaption(turn("call", "assistant"), call: "call"))
        for (session, speaker, call) in [("call", "user", "call"), ("whatsapp:1@s.whatsapp.net", "assistant", "call"), ("phone", "assistant", "call"), ("text:x", "assistant", nil)] as [(String, String, String?)] { XCTAssertFalse(AppModel.canCaption(turn(session, speaker), call: call), session) }
        XCTAssertFalse(AppModel(defaults: UserDefaults(suiteName: "caption-test")!).camera.captionsOn, "off until chosen")
    }
    func testCaptionsStayInThePictureAndOffHerFace() throws {
        let long = String(repeating: "Something rather long is being said here. ", count: 12), frame = CGRect(origin: .zero, size: FigureComposer.size)
        for place in Caption.Place.allCases { for x in stride(from: 0.03, through: 0.97, by: 0.094) { for height in [0.25, 0.5, 1.1] { for text in ["Yes.", long] {
            var spot = Placement(); spot.x = x; spot.y = 0.93; spot.height = height; let caption = try XCTUnwrap(Caption(text, place: place, placement: spot, look: .standard, clear: 56)), box = CGRect(x: caption.corner.x, y: caption.corner.y, width: CGFloat(caption.image.width), height: CGFloat(caption.image.height)), head = Caption.head(spot.valid, look: .standard)
            XCTAssertTrue(frame.contains(box), "\(x) \(height)"); XCTAssertGreaterThan(box.minY, 56); XCTAssertLessThan(box.height, 130)
            if place == .bubble { XCTAssertFalse(box.insetBy(dx: 8, dy: 0).contains(head.center), "covers her face at \(x) \(height)") }
        } } } }
    }
    @MainActor func testWordsCanBeReadInLightAndDark() {
        func light(_ color: Color, _ name: NSAppearance.Name) -> Double {
            var c = NSColor.black; NSAppearance(named: name)!.performAsCurrentDrawingAppearance { c = NSColor(color).usingColorSpace(.sRGB)! }
            let r = pow(Double(c.redComponent), 2.2), g = pow(Double(c.greenComponent), 2.2), b = pow(Double(c.blueComponent), 2.2); return 0.2126 * r + 0.7152 * g + 0.0722 * b
        }
        func contrast(_ a: Color, _ b: Color, _ name: NSAppearance.Name) -> Double { let x = light(a, name), y = light(b, name); return (max(x, y) + 0.05) / (min(x, y) + 0.05) }
        let before = Appearance.shared.look, page: Color = TheaKit.ink, group: Color = TheaKit.panel, bar: Color = TheaKit.side; defer { Appearance.shared.look = before }
        let words: [(String, Color)] = [("caution", TheaKit.caution), ("good", TheaKit.good), ("stop", TheaKit.stop)]
        for name in [NSAppearance.Name.aqua, NSAppearance.Name.darkAqua] {
            for (what, color) in words { XCTAssertGreaterThan(contrast(color, group, name), 4.5, what + name.rawValue); XCTAssertGreaterThan(contrast(color, page, name), 4.4, what + name.rawValue) }
            for look in ["#A082FF", "#FFC53D", "#2FD3C4", "#E9ECF5", "#23262F", "#FF5C8A"] {
                Appearance.shared.look = Look(color: look); let hers: Color = TheaKit.pale
                XCTAssertGreaterThan(contrast(hers, group, name), 4.4, look + name.rawValue); XCTAssertGreaterThan(contrast(hers, bar, name), 3.8, look + name.rawValue)
            }
        }
        XCTAssertGreaterThan(light(group, .aqua), 0.9); XCTAssertLessThan(light(group, .darkAqua), 0.05)
        Theme.apply(.light); XCTAssertEqual(NSApplication.shared.appearance?.name, .aqua); Theme.apply(.dark); XCTAssertEqual(NSApplication.shared.appearance?.name, .darkAqua); Theme.apply(.system); XCTAssertNil(NSApplication.shared.appearance, "follows the Mac")
    }
    func testConversationIsDividedIntoDays() {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "Asia/Dubai")!; let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 9))!, hour = 3600.0
        func day(_ date: Date?, _ before: Date?, first: Bool = false) -> String? { ConversationPage.day(date, after: before, first: first, now: now, calendar: calendar) }
        XCTAssertEqual(day(now, nil, first: true), "Today"); XCTAssertNil(day(now, now - hour)); XCTAssertEqual(day(now, now - 10 * hour), "Today", "crossed midnight"); XCTAssertEqual(day(now - 24 * hour, now - 72 * hour), "Yesterday"); XCTAssertNotNil(day(now - 100 * hour, nil, first: true)); XCTAssertNil(day(nil, nil, first: true), "an older server sends no time")
    }
    @MainActor func testThingsInThePictureAreChosenAndMovedByHand() {
        let defaults = UserDefaults(suiteName: "stage-test")!; defaults.removePersistentDomain(forName: "stage-test"); let camera = TheaCamera(speech: SpeechLevel(), defaults: defaults)
        func middle(_ element: TheaCamera.Element) -> CGPoint { let area = camera.frame(of: element)!; return CGPoint(x: area.midX, y: area.midY) }
        XCTAssertEqual(camera.element(at: middle(.thea)), .thea); XCTAssertNil(camera.element(at: CGPoint(x: 300, y: 300)), "empty room"); XCTAssertNil(camera.frame(of: .banner), "off")
        let her = camera.frame(of: .thea)!; camera.move(to: CGPoint(x: 0.5, y: 0.9)); XCTAssertEqual(camera.placement.x, 0.5, accuracy: 0.001); XCTAssertLessThan(camera.frame(of: .thea)!.midX, her.midX - 200, "the outline follows")
        camera.bannerOn = true; XCTAssertEqual(camera.element(at: CGPoint(x: 300, y: 10)), .banner); camera.chosen = .banner; XCTAssertNil(camera.position, "a strip along the top does not move")
        var sign = Banner(); sign.shape = .sign; camera.banner = sign; XCTAssertNotNil(camera.position); camera.move(to: CGPoint(x: 0.3, y: 0.3)); XCTAssertEqual(camera.signSpot.x, 0.3, accuracy: 0.001); XCTAssertEqual(camera.element(at: middle(.banner)), .banner)
        camera.chosen = .captions; camera.captionsOn = true; XCTAssertNil(camera.frame(of: .captions), "no example unless the page is open"); XCTAssertFalse(camera.previewing, "choosing never turns the webcam on")
        camera.chosen = .thea; camera.placement.inRoom = false; XCTAssertNil(camera.position); XCTAssertGreaterThan(camera.frame(of: .thea)!.minX, 1000, "in the corner")
    }
    @MainActor func testOneSwitchPutsTheWhiteboardInThePicture() {
        let model = AppModel(defaults: UserDefaults(suiteName: "whiteboard-test")!); model.receive(event("whiteboard", #"{"on":false,"content":{"html":"<p>Plan</p>"}}"#)); XCTAssertEqual(model.whiteboard.content?.html, "<p>Plan</p>"); XCTAssertNil(model.camera.annotation)
        model.receive(event("whiteboard", #"{"on":true,"content":{"html":"<p>Plan</p>"}}"#)); XCTAssertEqual(model.camera.annotation?.html, "<p>Plan</p>", "on is showing, in a meeting or not")
        model.receive(event("whiteboard", #"{"on":true}"#)); XCTAssertEqual(model.camera.annotation?.html, "", "an empty board is still a board"); model.receive(event("whiteboard", #"{"on":false}"#)); XCTAssertNil(model.camera.annotation)
        guard case .turn(let guest) = event("turn", #"{"id":"1","session":"s","speaker":"guest","text":"Hi","time":1,"complete":true}"#) else { return XCTFail() }; XCTAssertEqual(guest.speaker, "guest")
    }
    @MainActor func testTheWhiteboardIsWhiteAndRunsAndLoadsNothing() async throws {
        let page = AnnotationPage(), hostile = Annotation(html: "<div style='height:200px;background:#00ff00'></div><script>document.getElementById('thea').innerHTML=''</script><img src='https://example.com/x.png' onerror=\"document.body.style.background='red'\">"), drawn = await page.draw(hostile, on: .board), image = try XCTUnwrap(drawn)
        func pixel(_ x: Double, _ y: Double) -> [UInt8] { let c = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!; c.draw(image.cropping(to: CGRect(x: Double(image.width) * x, y: Double(image.height) * y, width: 1, height: 1))!, in: CGRect(x: 0, y: 0, width: 1, height: 1)); return Array(UnsafeBufferPointer(start: c.data!.assumingMemoryBound(to: UInt8.self), count: 4)) }
        XCTAssertGreaterThan(pixel(0.5, 0.2)[1], 200, "its script did not run"); XCTAssertLessThan(pixel(0.5, 0.2)[0], 120); XCTAssertEqual(pixel(0.5, 0.9), [255, 255, 255, 255], "always white"); XCTAssertEqual(Double(image.height) / Double(image.width), 0.6, accuracy: 0.01)
        let sketch = Annotation(html: "<svg class='sketch' viewBox='0 0 160 90'><rect class='pad' x='70' y='35' width='20' height='20'/></svg>"), glass = await page.draw(sketch, on: .glass), clear = try XCTUnwrap(glass); XCTAssertEqual(Double(clear.width) / Double(clear.height), 1280.0 / 720, accuracy: 0.01, "the whole picture is the canvas")
        func alpha(_ x: Double, _ y: Double) -> UInt8 { let one = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!; one.draw(clear.cropping(to: CGRect(x: Double(clear.width) * x, y: Double(clear.height) * y, width: 1, height: 1))!, in: CGRect(x: 0, y: 0, width: 1, height: 1)); return one.data!.assumingMemoryBound(to: UInt8.self)[3] }
        XCTAssertEqual(alpha(0.1, 0.1), 0, "the camera shows through"); XCTAssertGreaterThan(alpha(0.5, 0.5), 200)
    }
    func testWallItemsKeepTheirPlaceTurnWithTheWallAndGoBehindPeople() throws {
        let face = try XCTUnwrap(Banner().sign()); var spot = WallSpot(x: 0.5, y: 0.5), level = Placement(), down = Placement(); level.horizon = 0.5; down.horizon = -0.2; func corners(_ p: Placement) -> [CGPoint] { WallItem(face: face, kind: .sign, spot: spot, width: 0.25).corners(p) }
        let flat = corners(level); XCTAssertEqual((flat[0].x + flat[1].x) / 2, 640, accuracy: 1); XCTAssertEqual(flat[0].x, flat[3].x, accuracy: 0.5, "a level camera sees a plain rectangle"); XCTAssertEqual(flat[1].x - flat[0].x, 320, accuracy: 1)
        spot.turn = 40; let turned = corners(level); XCTAssertGreaterThan(turned[3].y - turned[0].y, turned[2].y - turned[1].y, "the far side is shorter")
        spot.turn = 0; let above = corners(down); XCTAssertGreaterThan(above[1].x - above[0].x, above[2].x - above[3].x, "looking down, uprights lean apart toward the top")
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("No GPU") }
        let context = CIContext(), wall = CIImage(color: CIColor(red: 0.8, green: 0.8, blue: 0.8)).cropped(to: CGRect(x: 0, y: 0, width: 1280, height: 720)), half = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 256, height: 288)).composited(over: CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 512, height: 288)))
        var hidden = Placement(), red = Banner(); hidden.inRoom = false; red.icon = false; red.color = "#E00000"; let light = FigureComposer().light(in: wall, placement: hidden, context: context), layer = try XCTUnwrap(WallPainter().layer(WallItem(face: try XCTUnwrap(red.sign()), kind: .sign, spot: spot, width: 0.25), placement: hidden, light: light)); var p = [UInt8](repeating: 0, count: 8)
        let picture = FigureComposer().image(webcam: wall, pose: .still(.listening), placement: hidden, light: light, people: half, items: [(layer, .back)]); for (n, x) in [505, 775].enumerated() { context.render(picture, toBitmap: &p[n * 4], rowBytes: 4, bounds: CGRect(x: x, y: 360, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) }
        XCTAssertLessThan(abs(Int(p[0]) - Int(p[2])), 14, "someone in front of it covers it"); XCTAssertGreaterThan(Int(p[4]) - Int(p[6]), 60, "elsewhere it shows")
        // Over the body but behind the head: only the face stays clear.
        let everyone = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 512, height: 288)), sheet = CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(to: CGRect(x: 0, y: 0, width: 1280, height: 720)), over = FigureComposer().image(webcam: wall, pose: .still(.listening), placement: hidden, light: light, people: everyone, faces: [CGRect(x: 560, y: 400, width: 160, height: 160)], items: [(sheet, .head)])
        for (n, y) in [500, 120].enumerated() { context.render(over, toBitmap: &p[n * 4], rowBytes: 4, bounds: CGRect(x: 640, y: y, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) }
        XCTAssertGreaterThan(p[0], 180, "the face shows"); XCTAssertLessThan(p[4], 40, "the sketch goes over the body")
        XCTAssertEqual(try JSONDecoder().decode(Banner.Shape.self, from: Data("\"hologram\"".utf8)), .bar, "newer shapes never break an older app")
    }
}

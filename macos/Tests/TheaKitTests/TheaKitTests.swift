import TheaFigure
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
}

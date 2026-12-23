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
}

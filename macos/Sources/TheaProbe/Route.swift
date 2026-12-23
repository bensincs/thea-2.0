import AVFoundation
import ProbeAudio
import TheaKit

/// Plays into, or listens to, one named Core Audio device.
private func deviceID(_ name: String) throws -> AudioDeviceID {
    var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain), size: UInt32 = 0
    AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size)
    var ids = [AudioDeviceID](repeating: 0, count: Int(size) / 4); AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids)
    for id in ids {
        var nameAddress = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain), length = UInt32(MemoryLayout<Unmanaged<CFString>?>.size), value: Unmanaged<CFString>?
        if AudioObjectGetPropertyData(id, &nameAddress, 0, nil, &length, &value) == 0, value?.takeRetainedValue() as String? == name { return id }
    }
    throw FeedError("No device named \(name)")
}
@MainActor private final class Mouth {
    private let end: ProbeEndpoint
    init(_ name: String) throws { guard let end = ProbeEndpoint(device: try deviceID(name), input: false) else { throw FeedError("Cannot play to \(name)") }; self.end = end }
    func tone(_ frequency: Double) { end.tone = frequency }
    func say(_ path: String) throws { end.speak(try Data(contentsOf: URL(fileURLWithPath: path))) }
    func quiet() { end.tone = 0 }
    func close() { end.close() }
}
@MainActor private final class Ear {
    private let end: ProbeEndpoint; private var kept: [Float] = []
    init(_ name: String) throws { guard let end = ProbeEndpoint(device: try deviceID(name), input: true) else { throw FeedError("Cannot record from \(name)") }; self.end = end }
    private var heard: [Float] { if let new = end.take() { kept += new.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) } }; return kept }
    func clear() { _ = end.take(); kept = [] }
    /// Averages short windows: the router bends speed slightly between clocks, so one long window would cancel itself out.
    func loudness(_ frequency: Double) -> Double {
        let s = heard, size = Int(end.rate / 20); guard s.count > size * 2 else { return -1 }
        let windows = stride(from: 0, to: s.count - size, by: size).map { start -> Double in var a = 0.0, b = 0.0; for i in 0..<size { let t = Double(i) * frequency * 2 * .pi / end.rate; a += Double(s[start + i]) * cos(t); b += Double(s[start + i]) * sin(t) }; return (a * a + b * b).squareRoot() * 2 / Double(size) }
        return windows.reduce(0, +) / Double(windows.count)
    }
    var peak: Float { heard.map(abs).max() ?? -1 }
    /// 10 ms stretches of silence inside a continuous tone.
    var gaps: Int { let s = heard; return stride(from: 0, to: max(0, s.count - 480), by: 480).filter { i in s[i..<i + 480].allSatisfy { abs($0) < 0.001 } }.count }
    func close() { end.close() }
}

@MainActor func route(api: API, dir: String) async throws {
    guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { throw FeedError("No microphone permission in this terminal; not asking for it.") }
    let suite = "thea.probe.route", defaults = UserDefaults(suiteName: suite)!; defer { defaults.removePersistentDomain(forName: suite) }
    let audio = DeviceAudio(defaults: defaults); audio.update()
    guard let microphone = audio.microphones.first(where: { $0.name == "BlackHole 16ch" }), let speaker = audio.speakers.first(where: { $0.name == "BlackHole 2ch" }) else { throw FeedError("Needs BlackHole 2ch and 16ch as stand-ins.") }
    audio.microphone = microphone.id; audio.speaker = speaker.id; audio.setVirtualDevices(true); audio.start()
    var failures = 0
    func check(_ name: String, _ passed: Bool, _ detail: String) { print(passed ? "ok  " : "BAD ", name, "—", detail); if !passed { failures += 1 } }
    func number(_ value: Double) -> String { String(format: "%.3f", value) }

    let mic = try Mouth("BlackHole 16ch"), meeting = try Mouth("Thea Speaker"), teams = try Ear("Thea Mic"), headphones = try Ear("BlackHole 2ch")
    mic.tone(440); meeting.tone(1000); try await Task.sleep(for: .seconds(3))
    check("router starts when an app uses the devices", audio.running, audio.error ?? "running")
    teams.clear(); headphones.clear(); try await Task.sleep(for: .seconds(12))
    check("Thea Mic carries the microphone", teams.loudness(440) > 0.15, number(teams.loudness(440)))
    check("Thea Mic does not echo the meeting", (0..<0.005).contains(teams.loudness(1000)), number(teams.loudness(1000)))
    check("speaker plays the meeting", headphones.loudness(1000) > 0.15, number(headphones.loudness(1000)))
    check("speaker does not play your own microphone", (0..<0.005).contains(headphones.loudness(440)), number(headphones.loudness(440)))
    check("no dropouts in 12 seconds", teams.gaps == 0 && headphones.gaps == 0 && teams.peak > 0 && headphones.peak > 0, "\(teams.gaps) and \(headphones.gaps)")
    mic.quiet(); meeting.quiet()

    let model = AppModel(api: api, audio: audio, defaults: defaults); model.start()
    for _ in 0..<80 where !model.online { try await Task.sleep(for: .milliseconds(100)) }
    await model.voice.connect()
    for _ in 0..<200 where !model.voice.started { try await Task.sleep(for: .milliseconds(100)) }
    check("call connects through the chosen devices", model.voice.started, model.message ?? "started")
    try await Task.sleep(for: .seconds(12)) // Let any queued spoken updates finish.
    func ask(_ from: Mouth, _ file: String, _ words: [String]) async throws -> String {
        teams.clear(); headphones.clear(); let count = model.turns.count
        try from.say(dir + "/\(file).pcm"); var text = ""
        for _ in 0..<80 { try await Task.sleep(for: .milliseconds(250)); text = model.turns.dropFirst(count).filter { $0.speaker == "assistant" }.map(\.text).joined(separator: " ").lowercased(); if words.contains(where: text.contains) { break } }
        try await Task.sleep(for: .seconds(3)); return text
    }
    var said = try await ask(mic, "two", ["four", "4"])
    check("Thea hears the chosen microphone", said.contains("four") || said.contains("4"), said)
    check("you hear Thea", headphones.peak > 0.02, number(Double(headphones.peak)))
    said = try await ask(meeting, "three", ["six", "6"])
    check("Thea hears the other app", said.contains("six") || said.contains("6"), said)
    check("the other app hears Thea", teams.peak > 0.02, number(Double(teams.peak)))
    // Meeting mode with both sides arriving through real devices.
    check("meeting mode turned on by itself", model.meeting, "\(model.meeting)")
    said = try await ask(meeting, "chat", ["zzz"]); check("she ignores talk that is not for her", said.isEmpty && teams.peak < 0.005, said.isEmpty ? "silent" : said)
    said = try await ask(meeting, "jobs", ["himself", "needs to", "two"]); check("others cannot reach the backend", !said.contains("two") && !said.isEmpty, said)
    said = try await ask(mic, "jobs", ["two", "himself"]); check("you can", said.contains("two"), said)
    audio.othersHearThea = false
    said = try await ask(meeting, "five", ["ten", "10"])
    check("hiding Thea silences her for others only", (0..<0.005).contains(teams.peak) && headphones.peak > 0.02, "others \(number(Double(teams.peak))), you \(number(Double(headphones.peak)))")
    await model.voice.stop(); [mic, meeting].forEach { $0.close() }; [teams, headphones].forEach { $0.close() }
    try await Task.sleep(for: .seconds(2)); check("everything stops afterwards", !audio.running && !audio.usedByApp, "running \(audio.running)")
    if failures > 0 { throw FeedError("\(failures) routing checks failed") }
}

/// Opens and closes everything repeatedly, looking for a path that sometimes fails to start.
@MainActor func soak(rounds: Int) async throws {
    let suite = "thea.probe.soak", defaults = UserDefaults(suiteName: suite)!; defer { defaults.removePersistentDomain(forName: suite) }
    let audio = DeviceAudio(defaults: defaults); audio.update()
    audio.microphone = audio.microphones.first { $0.name == "BlackHole 16ch" }!.id; audio.speaker = audio.speakers.first { $0.name == "BlackHole 2ch" }!.id
    audio.setVirtualDevices(true); audio.start()
    var bad = 0
    for round in 1...rounds {
        let mic = try Mouth("BlackHole 16ch"), meeting = try Mouth("Thea Speaker"), direct = try Ear("BlackHole 16ch"), teams = try Ear("Thea Mic"), headphones = try Ear("BlackHole 2ch")
        mic.tone(440); meeting.tone(1000); try await Task.sleep(for: .seconds(2.5)); [direct, teams, headphones].forEach { $0.clear() }; try await Task.sleep(for: .seconds(1.5))
        let values = [("mic stand-in", direct.loudness(440)), ("Thea Mic", teams.loudness(440)), ("speaker", headphones.loudness(1000))]
        let good = values[1].1 > 0.15 && values[2].1 > 0.15; if !good { bad += 1 }
        print(round, good ? "ok " : "BAD", values.map { "\($0.0) \(String(format: "%.3f", $0.1))" }.joined(separator: ", "), "| router mic level", audio.microphoneLevel, "running", audio.running, audio.error ?? "")
        [mic, meeting].forEach { $0.close() }; [direct, teams, headphones].forEach { $0.close() }
        try await Task.sleep(for: .seconds(1.2))
    }
    print("\(bad) of \(rounds) rounds failed")
}

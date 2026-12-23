import XCTest
import TheaAudio
@testable import TheaKit

final class AudioTests: XCTestCase {
    /// Runs two clocks against each other and returns what came out after settling.
    private func run(source: Double, drift: Double = 0, seconds: Double, tone: Double = 440, writeBlock: UInt32 = 512) -> (samples: [Float], gaps: Int) {
        let ring = TheaRingCreate()!; defer { TheaRingFree(ring) }
        TheaRingConfigure(ring, source)
        var phase = 0.0, writeAt = 0.0, readAt = 0.0, out: [Float] = [], gaps = 0
        let writeEvery = Double(writeBlock) / (source * (1 + drift)), readEvery = 480.0 / 48000
        while readAt < seconds {
            if writeAt <= readAt {
                let block = (0..<writeBlock).map { _ -> Float in phase += tone / source; return Float(sin(phase * 2 * .pi)) * 0.5 }
                TheaRingWrite(ring, block, writeBlock); writeAt += writeEvery
            } else {
                var block = [Float](repeating: 0, count: 480); TheaRingMix(ring, &block, 480, 1); readAt += readEvery
                if readAt > 1 { out += block; if block.contains(where: { $0 != 0 }) == false || block.suffix(20).allSatisfy({ $0 == 0 }) { gaps += 1 } }
            }
        }
        return (out, gaps)
    }
    /// Devices deliver audio in small chunks.
    private func write(_ ring: OpaquePointer, _ value: Float, _ count: Int) { for _ in 0..<(count / 480) { TheaRingWrite(ring, [Float](repeating: value, count: 480), 480) } }
    private func pitch(_ samples: [Float]) -> Double { var crossings = 0; for i in 1..<samples.count where samples[i - 1] < 0 && samples[i] >= 0 { crossings += 1 }; return Double(crossings) / (Double(samples.count) / 48000) }

    func testAudioStaysContinuousAcrossRatesAndDriftingClocks() {
        for source in [16000.0, 24000, 44100, 48000, 96000] {
            let result = run(source: source, seconds: 10)
            XCTAssertEqual(result.gaps, 0, "gaps at \(source)"); XCTAssertEqual(pitch(result.samples), 440, accuracy: 2, "pitch at \(source)")
            XCTAssertEqual(result.samples.max()!, 0.5, accuracy: 0.02)
        }
        // Ten minutes with clocks 200 ppm apart, far worse than real hardware.
        for drift in [-0.0002, 0.0002] { XCTAssertEqual(run(source: 48000, drift: drift, seconds: 600).gaps, 0, "drift \(drift)") }
    }
    func testStoppedSourceIsSilentAndRecoveryIsRecent() {
        let ring = TheaRingCreate()!; defer { TheaRingFree(ring) }
        var out = [Float](repeating: 0, count: 480)
        TheaRingMix(ring, &out, 480, 1); XCTAssertEqual(out.max(), 0)
        write(ring, 0.1, 4800); TheaRingMix(ring, &out, 480, 1); XCTAssertEqual(out[0], 0.1, accuracy: 0.001)
        // Nobody read for a second: skip the old audio.
        write(ring, 0.1, 48000); write(ring, 0.4, 4800)
        out = [Float](repeating: 0, count: 480); TheaRingMix(ring, &out, 480, 1); XCTAssertEqual(out[0], 0.4, accuracy: 0.001)
        for _ in 0..<20 { out = [Float](repeating: 0, count: 480); TheaRingMix(ring, &out, 480, 1) }
        XCTAssertEqual(out.max(), 0, "a stopped source must not repeat")
        write(ring, 0.4, 9600)
        out = [Float](repeating: 0, count: 480); TheaRingMix(ring, &out, 480, 0); XCTAssertEqual(out.max(), 0, "muted means silent")
    }
    func testVirtualDevicesAreNeverUsedAsRealOnes() {
        let devices = [AudioDevice(id: "dev.bensinclair.thea.mic", name: "Thea Mic", device: 1), AudioDevice(id: "teams", name: "Microsoft Teams Audio", device: 2), AudioDevice(id: "usb", name: "USB Mic", device: 3), AudioDevice(id: "built-in", name: "MacBook Pro Microphone", device: 4)]
        let real = DeviceAudio.real(devices); XCTAssertEqual(real.map(\.id), ["usb", "built-in"])
        XCTAssertEqual(DeviceAudio.choose("usb", from: real, systemDefault: 4)?.id, "usb")
        XCTAssertEqual(DeviceAudio.choose("", from: real, systemDefault: 3)?.id, "usb")
        XCTAssertEqual(DeviceAudio.choose("unplugged", from: real, systemDefault: 1)?.id, "built-in", "the Mac's default may itself be a Thea device")
    }
    func testInstallerPathCannotEscapeItsQuotes() { XCTAssertEqual(DeviceAudio.quote("/a b/it's; rm"), "'/a b/it'\\''s; rm'") }
    @MainActor func testDevicesStayOffUntilChosen() {
        let name = "thea.tests." + UUID().uuidString, defaults = UserDefaults(suiteName: name)!; defer { defaults.removePersistentDomain(forName: name) }
        let audio = DeviceAudio(defaults: defaults); audio.update()
        XCTAssertFalse(audio.running); XCTAssertNil(audio.callFactory())
        audio.microphone = "usb"; XCTAssertEqual(DeviceAudio(defaults: defaults).microphone, "usb")
    }
    func testChosenDevicesApplyToEveryCallAndDefaultsFollowTheMac() {
        XCTAssertFalse(DeviceAudio.routesCall(virtual: false, microphone: "", speaker: ""))
        XCTAssertTrue(DeviceAudio.routesCall(virtual: false, microphone: "usb", speaker: "")); XCTAssertTrue(DeviceAudio.routesCall(virtual: false, microphone: "", speaker: "usb")); XCTAssertTrue(DeviceAudio.routesCall(virtual: true, microphone: "", speaker: ""))
    }
}

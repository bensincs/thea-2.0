import AppKit
import CoreImage
import SwiftUI
import TheaFigure
import TheaKit

/// Frames with a see-through background, kept exactly.
private final class ClearReel {
    private let encoder = Process(), pipe = Pipe(), size: CGSize
    init(_ path: String, _ size: CGSize) throws {
        self.size = size; encoder.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/ffmpeg")
        encoder.arguments = ["-y", "-v", "error", "-f", "rawvideo", "-pix_fmt", "bgra", "-s", "\(Int(size.width))x\(Int(size.height))", "-r", "30", "-i", "-", "-vf", "unpremultiply=inplace=1", "-c:v", "ffv1", "-pix_fmt", "bgra", path]; encoder.standardInput = pipe; try encoder.run()
    }
    func add(_ picture: CGImage) {
        let w = Int(size.width), h = Int(size.height), context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        context.draw(picture, in: CGRect(origin: .zero, size: size)); pipe.fileHandleForWriting.write(Data(bytes: context.data!, count: w * h * 4))
    }
    func close() throws { try pipe.fileHandleForWriting.close(); encoder.waitUntilExit(); if encoder.terminationStatus != 0 { throw FeedError("ffmpeg failed") } }
}

/// TheaProbe site URL FOLDER ROOM [her|windows|room]: what theaagent.app shows. See demos/site.sh.
@MainActor func siteFilm(api: API, args: [String]) async throws {
    let dir = args[3], wanted = Set(args.dropFirst(5)); func want(_ name: String) -> Bool { wanted.isEmpty || wanted.contains(name) }
    try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)

    if want("her") {
        // Time runs forwards, then back, slowing at each end, so the loop has no seam.
        var animator = Animator(), poses: [Pose] = []; let half = 8.0, rate = 120.0
        for i in -240..<Int(half * rate) + 2 { let t = Double(i) / rate, pose = animator.step(t > 4.6 && t < 6.9 ? .happy : .listening, level: 0, time: t); if i >= 0 { poses.append(pose) } }
        let size = CGSize(width: 1040, height: 1170), reel = try ClearReel(dir + "/her.mkv", size), frames = Int(half * 2 * 30)
        for frame in 0..<frames { let t = half * (1 - cos(2 * .pi * Double(frame) / Double(frames))) / 2; guard let picture = Figure.image(poses[Int(t * rate)], width: Int(size.width), height: Int(size.height), look: .standard) else { throw FeedError("No picture") }; reel.add(picture) }
        try reel.close()
        // The tab's icon: eyes open, shut, and to each side.
        for (name, change) in [("open", { (_: inout Pose) in }), ("shut", { $0.eyes = 0.06 }), ("left", { $0.lookX = -1; $0.headX = -0.4 }), ("right", { $0.lookX = 1; $0.headX = 0.4 })] as [(String, (inout Pose) -> Void)] {
            var pose = Pose.still(.listening); change(&pose); let picture = Figure.image(pose, width: 480, height: 540, shadow: false, look: .standard)!
            try NSBitmapImageRep(cgImage: picture).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir + "/icon-\(name).png"))
        }
        print("her")
    }
    if want("room"), let room = CIImage(contentsOf: URL(fileURLWithPath: args[4])) {
        let composer = FigureComposer(), context = CIContext(), size = FigureComposer.size, small = try half(composer.fit(room)), people = FigureComposer.people(in: small), faces = FigureComposer.faces(in: small); Stage.canvas = size
        var place = composer.fitted(Placement(), webcam: room, people: people, context: context).placement; print("fitted", place)
        if let x = ProcessInfo.processInfo.environment["AT"]?.split(separator: ",").compactMap({ Double($0) }), x.count == 3 { place.x = x[0]; place.y = x[1]; place.height = x[2]; place = place.valid }
        // The window is on the left, so shadows fall to the right.
        let window = Placement.Lamp(around: -62, high: 34); place.shadow = 1; place.lamp = window
        var hung = WallSpot(x: 0.635, y: 0.232); hung.lamp = window; hung.shadow = 0.9
        let light = composer.light(in: room, placement: place, context: context), page = AnnotationPage(), model = AppModel(api: api, defaults: UserDefaults(suiteName: "thea-film")!); model.start()
        cue("board", launch(cards: true)); try await Task.sleep(for: .seconds(4)); guard let content = model.whiteboard.content, let sheet = await page.draw(content, on: .board) else { throw FeedError("The board is empty.") }
        let wall = WallPainter().layer(WallItem(face: sheet, kind: .whiteboard, spot: hung, width: 0.34), placement: place, light: light)!
        // As soft and as grainy as the room behind her, which the lens leaves slightly out of focus.
        let soft = FigureComposer.grainy(wall.applyingGaussianBlur(sigma: 1.1).cropped(to: CGRect(origin: .zero, size: size)), frame: 3)
        let still = ProcessInfo.processInfo.environment["STILL"] != nil, words = "We open on the ninth.".split(separator: " "), seconds = 13.0; var animator = Animator(); for i in 0..<90 { _ = animator.step(.listening, level: 0, time: Double(i) / 30 - 3) }
        let reel = try Reel(dir + "/room.mp4"), all = CGRect(origin: .zero, size: size)
        for frame in 0..<(still ? 1 : Int(seconds * 30)) {
            let t = still ? 7.0 : Double(frame) / 30, shown = Stage.ease((t - 1.6) / 0.7) * (1 - Stage.ease((t - 12.2) / 0.7)), talking = t > 3.2 && t < 5.2
            let layer = soft.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: shown, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: shown, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: shown, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: shown)])
            let level = talking ? abs(sin(t * 9.1)) * (0.35 + 0.4 * abs(sin(t * 2.7))) : 0, pose = animator.step(talking ? .talking : t > 5.2 && t < 7.4 ? .happy : .listening, level: level, time: t)
            var picture = composer.image(webcam: room, pose: pose, placement: place, light: light, people: people, faces: faces, items: shown > 0 ? [(layer: layer, depth: .back)] : [])
            if t > 3.3, t < 8.6 { let count = min(words.count, Int((t - 3.3) / 1.6 * Double(words.count)) + 1); if let caption = Caption(words.prefix(count).joined(separator: " "), place: .bubble, placement: place, look: .standard) { picture = CIImage(cgImage: caption.image)
                // Bigger, about the point that touches her: captions are sized for a smaller picture than this.
                .transformed(by: CGAffineTransform(translationX: -CGFloat(caption.image.width), y: -CGFloat(caption.image.height) / 2).concatenating(CGAffineTransform(scaleX: 1.45, y: 1.45)).concatenating(CGAffineTransform(translationX: caption.corner.x + CGFloat(caption.image.width), y: size.height - caption.corner.y - CGFloat(caption.image.height) / 2))).composited(over: picture) } }
            let drawn = context.createCGImage(picture, from: all, format: .BGRA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)!
            if still { try NSBitmapImageRep(cgImage: drawn).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir + "/room.png")) } else { reel.add(drawn) }
        }
        if still { return }; try reel.close(); print("room")
    }
    if wanted.contains("versions") {
        let model = AppModel(api: api, defaults: UserDefaults(suiteName: "thea-film")!); NSApplication.shared.appearance = NSAppearance(named: .darkAqua); model.start(); try await Task.sleep(for: .seconds(4))
        let page = Stage(MainWindow(model: model, page: .updates), size: CGSize(width: 1000, height: 760), spot: .zero, dir: dir)
        for (name, state) in [("ready", "{}"), ("busy", "{\"state\":\"preparing\"}"), ("failed", "{\"state\":\"failed\",\"message\":\"0.5.0 did not start, so 0.4.0 was put back. Nothing was lost.\"}")] {
            var ask = URLRequest(url: URL(string: "http://127.0.0.1:4384/update")!); ask.httpMethod = "POST"; ask.httpBody = Data(state.utf8); _ = try await URLSession.shared.data(for: ask); try await Task.sleep(for: .seconds(17)); try page.still("updates-" + name, ruler: false)
        }
    }
    if wanted.contains("signin") {
        // Pictures of the accounts list and its steps. Only ones that show a code: others would open a browser here.
        let model = AppModel(api: api, defaults: UserDefaults(suiteName: "thea-film")!); NSApplication.shared.appearance = NSAppearance(named: .darkAqua); model.start(); try await Task.sleep(for: .seconds(4))
        let page = Stage(MainWindow(model: model, page: .server), size: CGSize(width: 1180, height: 1000), spot: .zero, dir: dir); try await Task.sleep(for: .seconds(3)); page.jump(300); try await Task.sleep(for: .seconds(1)); try page.still("accounts", ruler: false); page.close()
        for (id, name, way) in [("openai-codex", "OpenAI Codex", "account"), ("github-copilot", "GitHub Copilot", "account"), ("openrouter", "OpenRouter", "key")] {
            let provider = try JSONDecoder().decode(Accounts.Provider.self, from: JSONSerialization.data(withJSONObject: ["id": id, "name": name, "ways": [way]]))
            let sheet = Stage(SignInSheet(model: model, provider: provider, way: way) {}.background(Color(nsColor: .windowBackgroundColor)), size: CGSize(width: 440, height: 250), spot: .zero, dir: dir); try await Task.sleep(for: .seconds(4)); try sheet.still("signin-" + id, ruler: false); sheet.close()
        }
        return
    }
    if want("windows") {
        let model = AppModel(api: api, defaults: UserDefaults(suiteName: "thea-film")!), size = CGSize(width: 1180, height: 700), k = 2.0; Stage.canvas = CGSize(width: size.width * k, height: size.height * k); Animator.pace = Stage.pace
        NSApplication.shared.appearance = NSAppearance(named: .darkAqua); model.start(); let end = Date().addingTimeInterval(12); while !(model.online && !model.jobs.isEmpty && model.identity != nil) { if Date() > end { throw FeedError("No connection") }; try await Task.sleep(for: .milliseconds(100)) }
        func film(_ page: MainWindow.Page, _ name: String, _ seconds: Double, _ script: (Stage) -> Void) async throws {
            let stage = Stage(MainWindow(model: model, page: page), size: size, spot: CGRect(origin: .zero, size: Stage.canvas), dir: dir); try await Task.sleep(for: .seconds(2)); stage.hideScrollers()
            // The real window's own buttons, which are not part of its contents.
            stage.front = { context in for (i, colour) in [(1.0, 0.37, 0.34), (1.0, 0.74, 0.18), (0.16, 0.78, 0.25)].enumerated() { context.setFillColor(CGColor(srgbRed: colour.0, green: colour.1, blue: colour.2, alpha: 1)); context.fillEllipse(in: CGRect(x: (14 + Double(i) * 20) * k, y: 14 * k, width: 12 * k, height: 12 * k)) } }
            try await stage.shoot(name, seconds, script); stage.close()
        }
        model.previewCall(true, meeting: false)
        try await film(.today, "jobs", 11) { $0.run(0) {}; $0.click(1.4, 600, 208); $0.type(1.9, "Leave them out"); $0.click(3.7, 990, 208); $0.glide(5.2, 700, 330); $0.run(6.4) { cue("progress", ["text": "Checked 47 of 52 pages. Fixed the broken link on the about page."]) } }
        cue("board", launch(cards: false)); try await Task.sleep(for: .seconds(2))
        try await film(.whiteboard, "whiteboard", 10) { $0.run(3) { cue("board", launch(cards: true)) } }
    }
}
/// A small copy to look for people in.
private func half(_ picture: CIImage) throws -> CVPixelBuffer {
    var made: CVPixelBuffer?; CVPixelBufferCreate(nil, 640, 360, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made); guard let made else { throw FeedError("No buffer") }
    CIContext().render(picture.transformed(by: CGAffineTransform(scaleX: 640 / picture.extent.width, y: 640 / picture.extent.width)), to: made); return made
}
/// One plan, before and after "add gift cards".
private func launch(cards: Bool) -> [String: Any] {
    var boxes: [[String: Any]] = [["id": "shop", "label": "New website", "icon": "globe", "color": "blue"], ["id": "photos", "label": "Photos", "icon": "camera", "color": "teal"], ["id": "prices", "label": "Prices", "icon": "tag", "color": "orange"], ["id": "check", "label": "Tom checks", "shape": "diamond", "color": "yellow"], ["id": "live", "label": "Open 9 January", "icon": "rocket", "color": "green"]]
    var arrows: [[String: Any]] = [["from": "shop", "to": "photos"], ["from": "shop", "to": "prices"], ["from": "photos", "to": "check"], ["from": "prices", "to": "check"], ["from": "check", "to": "live", "label": "yes"]]
    if cards { boxes.insert(["id": "cards", "label": "Gift cards", "icon": "gift", "color": "violet"], at: 3); arrows += [["from": "shop", "to": "cards"], ["from": "cards", "to": "check"]] }
    return ["title": "Opening the new shop", "boxes": boxes, "arrows": arrows]
}

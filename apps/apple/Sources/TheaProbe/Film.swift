import AppKit
import CoreImage
import SwiftUI
import TheaFigure
import TheaKit

/// The app itself in a window nobody sees, worked by a scripted pointer and filmed onto a 1920 by 1080 stage.
/// Everything happens at a third of the speed and plays back at full speed, because drawing a window takes longer than a frame.
@MainActor final class Stage {
    nonisolated(unsafe) static var canvas = CGSize(width: 1920, height: 1080); static let fps = 30.0, pace = 0.3
    let window: FrontWindow, host: NSView, size: CGSize, spot: CGRect, dir: String
    var dark = true
    private var pointer = CGPoint(x: -80, y: -80), pressed = -9.0, camera = (x: Stage.canvas.width / 2, y: Stage.canvas.height / 2, zoom: 1.0)
    private var moves: [(at: Double, run: @MainActor (Double) -> Void, length: Double, done: Bool)] = [], glides: [(from: Double, to: Double, target: CGPoint)] = [], start: CGPoint?
    private var focus: [(at: Double, length: Double, rect: CGRect?)] = []
    /// `spot` is where the window stands on the stage.
    init(_ view: some View, size: CGSize, spot: CGRect, dir: String) {
        self.size = size; self.spot = spot; self.dir = dir
        host = NSHostingView(rootView: view.frame(width: size.width, height: size.height)); host.frame = NSRect(origin: .zero, size: size)
        window = FrontWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false); window.contentView = host
        window.setFrameOrigin(NSPoint(x: -20000, y: -20000)); window.orderFrontRegardless()
    }
    func hideScrollers() { func every(_ view: NSView) { if let view = view as? NSScrollView { view.hasVerticalScroller = false }; view.subviews.forEach(every) }; every(host) }
    func close() { window.orderOut(nil); window.contentView = nil }

    // What happens, in seconds of finished film and points of the window from its top left.
    func run(_ at: Double, _ action: @escaping @MainActor () -> Void) { moves.append((at, { _ in action() }, 0, false)) }
    func over(_ at: Double, _ length: Double, _ action: @escaping @MainActor (Double) -> Void) { moves.append((at, action, length, false)) }
    func glide(_ at: Double, _ x: Double, _ y: Double, over length: Double = 0.7) { glides.append((at - length, at, CGPoint(x: x, y: y))) }
    func click(_ at: Double, _ x: Double, _ y: Double) { glide(at, x, y); run(at) { self.pressed = at; self.mouse(.leftMouseDown, x, y) }; run(at + 0.09) { self.mouse(.leftMouseUp, x, y) } }
    func type(_ at: Double, _ text: String, each: Double = 0.055) { for (i, letter) in text.enumerated() { run(at + Double(i) * each) { (self.window.firstResponder as? NSTextView)?.insertText(String(letter), replacementRange: NSRange(location: NSNotFound, length: 0)) } } }
    /// Puts the cursor at the end of the biggest text box.
    func edit() { func find(_ view: NSView) -> [NSTextView] { (view as? NSTextView).map { [$0] } ?? view.subviews.flatMap(find) }; if let box = find(host).max(by: { $0.frame.height < $1.frame.height }) { window.makeFirstResponder(box); box.moveToEndOfDocument(nil) } }
    func jump(_ y: Double) { if let view = scroller { view.contentView.scroll(to: NSPoint(x: 0, y: min(max(0, (view.documentView?.frame.height ?? 0) - view.contentView.bounds.height), y))); view.reflectScrolledClipView(view.contentView) } }
    /// Looks like a click, for buttons that would do something real, such as starting a call.
    func feign(_ at: Double, _ x: Double, _ y: Double) { glide(at, x, y); run(at) { self.pressed = at } }
    func enter(_ at: Double) { run(at) { (self.window.firstResponder as? NSTextView)?.insertNewline(nil) } }
    func drag(_ at: Double, from: CGPoint, to: CGPoint, over length: Double = 1.4) {
        glide(at, from.x, from.y); run(at) { self.pressed = at; self.mouse(.leftMouseDown, from.x, from.y) }; glides.append((at + 0.1, at + 0.1 + length, to))
        over(at + 0.1, length) { k in let e = Self.ease(k); self.pressed = at + 0.1 + length * k; self.mouse(.leftMouseDragged, from.x + (to.x - from.x) * e, from.y + (to.y - from.y) * e) }; run(at + 0.15 + length) { self.mouse(.leftMouseUp, to.x, to.y) }
    }
    func scroll(_ at: Double, to y: Double, over length: Double = 1.2) { var from = 0.0; run(at) { from = Double(self.scroller?.contentView.bounds.minY ?? 0) }; over(at + 0.001, length) { k in guard let view = self.scroller else { return }; let most = max(0, (view.documentView?.frame.height ?? 0) - view.contentView.bounds.height); view.contentView.scroll(to: NSPoint(x: 0, y: min(most, from + (y - from) * Self.ease(k)))); view.reflectScrolledClipView(view.contentView) } }
    /// Moves in on part of the window; nil goes back to all of it.
    func look(_ at: Double, _ rect: CGRect?, over length: Double = 1.1) { focus.append((at, length, rect)) }

    private var scroller: NSScrollView? { func find(_ view: NSView) -> [NSScrollView] { (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(find) }; return find(host).max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height } }
    private func mouse(_ kind: NSEvent.EventType, _ x: Double, _ y: Double) { NSEvent.mouseEvent(with: kind, location: NSPoint(x: x, y: size.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: kind == .leftMouseUp ? 0 : 1).map(window.sendEvent) }
    static func ease(_ t: Double) -> Double { let k = min(1, max(0, t)); return k * k * (3 - 2 * k) }

    func shoot(_ name: String, _ seconds: Double, _ script: (Stage) -> Void = { _ in }) async throws {
        moves = []; glides = []; focus = []; pressed = -9; script(self); moves.sort { $0.at < $1.at }; glides.sort { $0.from < $1.from }; focus.sort { $0.at < $1.at }
        let reel = try Reel(dir + "/\(name).mp4"), total = Int(seconds * Self.fps), began = Date(), origin = pointer; var drawn = 0, slow = 0.0, camerasFrom = camera
        var last: CGImage?
        for frame in 0..<total {
            let t = Double(frame) / Self.fps, due = began.addingTimeInterval(t / Self.pace), late = -due.timeIntervalSinceNow
            for i in moves.indices where !moves[i].done && moves[i].at <= t { let k = moves[i].length > 0 ? min(1, (t - moves[i].at) / moves[i].length) : 1; moves[i].run(k); if k >= 1 { moves[i].done = true } }
            if late < 0 { try await Task.sleep(for: .seconds(-late)) } else { await Task.yield(); if late > 0.05 / Self.pace, let last { reel.add(last); continue } }
            var from = origin; for glide in glides { if t >= glide.to { from = glide.target } else if t > glide.from { let k = Self.ease((t - glide.from) / (glide.to - glide.from)); from = CGPoint(x: from.x + (glide.target.x - from.x) * k, y: from.y + (glide.target.y - from.y) * k); break } else { break } }; pointer = from
            for (i, move) in focus.enumerated() where t >= move.at { if i > 0 || t - move.at < 1 / Self.fps { if t - move.at < 1 / Self.fps { camerasFrom = camera } }; let want = aim(move.rect), k = Self.ease((t - move.at) / move.length); if i == focus.lastIndex(where: { $0.at <= t }) { camera = (camerasFrom.x + (want.x - camerasFrom.x) * k, camerasFrom.y + (want.y - camerasFrom.y) * k, camerasFrom.zoom + (want.zoom - camerasFrom.zoom) * k) } }
            let clock = Date(), picture = draw(t); slow += -clock.timeIntervalSinceNow; reel.add(picture); last = picture; drawn += 1
        }
        try reel.close(); print("\(name): \(total) frames, \(drawn) drawn, \(Int(slow / Double(max(1, drawn)) * 1000)) ms each")
    }
    private func aim(_ rect: CGRect?) -> (x: Double, y: Double, zoom: Double) {
        guard let rect else { return (Self.canvas.width / 2, Self.canvas.height / 2, 1) }; let k = spot.width / size.width, zoom = min(2.6, min(1720 / (rect.width * k), 820 / (rect.height * k))); if zoom <= 1 { return (Self.canvas.width / 2, Self.canvas.height / 2, 1) }
        return (spot.minX + rect.midX * k, spot.minY + rect.midY * k + 60 / zoom, zoom)
    }
    /// A still of the window with a ruler, for writing scripts.
    func still(_ name: String, ruler: Bool = true) throws {
        let picture = window(CGRect(origin: .zero, size: size), scale: 2)!, w = Int(size.width) * 2, h = Int(size.height) * 2, context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
        context.draw(picture, in: CGRect(x: 0, y: 0, width: w, height: h))
        if ruler { for x in stride(from: 0, to: Int(size.width), by: 50) { context.setFillColor(CGColor(srgbRed: 1, green: 0.2, blue: 0.4, alpha: x % 100 == 0 ? 0.5 : 0.2)); context.fill(CGRect(x: x * 2, y: 0, width: 1, height: h)) }; for y in stride(from: 0, to: Int(size.height), by: 50) { context.setFillColor(CGColor(srgbRed: 1, green: 0.2, blue: 0.4, alpha: y % 100 == 0 ? 0.5 : 0.2)); context.fill(CGRect(x: 0, y: h - y * 2, width: w, height: 1)) } }
        try NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir + "/\(name).png"))
    }
    private func window(_ part: CGRect, scale: Double) -> CGImage? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: max(1, Int(part.width * scale)), pixelsHigh: max(1, Int(part.height * scale)), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)?.retagging(with: .sRGB) else { return nil }
        rep.size = part.size; host.layoutSubtreeIfNeeded(); host.cacheDisplay(in: NSRect(x: part.minX, y: host.isFlipped ? part.minY : size.height - part.maxY, width: part.width, height: part.height), to: rep); return rep.cgImage
    }
    static func backdrop(_ dark: Bool) -> CGImage {
        let context = Reel.context(), colors = dark ? [CGColor(srgbRed: 0.16, green: 0.13, blue: 0.3, alpha: 1), CGColor(srgbRed: 0.04, green: 0.04, blue: 0.09, alpha: 1)] : [CGColor(srgbRed: 0.87, green: 0.84, blue: 0.98, alpha: 1), CGColor(srgbRed: 0.7, green: 0.74, blue: 0.9, alpha: 1)]
        context.drawLinearGradient(CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: [0, 1])!, start: CGPoint(x: 300, y: 1080), end: CGPoint(x: 1500, y: 0), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]); return context.makeImage()!
    }
    private var behind: (dark: Bool, picture: CGImage)?
    var overlay: ((CGContext) -> Void)?
    /// Drawn over the window, which moves with it.
    var front: ((CGContext) -> Void)?
    private func draw(_ t: Double) -> CGImage {
        let k = spot.width / size.width, shape = CGPath(roundedRect: spot, cornerWidth: 12 * k, cornerHeight: 12 * k, transform: nil)
        // The backdrop and the window's shadow are drawn once: blurring them for every frame is slow.
        if behind?.dark != dark {
            let set = Reel.context(); set.draw(Self.backdrop(dark), in: CGRect(origin: .zero, size: Self.canvas)); set.translateBy(x: 0, y: Self.canvas.height); set.scaleBy(x: 1, y: -1); overlay?(set)
            set.setShadow(offset: CGSize(width: 0, height: -26), blur: 60, color: CGColor(gray: 0, alpha: dark ? 0.6 : 0.35)); set.addPath(shape); set.setFillColor(CGColor(gray: dark ? 0.07 : 0.95, alpha: 1)); set.fillPath(); behind = (dark, set.makeImage()!)
        }
        // Points down from here; the camera decides what part of the stage is seen.
        let context = Reel.context(); context.translateBy(x: 0, y: Self.canvas.height); context.scaleBy(x: 1, y: -1); context.translateBy(x: Self.canvas.width / 2, y: Self.canvas.height / 2); context.scaleBy(x: camera.zoom, y: camera.zoom); context.translateBy(x: -camera.x, y: -camera.y)
        context.interpolationQuality = camera.zoom == 1 ? .none : .low; context.saveGState(); context.translateBy(x: 0, y: Self.canvas.height); context.scaleBy(x: 1, y: -1); context.draw(behind!.picture, in: CGRect(origin: .zero, size: Self.canvas)); context.restoreGState(); context.interpolationQuality = .none
        let seen = CGRect(x: camera.x - Self.canvas.width / 2 / camera.zoom, y: camera.y - Self.canvas.height / 2 / camera.zoom, width: Self.canvas.width / camera.zoom, height: Self.canvas.height / camera.zoom).intersection(spot)
        if !seen.isNull {
            let part = CGRect(x: (seen.minX - spot.minX) / k, y: (seen.minY - spot.minY) / k, width: seen.width / k, height: seen.height / k)
            if let picture = window(part, scale: k * camera.zoom) { context.saveGState(); context.addPath(shape); context.clip(); context.translateBy(x: seen.minX, y: seen.maxY); context.scaleBy(x: 1, y: -1); context.draw(picture, in: CGRect(origin: .zero, size: seen.size)); context.restoreGState() }
        }
        context.addPath(shape); context.setStrokeColor(CGColor(gray: dark ? 1 : 0, alpha: 0.12)); context.setLineWidth(1.5); context.strokePath()
        front?(context)
        let tip = CGPoint(x: spot.minX + pointer.x * k, y: spot.minY + pointer.y * k), since = t - pressed
        if since >= 0, since < 0.5 { let r = 10 + since * 70; context.setStrokeColor(CGColor(srgbRed: 0.72, green: 0.6, blue: 1, alpha: 1 - since * 2)); context.setLineWidth(5); context.strokeEllipse(in: CGRect(x: tip.x - r, y: tip.y - r, width: r * 2, height: r * 2)) }
        if pointer.x > -40 { Self.arrow(context, tip, 1.7 / camera.zoom.squareRoot()) }
        return context.makeImage()!
    }
    static func arrow(_ context: CGContext, _ tip: CGPoint, _ s: Double) {
        context.saveGState(); context.translateBy(x: tip.x, y: tip.y); context.scaleBy(x: s, y: s); context.setShadow(offset: CGSize(width: 0, height: -2), blur: 5, color: CGColor(gray: 0, alpha: 0.5))
        context.addLines(between: [CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 20), CGPoint(x: 4.6, y: 15.8), CGPoint(x: 7.8, y: 23), CGPoint(x: 11, y: 21.6), CGPoint(x: 7.8, y: 14.6), CGPoint(x: 14, y: 14.2)]); context.closePath(); context.setFillColor(CGColor(gray: 0, alpha: 1)); context.setStrokeColor(CGColor(gray: 1, alpha: 1)); context.setLineWidth(1.6); context.setLineJoin(.round); context.drawPath(using: .fillStroke); context.restoreGState()
    }
}
/// Frames straight into ffmpeg.
final class Reel {
    private let encoder = Process(), pipe = Pipe(), path: String
    init(_ path: String) throws {
        self.path = path; encoder.executableURL = URL(fileURLWithPath: ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"].first { FileManager.default.fileExists(atPath: $0) } ?? "/usr/bin/ffmpeg")
        encoder.arguments = ["-y", "-v", "error", "-f", "rawvideo", "-pix_fmt", "bgra", "-s", "\(Int(Stage.canvas.width))x\(Int(Stage.canvas.height))", "-r", "30", "-i", "-", "-c:v", "libx264", "-preset", "veryfast", "-crf", "15", "-pix_fmt", "yuv420p", "-colorspace", "bt709", "-color_primaries", "bt709", "-color_trc", "bt709", "-vf", "scale=out_color_matrix=bt709", path]
        encoder.standardInput = pipe; try encoder.run()
    }
    static func context() -> CGContext { CGContext(data: nil, width: Int(Stage.canvas.width), height: Int(Stage.canvas.height), bitsPerComponent: 8, bytesPerRow: Int(Stage.canvas.width) * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)! }
    func add(_ picture: CGImage) {
        let row = Int(Stage.canvas.width) * 4, size = row * Int(Stage.canvas.height)
        if picture.bytesPerRow == row, picture.bitmapInfo.contains(.byteOrder32Little), let data = picture.dataProvider?.data as Data?, data.count == size { pipe.fileHandleForWriting.write(data); return }
        let context = Self.context(); context.draw(picture, in: CGRect(origin: .zero, size: Stage.canvas)); pipe.fileHandleForWriting.write(Data(bytes: context.data!, count: size))
    }
    func close() throws { try pipe.fileHandleForWriting.close(); encoder.waitUntilExit(); if encoder.terminationStatus != 0 { throw FeedError("ffmpeg failed for \(path)") } }
}

/// Asks the film set (demos/fixture.ts) to change something.
@MainActor func cue(_ name: String, _ data: [String: Any] = [:]) { Task { var request = URLRequest(url: URL(string: "http://127.0.0.1:4384/\(name)")!); request.httpMethod = "POST"; request.httpBody = try? JSONSerialization.data(withJSONObject: data); _ = try? await URLSession.shared.data(for: request) } }

@MainActor func film(api: API, args: [String]) async throws {
    // TheaProbe film URL DIRECTORY stills | scene...
    let dir = args[3], wanted = Set(args.dropFirst(4)); try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true); 
    let model = AppModel(api: api, defaults: UserDefaults(suiteName: "thea-film")!); Animator.pace = Stage.pace
    func wait(_ what: String, _ done: () -> Bool) async throws { let end = Date().addingTimeInterval(12); while !done() { if Date() > end { throw FeedError("Timed out: \(what)") }; try await Task.sleep(for: .milliseconds(100)) } }
    model.start(); try await wait("connection") { model.online && !model.jobs.isEmpty }; try await wait("details") { model.identity != nil && model.whatsapp != nil }; await model.loadConfig()
    let size = CGSize(width: 1180, height: 720), spot = CGRect(x: 205, y: 26, width: 1510, height: 1510 * 720.0 / 1180)
    if wanted.contains("marks") {
        NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
        for page in [MainWindow.Page.today, .appearance, .memory, .server] { let stage = Stage(MainWindow(model: model, page: page), size: size, spot: spot, dir: dir); try await Task.sleep(for: .seconds(1)); stage.jump(9999); try await Task.sleep(for: .milliseconds(400)); try stage.still("end-\(page.rawValue)"); stage.close() }
        for (fine, name) in [(false, "closed"), (true, "open")] { UserDefaults.standard.set(fine, forKey: "camera.fineTuning"); for chosen in TheaCamera.Element.allCases { model.camera.chosen = chosen; let stage = Stage(MainWindow(model: model, page: .camera), size: CGSize(width: 1180, height: 880), spot: spot, dir: dir); try await Task.sleep(for: .seconds(1.2)); if fine { stage.jump(9999); try await Task.sleep(for: .milliseconds(300)) }; try stage.still("cam-\(name)-\(chosen.rawValue)"); stage.close(); if fine { break } } }
        UserDefaults.standard.set(false, forKey: "camera.fineTuning"); return
    }
    if wanted.contains("stills") || wanted.contains("pictures") {
        let ruler = wanted.contains("stills")
        if !ruler { model.previewCall(true, meeting: false); try NSBitmapImageRep(cgImage: Figure.image(.still(.happy), width: 480, height: 540, look: .standard)!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir + "/thea.png")) }
        for dark in [true, false] { NSApplication.shared.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); if ruler, !dark { break }
            for page in MainWindow.Page.allCases { let stage = Stage(MainWindow(model: model, page: page), size: size, spot: spot, dir: dir); try await Task.sleep(for: .milliseconds(page == .camera ? 2500 : 900)); try stage.still("\(dark ? "dark" : "light")-\(page.rawValue)", ruler: ruler); stage.close() } }
        return
    }
    try await scenes(model: model, dir: dir, wanted: wanted, size: size, spot: spot)
}

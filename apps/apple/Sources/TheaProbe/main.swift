import AppKit
import AVFoundation
import Combine
import CoreImage
import ProbeAudio
import SwiftUI
import TheaFigure
import TheaKit
import WebRTC

/// Synthetic picture; no camera, screen or microphone is opened by this tool.
@MainActor final class CardFeed: VideoFeed {
    private var pump: FramePump?
    let lines: [String]
    init(_ lines: [String]) { self.lines = lines }
    func start(into source: RTCVideoSource, ended: @escaping @MainActor () -> Void) async throws {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 1280, 720, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        guard let buffer else { throw FeedError("No buffer") }
        CVPixelBufferLockBaseAddress(buffer, [])
        let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: 1280, height: 720, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        NSColor.white.setFill(); NSRect(x: 0, y: 0, width: 1280, height: 720).fill()
        for (index, line) in lines.enumerated() { (line as NSString).draw(at: NSPoint(x: 90, y: 420 - index * 170), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 96), .foregroundColor: NSColor.black]) }
        NSGraphicsContext.restoreGraphicsState(); CVPixelBufferUnlockBaseAddress(buffer, [])
        let pump = FramePump(source: source); self.pump = pump; pump.show(buffer); pump.start()
    }
    func stop() { pump?.stop(); pump = nil }
}

/// Looks like the front window, so switches and buttons are in colour.
final class FrontWindow: NSWindow {
    override var isKeyWindow: Bool { true }; override var isMainWindow: Bool { true }; override var canBecomeKey: Bool { true }
    @objc(_hasActiveAppearance) dynamic func active() -> Bool { true }; @objc(_hasKeyAppearance) dynamic func key() -> Bool { true }; @objc(_hasActiveControls) dynamic func controls() -> Bool { true }
}
@MainActor func render(_ view: some View, size: NSSize?, dark: Bool = true, to path: String) async throws {
    let host = NSHostingView(rootView: view)
    host.frame = NSRect(origin: .zero, size: size ?? host.fittingSize)
    let window = FrontWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); window.contentView = host
    try await Task.sleep(for: .milliseconds(600)); host.layoutSubtreeIfNeeded()
    guard let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
    host.cacheDisplay(in: host.bounds, to: image)
    try image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
}

@MainActor func run() async throws {
    let args = CommandLine.arguments
    if args.count >= 2, args[1] == "devices" {
        // Read-only: opens nothing and never asks for permission.
        let audio = DeviceAudio(defaults: UserDefaults(suiteName: "thea.probe")!); audio.update()
        print("microphone permission here:", AVCaptureDevice.authorizationStatus(for: .audio) == .authorized, "| virtual devices installed:", audio.installed, "| used by an app now:", audio.usedByApp)
        print("microphones:", audio.microphones.map(\.name), "speakers:", audio.speakers.map(\.name)); return
    }
    if args.count >= 5, args[1] == "sketches" {
        // Sketches on the whole camera picture, and on a whiteboard, with real people in front.
        let context = CIContext(), composer = FigureComposer(), room = CIImage(contentsOf: URL(fileURLWithPath: args[3]))!, page = AnnotationPage(), files = Array(args.dropFirst(4)), sheet = CGContext(data: nil, width: 2560, height: 720 * files.count, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
        var small: CVPixelBuffer?; CVPixelBufferCreate(nil, 640, 360, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &small); context.render(composer.fit(room).transformed(by: CGAffineTransform(scaleX: 0.5, y: 0.5)), to: small!); let people = FigureComposer.people(in: small!), faces = FigureComposer.faces(in: small!), place = composer.fitted(Placement(), webcam: room, people: people, context: context).placement, light = composer.light(in: room, placement: place, context: context)
        for (i, file) in files.enumerated() { let a = Annotation(html: try String(contentsOf: URL(fileURLWithPath: file), encoding: .utf8))
            for column in 0..<2 {
                guard let art = await page.draw(a, on: column == 0 ? .glass : .board) else { continue }
                var layer: CIImage?; if column == 0 { layer = AnnotationPage.glass(art, placement: place, look: .standard, size: 1, clear: 0) } else { var spot = WallSpot(x: 0.6, y: 0.27); if i % 2 == 1 { spot.x = 0.8; spot.turn = -40 }; layer = WallPainter().layer(WallItem(face: art, kind: .whiteboard, spot: spot, width: 0.38), placement: place, light: light) }
                let picture = composer.image(webcam: room, pose: .still(.talking), placement: place, light: light, people: people, faces: faces, items: layer.map { [(column == 0 ? $0 : FigureComposer.grainy($0, frame: i), column == 0 ? Depth.head : .back)] } ?? []); sheet.draw(context.createCGImage(picture, from: CGRect(x: 0, y: 0, width: 1280, height: 720))!, in: CGRect(x: column * 1280, y: (files.count - 1 - i) * 720, width: 1280, height: 720))
            } }
        try NSBitmapImageRep(cgImage: sheet.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2])); return
    }
    if args.count >= 4, args[1] == "walls" {
        // Signs hung by Auto fit, then moved and turned, with real people passing in front.
        let context = CIContext(), composer = FigureComposer(), sheet = CGContext(data: nil, width: 2560, height: 1440, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!, room = CIImage(contentsOf: URL(fileURLWithPath: args[3]))!, all = CGRect(x: 0, y: 0, width: 1280, height: 720)
        var small: CVPixelBuffer?; CVPixelBufferCreate(nil, 640, 360, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &small); context.render(composer.fit(room).transformed(by: CGAffineTransform(scaleX: 0.5, y: 0.5)), to: small!); let people = FigureComposer.people(in: small!)
        let fitted = composer.fitted(Placement(), webcam: room, people: people, context: context, item: Banner().wallItem(WallSpot())); print("wall", fitted.wall as Any)
        for i in 0..<4 {
            var banner = Banner(), spot = WallSpot(), items: [WallItem] = []; if let wall = fitted.wall { spot.x = wall.x; spot.y = wall.y }
            switch i {
            case 0: items = [banner.wallItem(spot)!]
            case 1: banner.color = "#3E7BFA"; banner.text = "Thea is in this meeting"; banner.size = 1.3; spot.x += 0.12; spot.y += 0.12; items = [banner.wallItem(spot)!]
            case 2: var right = WallSpot(x: 0.9, y: 0.3); right.turn = -58; banner.icon = false; banner.color = "#E5484D"; items = [banner.wallItem(right)!]
            default: items = [banner.wallItem(WallSpot(x: 0.4, y: 0.13))!]
            }
            let light = composer.light(in: room, placement: fitted.placement, context: context), start = Date(), layers = items.compactMap { item in WallPainter().layer(item, placement: fitted.placement, light: light).map { (layer: FigureComposer.grainy($0, frame: i), depth: Depth.back) } }; if i == 3 { print("wall ms", Int(Date().timeIntervalSince(start) * 1000)) }
            let picture = composer.image(webcam: room, pose: .still(.listening), placement: fitted.placement, light: light, people: people, items: layers)
            sheet.draw(context.createCGImage(picture, from: all)!, in: CGRect(x: i % 2 * 1280, y: (1 - i / 2) * 720, width: 1280, height: 720))
        }
        try NSBitmapImageRep(cgImage: sheet.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2])); return
    }
    if args.count >= 3, args[1] == "captions" {
        let context = CIContext(), composer = FigureComposer(), sheet = CGContext(data: nil, width: 1280, height: 1080, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
        let room = args.count > 3 ? CIImage(contentsOf: URL(fileURLWithPath: args[3]))! : CIImage(color: CIColor(red: 0.62, green: 0.6, blue: 0.57)).cropped(to: CGRect(x: 0, y: 0, width: 1280, height: 720)), long = "Last night's build passed, with all four hundred and twelve tests green. The staging copy is two days old, so I would refresh that before anyone migrates the billing database."
        var left = Placement(); left.x = 0.15; left.y = 0.93; var flat = Placement(); flat.inRoom = false; var tall = Placement(); tall.height = 1.1; tall.x = 0.6; tall.y = 0.95
        for (i, (text, place, spot, banner)) in ([(long, .bubble, Placement(), true), ("Yes, two of them.", .bubble, left, false), (long, .bottom, Placement(), false), ("Sure, I can do that.", .bubble, flat, true), (long, .bubble, tall, true), ("Hello everyone.", .bottom, left, true)] as [(String, Caption.Place, Placement, Bool)]).enumerated() {
            let light = composer.light(in: room, placement: spot, context: context), strip = banner ? Banner().image() : nil; var picture = composer.image(webcam: room, pose: .still(.talking), placement: spot, light: light)
            if let caption = Caption(text, place: place, placement: spot, look: .standard, clear: CGFloat(strip?.height ?? 0)) { picture = CIImage(cgImage: caption.image).transformed(by: CGAffineTransform(translationX: caption.corner.x, y: 720 - caption.corner.y - CGFloat(caption.image.height))).composited(over: picture) }
            if let strip { picture = CIImage(cgImage: strip).transformed(by: CGAffineTransform(translationX: 0, y: 720 - CGFloat(strip.height))).composited(over: picture) }
            sheet.draw(context.createCGImage(picture, from: CGRect(x: 0, y: 0, width: 1280, height: 720))!, in: CGRect(x: i % 2 * 640, y: (2 - i / 2) * 360, width: 640, height: 360))
        }
        try NSBitmapImageRep(cgImage: sheet.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2])); return
    }
    if args.count >= 3, args[1] == "looks" {
        // Every preset, then head sizes, then the flat fallback; the first must match the original exactly.
        let colors = ["#A082FF", "#4C9BFF", "#2FD3C4", "#4FD36B", "#FFC53D", "#FF7A45", "#FF5C8A", "#E9ECF5", "#23262F"], heads = [0.4, 0.5, 0.635, 0.8, 1.0, 1.2]
        let sheet = CGContext(data: nil, width: 180 * 9, height: 203 * 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
        sheet.setFillColor(CGColor(red: 0.07, green: 0.07, blue: 0.11, alpha: 1)); sheet.fill(CGRect(x: 0, y: 0, width: 1620, height: 812))
        func put(_ image: CGImage?, _ column: Int, _ row: Int) { if let image { sheet.draw(image, in: CGRect(x: column * 180, y: (3 - row) * 203, width: 180, height: 203)) } }
        for (i, color) in colors.enumerated() { put(Figure.image(.still(.listening), width: 360, height: 406, look: Look(color: color)), i, 0); put(Figure.image(.still(.talking), width: 360, height: 406, look: Look(color: color, head: 0.8)), i, 1)
            let flat = CGContext(data: nil, width: 360, height: 406, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!; flat.translateBy(x: 0, y: 406); flat.scaleBy(x: 1, y: -1); Figure.draw(.still(.listening), in: flat, rect: CGRect(x: 0, y: 0, width: 360, height: 406), look: Look(color: color, head: heads[i % 6])); put(flat.makeImage(), i, 3) }
        for (i, head) in heads.enumerated() { put(Figure.image(.still(i == 4 ? .happy : .listening), width: 360, height: 406, look: Look(color: colors[(i * 2 + 1) % 9], head: head)), i, 2) }
        try NSBitmapImageRep(cgImage: sheet.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2])); return
    }
    if args.count >= 3, args[1] == "phone-icons" {
        // One set per ready-made colour, each light, dark and tinted. The App Store refuses icons with transparency.
        func json(_ value: Any, _ path: String) throws { try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]).write(to: URL(fileURLWithPath: path)) }
        let info = ["author": "xcode", "version": 1] as [String: Any]; try? FileManager.default.removeItem(atPath: args[2]); try FileManager.default.createDirectory(atPath: args[2], withIntermediateDirectories: true); try json(["info": info], args[2] + "/Contents.json")
        for (i, (name, color)) in Look.colors.enumerated() {
            let set = args[2] + "/AppIcon" + (i == 0 ? "" : "-" + name) + ".appiconset"; try FileManager.default.createDirectory(atPath: set, withIntermediateDirectories: true); var images: [[String: Any]] = []
            for style in Figure.IconStyle.allCases {
                let gray = style == .tinted, flat = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: gray ? CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)! : CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: gray ? CGImageAlphaInfo.none.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue)!
                flat.draw(Figure.appIcon(1024, full: true, look: Look(color: color), style: style)!, in: CGRect(x: 0, y: 0, width: 1024, height: 1024)); try NSBitmapImageRep(cgImage: flat.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: set + "/\(style.rawValue).png"))
                var image: [String: Any] = ["filename": style.rawValue + ".png", "idiom": "universal", "platform": "ios", "size": "1024x1024"]; if style != .light { image["appearances"] = [["appearance": "luminosity", "value": style.rawValue]] }; images.append(image)
            }
            try json(["images": images, "info": info], set + "/Contents.json")
        }
        return
    }
    if args.count >= 3, args[1] == "icon-sheet" {
        // Every icon: Mac dark and light, then iPhone light, dark and tinted.
        let sheet = CGContext(data: nil, width: 5 * 200, height: Look.colors.count * 200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!; sheet.setFillColor(CGColor(gray: 0.55, alpha: 1)); sheet.fill(CGRect(x: 0, y: 0, width: 1000, height: 2000)); sheet.interpolationQuality = .high
        for (row, (_, color)) in Look.colors.enumerated() { for column in 0..<5 { let phone = column > 1, style: Figure.IconStyle = [.dark, .light, .light, .dark, .tinted][column], at = CGRect(x: column * 200 + 20, y: (Look.colors.count - 1 - row) * 200 + 20, width: 160, height: 160); sheet.saveGState(); if phone { sheet.addPath(CGPath(roundedRect: at, cornerWidth: 36, cornerHeight: 36, transform: nil)); sheet.clip() }; sheet.draw(Figure.appIcon(512, full: phone, look: Look(color: color), style: style)!, in: at); sheet.restoreGState() } }
        try NSBitmapImageRep(cgImage: sheet.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2])); return
    }
    if args.count >= 3, args[1] == "icon" {
        for side in [16, 32, 128, 256, 512] { for scale in [1, 2] { try NSBitmapImageRep(cgImage: Figure.appIcon(side * scale)!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2] + "/icon_\(side)x\(side)\(scale == 2 ? "@2x" : "").png")) } }
        if args.count > 3 { try NSBitmapImageRep(cgImage: Figure.image(.still(.asleep), width: 800, height: 900)!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[3])) }
        return
    }
    if args.count >= 3, args[1] == "look" {
        // Pictures only: no server, devices or permissions.
        let strip = CGContext(data: nil, width: 480 * 5, height: 540, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
        strip.setFillColor(CGColor(red: 0.09, green: 0.09, blue: 0.14, alpha: 1)); strip.fill(CGRect(x: 0, y: 0, width: 2400, height: 540))
        for (index, mood) in [Mood.asleep, .listening, .thinking, .talking, .happy].enumerated() { var pose = Pose.still(mood); pose.time = Double(index) * 7; strip.draw(Figure.image(pose, width: 480, height: 540)!, in: CGRect(x: index * 480, y: 0, width: 480, height: 540)) }
        func save(_ image: CGImage, _ name: String) throws { try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2] + "/" + name)) }
        try save(strip.makeImage()!, "moods.png"); try save(Figure.appIcon(512)!, "appicon.png")
        let people = CIImage(color: CIColor(red: 0.42, green: 0.47, blue: 0.5)).cropped(to: CGRect(x: 0, y: 0, width: 640, height: 480))
        try save(CIContext().createCGImage(FigureComposer().image(webcam: people, pose: .still(.talking)), from: CGRect(x: 0, y: 0, width: 1280, height: 720))!, "camera.png")
        // Three seconds of each mood, a quarter second apart, plus a film of them all.
        let sheet = CGContext(data: nil, width: 160 * 12, height: 180 * 5, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
        sheet.setFillColor(CGColor(red: 0.09, green: 0.09, blue: 0.14, alpha: 1)); sheet.fill(CGRect(x: 0, y: 0, width: 1920, height: 900))
        try FileManager.default.createDirectory(atPath: args[2] + "/film", withIntermediateDirectories: true)
        var movers = [Mood.asleep, .listening, .thinking, .talking, .happy].map { ($0, Animator()) }
        for i in 0..<300 {
            let t = 50 + Double(i) / 30, voice = max(0, sin(t * 5.1) * sin(t * 1.3 + 1)) * 0.95, film = CGContext(data: nil, width: 1200, height: 270, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
            film.setFillColor(CGColor(red: 0.09, green: 0.09, blue: 0.14, alpha: 1)); film.fill(CGRect(x: 0, y: 0, width: 1200, height: 270))
            for row in movers.indices { let picture = Figure.image(movers[row].1.step(movers[row].0, level: voice, time: t), width: 240, height: 270)!; film.draw(picture, in: CGRect(x: row * 240, y: 0, width: 240, height: 270)); if i >= 120, i < 210, (i - 120) % 8 == 0, (i - 120) / 8 < 12 { sheet.draw(picture, in: CGRect(x: (i - 120) / 8 * 160, y: (4 - row) * 180, width: 160, height: 180)) } }
            try save(film.makeImage()!, String(format: "film/%03d.png", i))
        }
        try save(sheet.makeImage()!, "motion.png")
        let bar = NSImage(size: NSSize(width: 5 * 160, height: 160), flipped: false) { _ in NSColor.white.setFill(); NSRect(x: 0, y: 0, width: 800, height: 160).fill(); for (i, state) in [AppModel.Icon.offline, .idle, .live, .muted, .attention].enumerated() { MenuIcon.image(state).draw(in: NSRect(x: i * 160 + 10, y: 10, width: 140, height: 140)); MenuIcon.image(state).draw(in: NSRect(x: i * 160 + 2, y: 2, width: 18, height: 18)) }; return true }
        try save(bar.cgImage(forProposedRect: nil, context: nil, hints: nil)!, "menubar.png")
        let model = AppModel(api: API(base: URL(string: "http://127.0.0.1:9")!)); try await render(Popover(model: model, openWindow: {}, quit: {}), size: nil, to: args[2] + "/popover.png")
        var animator = Animator(); let start = Date(); for i in 0..<300 { _ = Figure.image(animator.step(.talking, level: 0.6, time: Double(i) / 30), width: 284, height: 320) }
        print("3D:", FigureRenderer.shared != nil, "| ms per frame:", String(format: "%.2f", Date().timeIntervalSince(start) / 300 * 1000)); return
    }
    if args.count >= 4, args[1] == "room" {
        // Places her in a still picture exactly as the camera would.
        guard let picture = CIImage(contentsOf: URL(fileURLWithPath: args[3])) else { throw FeedError("No picture") }
        let composer = FigureComposer(), context = CIContext(), scaled = composer.fit(picture)
        var buffer: CVPixelBuffer?; CVPixelBufferCreate(nil, 640, 360, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer); context.render(scaled.transformed(by: CGAffineTransform(scaleX: 0.5, y: 0.5)), to: buffer!)
        let people = FigureComposer.people(in: buffer!); var start = Date(); for _ in 0..<20 { _ = FigureComposer.people(in: buffer!) }; print("people ms each:", Int(Date().timeIntervalSince(start) * 50))
        start = Date(); let found = composer.fitted(Placement(), webcam: picture, people: people, context: context), placement = found.placement; print("auto fit: horizon \(String(format: "%.3f", placement.horizon)) found \(found.foundAngle), stands at \(String(format: "%.2f, %.2f", placement.x, placement.y)), \(Int(Date().timeIntervalSince(start) * 1000)) ms")
        func save(_ name: String, _ mood: Mood, _ place: Placement) throws { var pose = Pose.still(mood); if mood == .listening { pose.lift = 3 }; let image = composer.image(webcam: picture, pose: pose, placement: place, light: composer.light(in: picture, placement: place, context: context), people: people); try NSBitmapImageRep(cgImage: context.createCGImage(image, from: CGRect(x: 0, y: 0, width: 1280, height: 720))!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2] + "/" + name)) }
        try save("room-listening.png", .listening, placement); try save("room-talking.png", .talking, placement)
        var behind = placement; behind.x = 0.72; behind.y = 0.84; try save("room-behind.png", .listening, behind); return
    }
    if args.count >= 3, args[1] == "soak" { try await soak(rounds: Int(args[2])!); return }
    guard args.count >= 4 else { print("Usage: TheaProbe live|render|route BASE_URL DIRECTORY"); exit(2) }
    let api = API(base: URL(string: args[2])!), dir = args[3], audio = ProbeAudioDevice()
    if args[1] == "site" { try await siteFilm(api: api, args: args); return }
    if args[1] == "film" { try await film(api: api, args: args); return }
    if args[1] == "route" { try await route(api: api, dir: dir); return }
    let voice = VoiceClient(api: api, factory: audio.makeFactory()), model = AppModel(api: api, voice: voice)
    voice.requestMicrophone = { true }
    voice.makeFeed = { CardFeed($0 == .camera ? ["ORCHID", "47"] : ["Build failed", "Error ZX-5190"]) }
    func wait(_ what: String, _ seconds: Double, _ done: () -> Bool) async throws { let end = Date().addingTimeInterval(seconds); while !done() { if Date() > end { throw FeedError("Timed out: \(what). State \(model.state) \(model.message ?? "") \(model.connectionError ?? "")") }; try await Task.sleep(for: .milliseconds(100)) } }
    model.start(); try await wait("API connection", 10) { model.online }
    print("connected to API; jobs:", model.jobs.map { "\($0.title)=\($0.state)" })
    if args[1] == "record" {
        // A real, paid call. Speaks each NAME.pcm in order and keeps her answers as NAME.answer.pcm and NAME.answer.txt.
        let quiet = args.contains("meeting"), names = args.dropFirst(4).filter { $0 != "meeting" }; if quiet { model.setMeeting(true) }
        await voice.connect(); try await wait("session start", 20) { voice.started && voice.connected }; try await Task.sleep(for: .seconds(1.5)); _ = audio.takeHeard()
        for name in names {
            let count = model.turns.count, pcm = try Data(contentsOf: URL(fileURLWithPath: dir + "/\(name).pcm")); audio.speak(pcm); try await Task.sleep(for: .seconds(Double(pcm.count) / 96000)); let asked = Date(); _ = audio.takeHeard()
            // Finished once she has spoken and then been silent for a while, or never spoke at all.
            var heard = Data(), silence = 0.0, spoke = false
            while Date().timeIntervalSince(asked) < 22 { try await Task.sleep(for: .milliseconds(250)); let part = audio.takeHeard(); heard.append(part); let loud = part.withUnsafeBytes { $0.bindMemory(to: Int16.self).contains { abs(Int32($0)) > 700 } }; if loud { spoke = true; silence = 0 } else { silence += 0.25 }; if spoke ? silence > 4.5 : silence > 9 { break } }
            try heard.write(to: URL(fileURLWithPath: dir + "/\(name).answer.pcm")); let said = model.turns.dropFirst(count).filter { $0.speaker == "assistant" }.map(\.text).joined(separator: " "); try said.write(toFile: dir + "/\(name).answer.txt", atomically: true, encoding: .utf8); print(name, "→", said.isEmpty ? "(silent)" : said)
        }
        await voice.stop(); return
    }
    if args[1] == "render" {
        let jobs = model.jobs.count; try await model.use(server: api.base); try await wait("server switch", 10) { model.online && model.jobs.count == jobs }; print("server switch reconnected")
        UserDefaults.standard.removeObject(forKey: "server")
        try await Task.sleep(for: .seconds(1))
        try await render(Popover(model: model, openWindow: {}, quit: {}), size: nil, to: dir + "/popover.png")
        model.previewCall(true); try await render(Popover(model: model, openWindow: {}, quit: {}), size: nil, to: dir + "/popover-call.png"); try await render(Popover(model: model, openWindow: {}, quit: {}), size: nil, dark: false, to: dir + "/light-popover.png"); model.previewCall(false)
        try await render(Popover(model: AppModel(defaults: UserDefaults(suiteName: "thea-probe")!), openWindow: {}, quit: {}), size: nil, to: dir + "/popover-off.png")
        for (i, color) in ["#A082FF", "#FFC53D", "#2FD3C4", "#E9ECF5", "#23262F", "#FF5C8A"].enumerated() { model.restyle { $0.look.color = color }; try await render(MainWindow(model: model, page: .today), size: NSSize(width: 920, height: 700), to: dir + "/tone-\(i).png") }
        // Her colour and the banner, as someone would set them.
        model.restyle { $0.look = Look(color: "#2FD3C4", head: 0.85) }; model.camera.bannerOn = true
        for (name, change) in [("bar", { (b: inout Banner) in }), ("pill", { $0.shape = .pill; $0.color = "#E5484D"; $0.text = "Notes are being taken by Thea, an AI assistant" }), ("long", { $0.color = "#16181F"; $0.size = 1.8; $0.icon = false; $0.text = String(repeating: "A very long warning ", count: 6) })] as [(String, (inout Banner) -> Void)] { var banner = Banner(); change(&banner); if let art = banner.image() { try NSBitmapImageRep(cgImage: art).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir + "/banner-\(name).png")) } }
        await model.loadConfig()
        for dark in [true, false] { for page in MainWindow.Page.allCases { try await render(MainWindow(model: model, page: page), size: NSSize(width: 920, height: page == .server ? 1420 : [.memory, .appearance].contains(page) ? 860 : 700), dark: dark, to: dir + "/\(dark ? "window" : "light")-\(page.rawValue).png") } }
        model.pairing = true; try await render(MainWindow(model: model, page: .whatsapp), size: NSSize(width: 920, height: 700), dark: false, to: dir + "/light-pairing.png"); model.pairing = false
        let fresh = AppModel(defaults: UserDefaults(suiteName: "thea-probe")!); for page in [MainWindow.Page.today, .conversation, .whiteboard] { try await render(MainWindow(model: fresh, page: page), size: NSSize(width: 920, height: 700), dark: page == .conversation, to: dir + "/fresh-\(page.rawValue).png") }
        // The Camera page with each thing chosen, in a real room if one is given.
        try await render(MainWindow(model: model, page: .camera), size: NSSize(width: 920, height: 700), to: dir + "/camera-page-empty.png")
        if args.count > 4, let room = CIImage(contentsOf: URL(fileURLWithPath: args[4])) { model.camera.emptyRoom = FigureComposer().fit(room) }
        model.camera.captionsOn = true; UserDefaults.standard.set(true, forKey: "camera.fineTuning")
        for element in TheaCamera.Element.allCases {
            model.camera.chosen = element; if element == .banner { model.restyle { $0.banner.shape = .sign }; model.camera.signSpot.x = 0.6 }; if element == .whiteboard { model.camera.annotationPlace = .wall }
            try await render(MainWindow(model: model, page: .camera), size: NSSize(width: element == .whiteboard ? 1200 : 920, height: 900), to: dir + "/camera-page-\(element.rawValue).png")
        }
        UserDefaults.standard.removeObject(forKey: "camera.fineTuning")
        let context = CIContext(), people = CIImage(color: CIColor(red: 0.42, green: 0.47, blue: 0.5)).cropped(to: CGRect(x: 0, y: 0, width: 640, height: 480))
        for (name, mood) in [("listening", Mood.listening), ("talking", .talking)] { try context.writePNGRepresentation(of: FigureComposer().image(webcam: people, pose: .still(mood)), to: URL(fileURLWithPath: dir + "/camera-\(name).png"), format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB()) }
        let strip = CGContext(data: nil, width: 240 * 5, height: 270, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
        strip.setFillColor(CGColor(red: 0.1, green: 0.1, blue: 0.15, alpha: 1)); strip.fill(CGRect(x: 0, y: 0, width: 1200, height: 270))
        for (index, mood) in [Mood.asleep, .listening, .thinking, .talking, .happy].enumerated() { strip.draw(Figure.image(.still(mood), width: 240, height: 270)!, in: CGRect(x: index * 240, y: 0, width: 240, height: 270)) }
        try NSBitmapImageRep(cgImage: strip.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir + "/moods.png"))
        try NSBitmapImageRep(cgImage: Figure.appIcon(512)!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir + "/appicon.png"))
        print("rendered"); return
    }
    func heard(since count: Int) -> String { model.turns.dropFirst(count).filter { $0.speaker == "assistant" }.map(\.text).joined(separator: " ") }
    func ask(_ name: String, until done: (String) -> Bool) async throws -> String {
        let count = model.turns.count
        audio.speak(try Data(contentsOf: URL(fileURLWithPath: dir + "/\(name).pcm")))
        let end = Date().addingTimeInterval(25)
        while Date() < end, !done(heard(since: count)) { try await Task.sleep(for: .milliseconds(200)) }
        try await Task.sleep(for: .seconds(2)); return heard(since: count)
    }
    var report: [String: Any] = [:]
    await voice.connect(); try await wait("session start", 20) { voice.started && voice.connected }
    let first = voice.session
    print("call connected"); await voice.toggleShare(.camera); try await Task.sleep(for: .seconds(4))
    let stats = await voice.mediaStats(); report["codec"] = stats.codec ?? "none"; report["videoBytes"] = stats.videoBytes
    var loudest: Float = 0; let meter = model.speech.$value.sink { loudest = max(loudest, $0) }
    report["camera"] = try await ask("read") { $0.lowercased().contains("orchid") }; print("camera:", report["camera"]!)
    meter.cancel(); report["loudestSpeech"] = loudest; report["speechAfterReply"] = model.speech.value
    await voice.toggleShare(.screen); try await Task.sleep(for: .seconds(4))
    report["screen"] = try await ask("screen") { $0.contains("5190") }; print("screen:", report["screen"]!)
    voice.toggleMute(); report["muted"] = model.muted; voice.toggleMute()
    print("waiting for the automatic voice refresh…")
    try await wait("refresh", 120) { voice.session != nil && voice.session != first && voice.started && voice.connected }
    try await Task.sleep(for: .seconds(4)); report["sharedAfterRefresh"] = model.share.source?.rawValue ?? "none"
    report["afterRefresh"] = try await ask("screen") { $0.contains("5190") }; print("after refresh:", report["afterRefresh"]!)
    await voice.toggleShare(.screen); try await Task.sleep(for: .seconds(2))
    report["stopped"] = try await ask("off") { $0.count > 25 }; print("sharing off:", report["stopped"]!)
    report["voiceReceived"] = await voice.mediaStats().audioEnergy > 0
    await voice.stop(); report["ended"] = model.state == .off
    print(String(data: try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]), encoding: .utf8)!)
}
setvbuf(stdout, nil, _IOLBF, 0)
NSApplication.shared.setActivationPolicy(.prohibited)
Task { @MainActor in do { try await run(); exit(0) } catch { print("FAILED:", error.localizedDescription); exit(1) } }
NSApplication.shared.run()

import AppKit
import CoreImage
import SwiftUI
import TheaFigure
import TheaKit

/// How loud a recording is, 0...1, so she moves with her own voice.
struct Voice {
    let levels: [Float], seconds: Double
    init(_ path: String) {
        // 48 kHz mono 16-bit WAV: the sound starts after the header.
        let data = (try? Data(contentsOf: URL(fileURLWithPath: path))) ?? Data(), samples = data.dropFirst(78).withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        levels = stride(from: 0, to: samples.count, by: 800).map { (start: Int) -> Float in
            var sum = 0.0; let part = samples[start..<min(samples.count, start + 800)]; for sample in part { let value = Double(sample); sum += value * value }
            return min(1, Float((sum / Double(max(1, part.count))).squareRoot() / 5200))
        }
        seconds = Double(samples.count) / 48000
    }
    func level(_ t: Double) -> Float { let i = Int(t * 60); return levels.indices.contains(i) ? levels[i] : 0 }
    /// Still talking, even in a short breath between words.
    func speaking(_ t: Double) -> Bool { let i = Int(t * 60); return levels.indices.contains(i) && levels[max(0, i - 20)..<min(levels.count, i + 20)].contains { $0 > 0.03 } }
}
private func words(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight = .semibold, _ color: NSColor = .white) -> NSAttributedString { NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color]) }
/// Draws text with its top middle at a point, on a stage where y points down.
private func write(_ text: NSAttributedString, _ x: Double, _ y: Double, in context: CGContext, middle: Bool = true) { NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true); text.draw(at: NSPoint(x: middle ? x - text.size().width / 2 : x, y: y)); NSGraphicsContext.restoreGraphicsState() }

@MainActor func scenes(model: AppModel, dir: String, wanted: Set<String>, size: CGSize, spot: CGRect) async throws {
    UserDefaults.standard.removeObject(forKey: "animate")
    let all = wanted.isEmpty, voices = dir + "/../voices/"
    func want(_ name: String) -> Bool { all || wanted.contains(name) }
    func page(_ page: MainWindow.Page, _ pause: Double = 0.9, dark: Bool = true) async throws -> Stage { NSApplication.shared.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); let stage = Stage(MainWindow(model: model, page: page), size: size, spot: spot, dir: dir); stage.dark = dark; try await Task.sleep(for: .seconds(pause)); return stage }
    /// Frames drawn one by one, with no window and no clock.
    func draw(_ name: String, _ seconds: Double, _ picture: (CGContext, Double) -> Void) throws { let reel = try Reel(dir + "/\(name).mp4"); for frame in 0..<Int(seconds * 30) { let context = Reel.context(); context.interpolationQuality = .high; context.translateBy(x: 0, y: 1080); context.scaleBy(x: 1, y: -1); picture(context, Double(frame) / 30); reel.add(context.makeImage()!) }; try reel.close(); print("\(name): drawn") }
    func put(_ image: CGImage, _ rect: CGRect, in context: CGContext) { context.saveGState(); context.translateBy(x: rect.minX, y: rect.maxY); context.scaleBy(x: 1, y: -1); context.draw(image, in: CGRect(origin: .zero, size: rect.size)); context.restoreGState() }
    let night = Stage.backdrop(true), whole = CGRect(origin: .zero, size: Stage.canvas)

    if want("figure") {
        Animator.pace = 1; defer { Animator.pace = Stage.pace }
        func her(_ name: String, _ seconds: Double, _ mood: (Double) -> (Mood, Double), look: ((Double) -> Look)? = nil, extra: ((CGContext, Double) -> Void)? = nil) throws {
            var animator = Animator(); for i in 0..<60 { _ = animator.step(mood(0).0, level: 0, time: Double(i) / 30 - 2) }
            try draw(name, seconds) { context, t in put(night, whole, in: context); let (now, level) = mood(t); if let picture = Figure.image(animator.step(now, level: level, time: t), width: 800, height: 900, look: look?(t) ?? .standard) { put(picture, CGRect(x: 560, y: 20, width: 800, height: 900), in: context) }; extra?(context, t) }
        }
        let hello = Voice(voices + "hello.wav"); try her("her-hello", hello.seconds + 2) { t in hello.speaking(t) ? (.talking, Double(hello.level(t))) : (t < 1 ? .listening : .happy, 0) }
        let glaze = Voice(voices + "glaze.wav"); try her("her-glaze", glaze.seconds + 2) { t in glaze.speaking(t) ? (.talking, Double(glaze.level(t))) : (.happy, 0) }
        try her("her-listening", 14) { _ in (.listening, 0) }
        let moods: [(Mood, String)] = [(.asleep, "Asleep: she cannot hear you"), (.listening, "Listening"), (.thinking, "Thinking"), (.talking, "Talking"), (.happy, "Happy")]
        let when = { (t: Double) in t < 3.9 ? 0 : t < 5.1 ? 1 : t < 5.9 ? 2 : t < 6.9 ? 3 : 4 }; try her("her-moods", 11) { t in let i = when(t); return (moods[i].0, i == 3 ? abs(sin(t * 9)) * 0.7 * abs(sin(t * 2.3)) : 0) } extra: { context, t in write(words(moods[when(t)].1, 44), 960, 860, in: context) }
        let colours = Look.colors.map(\.1); try her("her-colours", 9) { _ in (.listening, 0) } look: { t in let i = min(colours.count - 1, Int(t / 0.68)); return Look(color: colours[i], head: 0.635 + 0.35 * sin(t * 0.9)) }
    }
    if want("icons") {
        try draw("icons", 9) { context, t in
            put(night, whole, in: context); write(words("Her colour, on every icon", 46), 960, 60, in: context)
            for (row, style) in [Figure.IconStyle.light, .dark, .tinted].enumerated() { write(words(["Light", "Dark", "Tinted"][row], 28, .medium, NSColor(white: 1, alpha: 0.7)), 120, 262 + Double(row) * 210, in: context)
                for (column, colour) in Look.colors.enumerated() { let shown = Stage.ease((t - 0.3 - Double(column) * 0.16 - Double(row) * 0.5) / 0.5); guard shown > 0, let icon = icon(colour.1, style) else { continue }; let side = 150 * (0.7 + 0.3 * shown), at = CGRect(x: 280 + Double(column) * 178 - side / 2, y: 280 + Double(row) * 210 - side / 2, width: side, height: side); context.saveGState(); context.setAlpha(shown); context.addPath(CGPath(roundedRect: at, cornerWidth: side * 0.225, cornerHeight: side * 0.225, transform: nil)); context.clip(); put(icon, at, in: context); context.restoreGState() } }
        }
    }
    if want("frames") {
        // Phones with a hole where the screen goes, laid over recordings by demos/phone.sh.
        for (name, middles) in [("phone", [960.0]), ("phones", [660.0, 1260])] {
            let context = Reel.context(); context.draw(night, in: whole); let clear = CGContext(data: nil, width: 1920, height: 1080, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!; clear.draw(context.makeImage()!, in: whole)
            for x in middles { let screen = CGRect(x: x - 201, y: 1080 - 34 - 874, width: 402, height: 874), body = screen.insetBy(dx: -13, dy: -13); clear.saveGState(); clear.setShadow(offset: CGSize(width: 0, height: -22), blur: 60, color: CGColor(gray: 0, alpha: 0.6)); clear.addPath(CGPath(roundedRect: body, cornerWidth: 72, cornerHeight: 72, transform: nil)); clear.setFillColor(CGColor(gray: 0.03, alpha: 1)); clear.fillPath(); clear.restoreGState(); clear.addPath(CGPath(roundedRect: body, cornerWidth: 72, cornerHeight: 72, transform: nil)); clear.setStrokeColor(CGColor(gray: 0.45, alpha: 1)); clear.setLineWidth(2.5); clear.strokePath(); clear.setBlendMode(.clear); clear.addPath(CGPath(roundedRect: screen, cornerWidth: 60, cornerHeight: 60, transform: nil)); clear.fillPath(); clear.setBlendMode(.normal); clear.addPath(CGPath(roundedRect: CGRect(x: x - 56, y: 1080 - 34 - 44, width: 112, height: 32), cornerWidth: 16, cornerHeight: 16, transform: nil)); clear.setFillColor(CGColor(gray: 0, alpha: 1)); clear.fillPath() }
            try NSBitmapImageRep(cgImage: clear.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir + "/\(name)-frame.png"))
        }
    }
    if want("popover") {
        NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
        func pop(_ state: @escaping @MainActor () -> Void, _ name: String, _ seconds: Double, icon: AppModel.Icon = .live, _ script: (Stage) -> Void = { _ in }) async throws {
            state(); try await Task.sleep(for: .milliseconds(500)); let view = Popover(model: model, openWindow: {}, quit: {}), fit = NSHostingView(rootView: view).fittingSize, k = 2.1, stage = Stage(view, size: fit, spot: CGRect(x: 960 - fit.width * k / 2, y: 74, width: fit.width * k, height: fit.height * k), dir: dir)
            stage.overlay = { context in context.setFillColor(CGColor(gray: 0, alpha: 0.35)); context.fill(CGRect(x: 0, y: 0, width: 1920, height: 52)); write(words("Wed 23 Dec  09:41", 24, .medium), 1760, 11, in: context); write(words("", 1), 0, 0, in: context); let mark = MenuIcon.image(icon); mark.isTemplate = false; let tinted = NSImage(size: NSSize(width: 34, height: 34), flipped: false) { r in mark.draw(in: r); NSColor.white.set(); r.fill(using: .sourceAtop); return true }; if let picture = tinted.cgImage(forProposedRect: nil, context: nil, hints: nil) { put(picture, CGRect(x: 943, y: 9, width: 34, height: 34), in: context) } }
            try await Task.sleep(for: .milliseconds(500)); try await stage.shoot(name, seconds, script); stage.close()
        }
        try await pop({ model.previewCall(false) }, "pop-start", 5, icon: .idle) { $0.feign(2.6, 144, 236); $0.run(2.8) { model.previewCall(true, meeting: false, as: .connecting) } }
        try await pop({ model.previewCall(true, meeting: false) }, "pop-listening", 9)
        func answer(_ name: String, after: Double = 1.5) async throws { let voice = Voice(voices + name + ".wav"); try await pop({ model.previewCall(true, meeting: false) }, "pop-" + name, voice.seconds + after) { stage in stage.over(0, voice.seconds) { k in let t = k * voice.seconds; model.previewCall(true, meeting: false, as: voice.speaking(t) ? .speaking : .working, level: voice.level(t)) }; stage.run(voice.seconds + 0.05) { model.previewCall(true, meeting: false) } } }
        for name in ["jobs", "refunds", "printer", "remember", "draw"] { try await answer(name) }
        try await pop({ model.previewCall(true, meeting: false) }, "pop-mute", 9) { $0.feign(2, 63, 245); $0.run(2.1) { model.previewCall(true, meeting: false, muted: true) }; $0.feign(6, 63, 245); $0.run(6.1) { model.previewCall(true, meeting: false) } }
        try await pop({ model.previewCall(true, meeting: false) }, "pop-share", 9) { $0.glide(2, 117, 245); $0.glide(4.6, 171, 245); $0.glide(7.4, 225, 245) }
        try await pop({ model.previewCall(true, meeting: true) }, "pop-meeting", 10) { $0.glide(2.4, 252, 311) }
        cue("brain", ["state": "working"]); try await Task.sleep(for: .seconds(1)); try await pop({ model.previewCall(true, meeting: false) }, "pop-working", 7) { $0.glide(3, 256, 347) }; cue("brain", ["state": "ready"]); model.previewCall(false)
    }
    if want("today") {
        model.previewCall(true, meeting: false); let s = try await page(.today)
        try await s.shoot("today-all", 11) { $0.look(5, CGRect(x: 330, y: 20, width: 720, height: 400)) }
        try await s.shoot("today-answer", 9) { $0.look(0, CGRect(x: 330, y: 100, width: 720, height: 300), over: 1); $0.click(1.6, 600, 208); $0.type(2, "Leave them out"); $0.click(4.4, 990, 208) }
        try await s.shoot("today-job", 10) { $0.look(0, CGRect(x: 330, y: 60, width: 720, height: 420), over: 0.8); $0.click(1.6, 640, 182); $0.run(6) { cue("progress", ["text": "Checked 47 of 52 pages. Fixed the broken link on the about page."]) } }
        try await s.shoot("today-close", 3) { $0.click(0.5, 640, 160); $0.look(1, nil) }
        try await s.shoot("today-coming", 9) { $0.look(0.2, CGRect(x: 330, y: 260, width: 720, height: 300)); $0.glide(4, 1002, 420) }
        try await s.shoot("today-finished", 11) { $0.look(0, nil, over: 0.7); $0.scroll(0.6, to: 2000); $0.look(2.2, CGRect(x: 330, y: 340, width: 720, height: 360)); $0.click(4, 996, 371); $0.look(5.4, nil); $0.scroll(5.6, to: 4000); $0.glide(8.6, 998, 653) }
        s.close()
    }
    if want("tour") {
        model.previewCall(true, meeting: false); let s = try await page(.today)
        try await s.shoot("tour", 14) { for (i, y) in [292.0, 325, 358, 390, 454, 486, 518, 582, 615, 260].enumerated() { $0.click(1.2 + Double(i) * 1.22, 100, y) } }; s.close()
    }
    if want("conversation") {
        model.previewCall(false); let s = try await page(.conversation); try await s.shoot("conversation", 11) { $0.look(1, CGRect(x: 330, y: 90, width: 740, height: 420)); $0.look(6, CGRect(x: 330, y: 270, width: 740, height: 420)) }; s.close()
    }
    if want("memory") {
        model.previewCall(false); let s = try await page(.memory)
        try await s.shoot("memory-name", 8) { $0.look(1, CGRect(x: 330, y: 90, width: 720, height: 280)); $0.glide(4, 900, 164) }
        try await s.shoot("memory-list", 10) { $0.look(0, CGRect(x: 330, y: 200, width: 720, height: 350)); $0.glide(3, 640, 277); $0.glide(6, 640, 465); $0.run(5) { cue("remember", ["text": "Prefers morning meetings", "kind": "preference"]) } }
        try await s.shoot("memory-forget", 8) { $0.click(2.4, 1002, 277) }
        try await s.shoot("memory-add", 9) { $0.click(1.2, 600, 511); $0.type(1.6, "Allergic to cats"); $0.click(4, 973, 511) }
        try await s.shoot("memory-soul", 12) { stage in stage.look(0, nil, over: 0.6); stage.scroll(0.4, to: 2000); stage.look(1.6, CGRect(x: 330, y: 400, width: 720, height: 310)); stage.glide(3.4, 900, 612); stage.run(3.5) { stage.edit() }; stage.type(4, " You love a good pun."); stage.scroll(5.4, to: 4000, over: 0.5); stage.glide(8, 985, 660) }
        s.close()
    }
    if want("whiteboard") {
        model.previewCall(false); let s = try await page(.whiteboard, 2)
        try await s.shoot("board-diagram", 9) { $0.look(0.8, CGRect(x: 245, y: 105, width: 890, height: 520)) }
        try await s.shoot("board-change", 9) { $0.run(1.5) { cue("board", ["title": "How an order moves through the shop", "boxes": [["id": "customer", "label": "Customer", "icon": "user"], ["id": "site", "label": "Shop website", "color": "blue"], ["id": "pay", "label": "Payment", "icon": "logo:stripe"], ["id": "stock", "label": "In stock?", "shape": "diamond", "color": "yellow"], ["id": "wrap", "label": "Gift wrap", "icon": "gift", "color": "violet"], ["id": "pack", "label": "Pack it", "icon": "package", "color": "green"], ["id": "swift", "label": "Swift courier", "icon": "truck", "color": "orange"], ["id": "email", "label": "Say sorry", "icon": "mail", "color": "red"]], "arrows": [["from": "customer", "to": "site"], ["from": "site", "to": "pay"], ["from": "pay", "to": "stock"], ["from": "stock", "to": "wrap", "label": "yes"], ["from": "wrap", "to": "pack"], ["from": "stock", "to": "email", "label": "no", "dashed": true], ["from": "pack", "to": "swift"]]]) } }
        let list = { (ticks: Int) in cue("board", ["title": "Before the launch", "lists": [["items": ["Check every link", "Write the alt text", "Print the labels", "Tell the newsletter"].enumerated().map { ["text": $1, "done": $0 < ticks] }]]]) }
        try await s.shoot("board-list", 10) { $0.run(0.8) { list(0) }; $0.run(4.5) { list(1) }; $0.run(6.3) { list(2) } }
        try await s.shoot("board-table", 7) { $0.run(0.6) { cue("board", ["title": "Couriers", "table": [["Courier", "Under 2 kg", "Tracked", "Arrives"], ["Swift", "£3.10", "yes", "2 days"], ["ParcelGo", "£3.85", "yes", "1 day"], ["Royal", "£3.35", "no", "2 days"]]]) } }
        try await s.shoot("board-bars", 7) { $0.run(0.6) { cue("board", ["title": "Mugs sold", "bars": [["label": "October", "value": 84, "color": "blue"], ["label": "November", "value": 131, "color": "violet"], ["label": "December", "value": 203, "color": "green"]]]) } }
        try await s.shoot("board-picture", 7) { $0.run(0.6) { cue("board", ["title": "The new mug", "drawing": [["type": "rectangle", "x": 300, "y": 120, "width": 260, "height": 300, "color": "blue", "fill": true], ["type": "ellipse", "x": 300, "y": 90, "width": 260, "height": 60, "color": "blue"], ["type": "freedraw", "x": 560, "y": 180, "color": "blue", "points": [[0, 0], [70, 10], [100, 70], [80, 140], [0, 160]]], ["type": "freedraw", "x": 370, "y": 60, "color": "black", "points": [[0, 0], [12, -18], [0, -34], [12, -52]]], ["type": "freedraw", "x": 430, "y": 60, "color": "black", "points": [[0, 0], [12, -18], [0, -34], [12, -52]]], ["type": "text", "x": 350, "y": 250, "text": "Blue Kiln", "size": 36, "color": "blue"]]]) } }
        try await s.shoot("board-save", 9) { $0.run(0.2) { cue("board") }; $0.look(1.2, CGRect(x: 640, y: 480, width: 500, height: 230)); $0.glide(3.4, 1030, 680); $0.glide(6.4, 1103, 680) }
        s.close()
    }
    if want("appearance") {
        model.previewCall(false); UserDefaults.standard.set("dark", forKey: "theme"); let s = try await page(.appearance)
        try await s.shoot("look-colour", 11) { $0.look(0.6, CGRect(x: 330, y: 100, width: 720, height: 450)); for (i, x) in [706.0, 741, 811, 881, 671].enumerated() { $0.click(2.4 + Double(i) * 1.6, x, 470) } }
        try await s.shoot("look-head", 8) { stage in stage.glide(1.4, 831, 518); stage.over(1.8, 3.4) { k in model.restyle { $0.look.head = 0.635 + 0.45 * sin(k * 2 * .pi) }; }; for i in 0..<18 { stage.glide(1.8 + Double(i + 1) * 0.19, 831 + 118 * sin(Double(i + 1) / 18 * 2 * .pi), 518, over: 0.19) } }
        try await s.shoot("look-moods", 8) { $0.click(1.8, 656, 417); $0.click(3.2, 722, 417); $0.click(4.7, 790, 417); $0.click(7.4, 588, 417) }
        try await s.shoot("look-theme", 11) { stage in stage.look(0, nil, over: 0.6); stage.scroll(0.4, to: 4000); stage.click(2, 890, 437); stage.run(2.1) { stage.dark = false }; stage.click(4, 977, 437); stage.run(4.1) { stage.dark = true }; stage.click(6, 801, 437); stage.run(6.15) { stage.dark = NSApplication.shared.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua } }
        NSApplication.shared.appearance = NSAppearance(named: .darkAqua); s.dark = true
        try await s.shoot("look-desktop", 9) { $0.look(0, CGRect(x: 330, y: 340, width: 720, height: 370)); $0.glide(2, 998, 518); $0.click(5, 998, 646) }
        UserDefaults.standard.removeObject(forKey: "floating"); UserDefaults.standard.removeObject(forKey: "theme"); model.restyle { $0.look = Look() }; s.close()
    }
    if want("desktop") {
        Animator.pace = 1; defer { Animator.pace = Stage.pace }; var animator = Animator(); let window = Stage.backdrop(false)
        try draw("desktop", 9) { context, t in
            put(window, whole, in: context); context.setFillColor(CGColor(gray: 1, alpha: 0.5)); context.fill(CGRect(x: 0, y: 0, width: 1920, height: 44))
            for (i, r) in [CGRect(x: 170, y: 120, width: 1050, height: 690), CGRect(x: 760, y: 240, width: 860, height: 600)].enumerated() { context.saveGState(); context.setShadow(offset: CGSize(width: 0, height: -14), blur: 40, color: CGColor(gray: 0, alpha: 0.25)); context.addPath(CGPath(roundedRect: r, cornerWidth: 16, cornerHeight: 16, transform: nil)); context.setFillColor(CGColor(gray: i == 0 ? 0.97 : 1, alpha: 1)); context.fillPath(); context.restoreGState(); for (n, c) in [(1.0, 0.37, 0.34), (1.0, 0.74, 0.18), (0.16, 0.78, 0.25)].enumerated() { context.setFillColor(CGColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)); context.fillEllipse(in: CGRect(x: r.minX + 20 + Double(n) * 26, y: r.minY + 18, width: 15, height: 15)) }; for line in 0..<11 { context.setFillColor(CGColor(gray: 0.86, alpha: 1)); context.fill(CGRect(x: r.minX + 50, y: r.minY + 80 + Double(line) * 44, width: (r.width - 100) * [0.9, 0.7, 0.95, 0.5, 0.8, 0.92, 0.6, 0.88, 0.75, 0.4, 0.83][line], height: 14)) } }
            let k = Stage.ease((t - 3) / 1.6), x = 1560 - 560 * k, y = 640 - 90 * sin(k * .pi); if let her = Figure.image(animator.step(t < 1 ? .asleep : .listening, level: 0, time: t), width: 356, height: 400, look: .standard) { put(her, CGRect(x: x, y: y, width: 356, height: 400), in: context) }
            Stage.arrow(context, CGPoint(x: t < 3 ? 1900 - 160 * Stage.ease((t - 1.6) / 1.2) : x + 180, y: t < 3 ? 1000 - 120 * Stage.ease((t - 1.6) / 1.2) : y + 240), 1.7)
        }
    }
    if want("whatsapp") {
        model.previewCall(false); let s = try await page(.whatsapp)
        try await s.shoot("wa-on", 9) { $0.look(0.8, CGRect(x: 340, y: 90, width: 720, height: 340)); $0.glide(3, 1000, 143) }
        try await s.shoot("wa-numbers", 11) { $0.look(0, CGRect(x: 340, y: 240, width: 720, height: 210), over: 0.8); $0.click(3, 640, 405); $0.type(3.4, "+44 7700 900789"); $0.click(5.8, 1002, 405) }
        cue("whatsapp", ["state": "pairing"]); try await Task.sleep(for: .seconds(4))
        try await s.shoot("wa-pair", 11) { $0.look(0, nil, over: 0.7); $0.click(2.4, 985, 198); $0.look(4.6, CGRect(x: 340, y: 90, width: 720, height: 420)) }
        cue("whatsapp", ["state": "connected"]); model.pairing = false; s.close()
    }
    if want("sound") {
        model.previewCall(false); let s = try await page(.sound)
        try await s.shoot("sound-devices", 8) { $0.look(0.8, CGRect(x: 340, y: 90, width: 720, height: 300)); $0.glide(3, 890, 164); $0.glide(5.4, 890, 209) }
        try await s.shoot("sound-meeting", 9) { $0.look(0, CGRect(x: 340, y: 220, width: 720, height: 280)); $0.click(3, 1006, 308) }
        try await s.shoot("sound-apps", 9) { $0.glide(3, 1006, 429) }
        try await s.shoot("sound-keys", 7) { $0.look(0, CGRect(x: 340, y: 400, width: 720, height: 260)); $0.glide(2.4, 985, 565); $0.glide(5, 985, 612) }
        model.setMeeting(false); s.close()
    }
    let room = CIImage(contentsOf: URL(fileURLWithPath: dir + "/../room.png"))
    if want("camera"), let room {
        let camera = model.camera; model.previewCall(false); camera.bannerOn = false; camera.captionsOn = false; camera.placement = Placement(); camera.chosen = .thea; camera.annotationPlace = .wall; camera.signSpot = WallSpot(); camera.annotationSpot = WallSpot(x: 0.17, y: 0.22); UserDefaults.standard.set(false, forKey: "camera.fineTuning"); cue("board-on", ["on": false]); cue("board"); model.restyle { $0.banner = Banner() }
        let tall = CGSize(width: 1180, height: 880), stand = CGRect(x: 342, y: 26, width: 1236, height: 1236 * 880.0 / 1180); NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
        let s = Stage(MainWindow(model: model, page: .camera), size: tall, spot: stand, dir: dir); try await Task.sleep(for: .seconds(2.5)); let picture = CGRect(x: 235, y: 100, width: 910, height: 470), editor = CGRect(x: 235, y: 560, width: 910, height: 310)
        try await s.shoot("cam-empty", 11) { $0.look(1.6, picture); $0.glide(7, 905, 126) }
        camera.emptyRoom = FigureComposer().fit(room); let small = FigureComposer.people(in: try buffer(room)); let fitted = FigureComposer().fitted(Placement(), webcam: room, people: small, context: CIContext()); 
        try await s.shoot("cam-drag", 10) { stage in let start = camera.placement; @MainActor func pull(_ at: Double, _ from: (Double, Double), _ to: (Double, Double)) { stage.glide(at, 868 + from.0 * 694, 455 + from.1 * 390); for i in 1...20 { let e = Stage.ease(Double(i) / 20); stage.glide(at + 0.1 + Double(i) * 0.075, 868 + (from.0 + (to.0 - from.0) * e) * 694, 455 + (from.1 + (to.1 - from.1) * e) * 390, over: 0.075) }; stage.over(at + 0.1, 1.5) { k in let e = Stage.ease(k); camera.placement.x = start.x + from.0 + (to.0 - from.0) * e; camera.placement.y = start.y + from.1 + (to.1 - from.1) * e } }; pull(2.4, (0, 0), (-0.3, 0.03)); pull(6, (-0.3, 0.03), (0, 0)) }
        try await s.shoot("cam-fit", 9) { $0.look(0, CGRect(x: 235, y: 330, width: 910, height: 470)); $0.feign(3, 1077, 678); $0.over(3.4, 1.2) { k in var next = fitted.placement; let e = Stage.ease(k), old = Placement(); next.x = old.x + (fitted.placement.x - old.x) * e; next.y = old.y + (fitted.placement.y - old.y) * e; next.horizon = old.horizon + (fitted.placement.horizon - old.horizon) * e; camera.placement = next } }
        try await s.shoot("cam-size", 8) { $0.glide(1.4, 957, 729); $0.over(1.8, 3.6) { k in camera.placement.height = 0.5 + 0.32 * sin(k * 2 * .pi) }; for i in 0..<18 { $0.glide(1.8 + Double(i + 1) * 0.2, 957 + 96 * sin(Double(i + 1) / 18 * 2 * .pi), 729, over: 0.2) } }
        try await s.shoot("cam-fine", 16) { $0.click(1, 307, 774); $0.look(1.2, nil); $0.scroll(1.5, to: 4000); $0.click(3.4, 1102, 728); $0.over(3.8, 2.4) { k in camera.placement.lamp = Placement.Lamp(around: -120 + 240 * k, high: 40) }; $0.glide(3.9, 930, 773); $0.glide(7.4, 960, 863); $0.over(7.6, 2) { k in camera.placement.shadow = 0.7 + 0.3 * sin(k * 2 * .pi) }; $0.glide(10.6, 982, 683); $0.over(10.8, 2.4) { k in camera.placement.horizon = fitted.placement.horizon + 0.16 * sin(k * 2 * .pi) }; $0.run(14) { camera.placement = fitted.placement }; $0.glide(14.6, 1102, 818) }
        try await s.shoot("cam-corner", 7) { $0.scroll(0, to: 0, over: 0.7); $0.look(0, CGRect(x: 235, y: 330, width: 910, height: 470)); $0.click(2.2, 1089, 630); $0.click(5, 1001, 630) }
        UserDefaults.standard.set(false, forKey: "camera.fineTuning")
        try await s.shoot("cam-banner", 12) { $0.look(0, picture); $0.click(1.4, 1010, 241); $0.click(2.8, 1124, 241); $0.look(4, nil); $0.click(6, 964, 678); $0.click(7.6, 859, 678); $0.click(9.4, 973, 726) }
        try await s.shoot("cam-words", 9) { stage in stage.click(1.2, 968, 630); stage.run(1.5) { (stage.window.firstResponder as? NSTextView)?.selectAll(nil) }; stage.type(1.9, "Thea is taking notes"); stage.glide(4.4, 944, 771); stage.over(4.8, 2) { k in model.restyle { $0.banner.size = 1 + 0.6 * sin(k * .pi) } }; stage.glide(8, 1117, 816) }
        try await s.shoot("cam-sign", 11) { stage in stage.click(1, 1080, 726); stage.run(1.1) { camera.signSpot.x = 0.6; camera.signSpot.y = 0.17 }; stage.look(2.2, picture); stage.glide(5, 661, 218); for i in 1...20 { let e = Stage.ease(Double(i) / 20); stage.glide(5.1 + Double(i) * 0.075, 661 + 90 * e, 218 + 16 * e, over: 0.075) }; stage.over(5.1, 1.5) { k in let e = Stage.ease(k); camera.signSpot.x = 0.6 + 0.13 * e; camera.signSpot.y = 0.17 + 0.04 * e } }
        try await s.shoot("cam-board", 13) { $0.run(0) { camera.signSpot.x = 0.8; camera.signSpot.y = 0.16 }; $0.click(1.2, 1010, 303); $0.feign(2.4, 1124, 303); $0.run(2.5) { model.setWhiteboardOnCamera(true); camera.annotationSpot.x = 0.17; camera.annotationSpot.y = 0.22 }; $0.look(3.6, nil); $0.click(5.6, 968, 630) }
        try await s.shoot("cam-captions", 9) { $0.look(0, picture); $0.feign(0.8, 1124, 241); $0.run(0.9) { camera.bannerOn = false }; $0.feign(1.8, 1124, 303); $0.run(1.9) { model.setWhiteboardOnCamera(false) }; $0.click(3, 1010, 365); $0.click(4.2, 1124, 365) }
        s.close(); camera.captionsOn = false; camera.bannerOn = false; cue("board-on", ["on": false])
    }
    if want("room"), let room {
        Animator.pace = 1; defer { Animator.pace = Stage.pace }
        let composer = FigureComposer(), context = CIContext(), small = try buffer(room), people = FigureComposer.people(in: small), faces = FigureComposer.faces(in: small), place = composer.fitted(Placement(), webcam: room, people: people, context: context).placement, board = AnnotationPage()
        func shot(_ name: String, _ seconds: Double, voice: Voice? = nil, _ change: (Double, inout Placement) -> (items: [(CIImage, Depth)], top: CIImage?) = { _, _ in ([], nil) }) throws {
            var animator = Animator(); for i in 0..<60 { _ = animator.step(.listening, level: 0, time: Double(i) / 30 - 2) }; let reel = try Reel(dir + "/\(name).mp4"), grow = CGAffineTransform(scaleX: 1.5, y: 1.5)
            for frame in 0..<Int(seconds * 30) {
                let t = Double(frame) / 30; var now = place; let extra = change(t, &now); now = now.valid; let talking = voice?.speaking(t) == true, light = { () -> RoomLight in let found = composer.light(in: room, placement: now, context: context); return found }()
                var image = composer.image(webcam: room, pose: animator.step(talking ? .talking : .listening, level: Double(voice?.level(t) ?? 0), time: t), placement: now, light: light, people: people, faces: faces, items: extra.items.map { (layer: $0.0, depth: $0.1) }); if let top = extra.top { image = top.composited(over: image) }
                reel.add(context.createCGImage(image.samplingLinear().transformed(by: grow), from: CGRect(x: 0, y: 0, width: 1920, height: 1080), format: .BGRA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)!)
            }
            try reel.close(); print("\(name): drawn")
        }
        func strip(_ banner: Banner) -> CIImage? { banner.image().map { CIImage(cgImage: $0) }.map { $0.transformed(by: CGAffineTransform(translationX: 0, y: 720 - $0.extent.height)) } }
        try shot("room-her", 10)
        let hello = Voice(voices + "hello.wav"); try shot("room-hello", hello.seconds + 1.5, voice: hello)
        try shot("room-walk", 11) { t, p in p.x = place.x - 0.5 * Stage.ease(t / 4.5) + 0.5 * Stage.ease((t - 6) / 4.5); p.y = place.y - 0.03 * sin(min(1, max(0, t / 10)) * .pi); return ([], nil) }
        var pill = Banner(); pill.shape = .pill; pill.color = "#3E7BFA"; pill.text = "Thea is taking notes"; let bars = [strip(Banner()), strip(pill)], painter = WallPainter(), light = composer.light(in: room, placement: place, context: context)
        var sign = Banner(); sign.shape = .sign; let hung = sign.wallItem(WallSpot(x: 0.62, y: 0.17)).flatMap { painter.layer($0, placement: place, light: light) }
        try shot("room-banner", 12) { t, _ in t < 0.4 ? ([], nil) : t < 2 ? ([], bars[0]) : t < 3.4 ? ([], bars[1]) : (hung.map { [($0, Depth.back)] } ?? [], nil) }
        let drawing = try await drawn(model, board, "board"), listing = drawing
        if let glass = await board.draw(drawing, on: .glass), let sheet = await board.draw(listing, on: .board) {
            let over = AnnotationPage.glass(glass, placement: place, look: .standard, size: 1, clear: 0), wall = WallPainter().layer(WallItem(face: sheet, kind: .whiteboard, spot: WallSpot(x: 0.68, y: 0.25), width: 0.4), placement: place, light: light)
            try shot("room-glass", 9) { t, _ in (t < 1 ? [] : [(over, Depth.head)], nil) }
            try shot("room-wall", 9) { t, _ in (t < 1 ? [] : wall.map { [($0, Depth.back)] } ?? [], nil) }
        }
        let line = "I'm Thea, your quietly capable assistant, here to help Blue Kiln and you keep things moving without a lot of fuss.".split(separator: " ")
        try shot("room-captions", hello.seconds + 2, voice: hello) { t, p in let n = min(line.count, Int(t / hello.seconds * Double(line.count)) + 1); return ([], Caption(line.prefix(n).joined(separator: " "), place: .bubble, placement: place, look: .standard).map { CIImage(cgImage: $0.image).transformed(by: CGAffineTransform(translationX: $0.corner.x, y: 720 - $0.corner.y - CGFloat($0.image.height))) }) }
    }
    if want("server") {
        model.previewCall(false); let s = try await page(.server)
        try await s.shoot("server-connection", 10) { $0.look(0.8, CGRect(x: 330, y: 90, width: 720, height: 280)); $0.glide(3.4, 986, 179); $0.glide(6.4, 860, 236) }
        try await s.shoot("server-voice", 13) { $0.look(0, CGRect(x: 330, y: 270, width: 720, height: 280)); $0.glide(2.4, 860, 348); $0.glide(4.6, 860, 393); $0.glide(6.8, 900, 438); $0.glide(9, 1008, 480) }
        try await s.shoot("server-save", 9) { $0.click(1.4, 1008, 479); $0.click(2.2, 1008, 479); $0.click(3, 1008, 479); $0.click(5.4, 995, 527) }
        try await s.shoot("server-brain", 9) { $0.look(0, nil, over: 0.5); $0.scroll(0.2, to: 330); $0.look(1, CGRect(x: 330, y: 190, width: 720, height: 190)); $0.glide(3.4, 900, 265); $0.glide(6, 900, 310) }
        try await s.shoot("server-workers", 14) { $0.look(0, CGRect(x: 330, y: 340, width: 720, height: 340)); $0.glide(1.6, 1000, 409); $0.glide(3.8, 900, 458); $0.glide(6, 1008, 548); $0.glide(8.4, 1000, 598); $0.glide(11, 1008, 647) }
        try await s.shoot("server-backups", 11) { $0.look(0, nil, over: 0.5); $0.scroll(0.2, to: 900); $0.look(1.2, CGRect(x: 330, y: 440, width: 720, height: 270)); $0.glide(4, 1000, 600); $0.glide(7, 940, 650) }
        s.close()
    }
    if want("updates") {
        model.previewCall(false); let s = try await page(.updates)
        try await s.shoot("updates-all", 9) { $0.look(0.8, CGRect(x: 340, y: 90, width: 720, height: 260)) }
        try await s.shoot("updates-open", 9) { $0.click(1.6, 700, 142); $0.glide(5.4, 425, 177) }
        s.close()
    }
    model.previewCall(false)
}
private var made: [String: CGImage] = [:]
private func icon(_ colour: String, _ style: Figure.IconStyle) -> CGImage? { let key = colour + style.rawValue; if made[key] == nil { made[key] = Figure.appIcon(512, full: true, look: Look(color: colour), style: style) }; return made[key] }
/// The room at the size the app looks for people in.
func buffer(_ room: CIImage) throws -> CVPixelBuffer { var made: CVPixelBuffer?; CVPixelBufferCreate(nil, 640, 360, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made); guard let made else { throw FeedError("No picture buffer.") }; CIContext().render(FigureComposer().fit(room).transformed(by: CGAffineTransform(scaleX: 0.5, y: 0.5)), to: made); return made }
@MainActor private func drawn(_ model: AppModel, _ page: AnnotationPage, _ name: String) async throws -> Annotation { cue(name); try await Task.sleep(for: .seconds(1.5)); guard let content = model.whiteboard.content else { throw FeedError("The board is empty.") }; return content }

import Foundation

/// What is on Thea's whiteboard. The server has already made it safe and drawn its icons in.
public struct Annotation: Decodable, Equatable {
    public let html: String; public let width: String; public let ends: Double?
    /// A hand-drawn sketch, meant for white.
    public let paper: Bool?
    public init(html: String, width: String, ends: Double? = nil, paper: Bool? = nil) { self.html = html; self.width = width; self.ends = ends; self.paper = paper }
}
/// `on`: Thea may show it in the camera picture. `live`: it is showing there now, only ever in a meeting.
public struct WhiteboardView: Decodable, Equatable { public var on: Bool, live: Bool; public var content: Annotation?; public init(on: Bool = false, live: Bool = false, content: Annotation? = nil) { self.on = on; self.live = live; self.content = content } }

#if os(macOS)
import AppKit
import CoreImage
import SwiftUI
import TheaFigure
import WebKit

/// Turns annotation HTML into a picture. Scripts and all loading are off here as well as being removed by the server.
@MainActor public final class AnnotationPage: NSObject, WKNavigationDelegate {
    /// A panel over the camera, something on the wall, or drawing straight onto the whole picture.
    public enum Surface { case panel, wall, glass }
    private var view: WKWebView?, loaded: CheckedContinuation<Void, Never>?, showing: String?
    private static let widths = ["small": 420.0, "medium": 600.0, "large": 860.0]

    private func page() async -> WKWebView? {
        if let view { return view }
        let setup = WKWebViewConfiguration(); setup.websiteDataStore = .nonPersistent(); setup.defaultWebpagePreferences.allowsContentJavaScript = false
        let rules = #"[{"trigger":{"url-filter":".*"},"action":{"type":"block"}},{"trigger":{"url-filter":"^about:"},"action":{"type":"ignore-previous-rules"}},{"trigger":{"url-filter":"^data:"},"action":{"type":"ignore-previous-rules"}}]"#
        // Nothing is drawn unless this is in force.
        guard let list = try? await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "thea-nothing-loads", encodedContentRuleList: rules) else { NSLog("Annotations are unavailable: the block on loading could not be set up."); return nil }
        setup.userContentController.add(list)
        let made = WKWebView(frame: CGRect(x: 0, y: 0, width: 600, height: 400), configuration: setup); made.navigationDelegate = self; made.setValue(false, forKey: "drawsBackground"); view = made; return made
    }
    public nonisolated func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy { await MainActor.run { action.navigationType == .other && (action.request.url?.scheme == "about" || action.request.url == nil) ? .allow : .cancel } }
    public nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { Task { @MainActor in self.finish() } }
    public nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { Task { @MainActor in self.finish() } }
    public nonisolated func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { Task { @MainActor in self.view = nil; self.showing = nil; self.finish() } }
    private func finish() { let waiting = loaded; loaded = nil; waiting?.resume() }

    public func draw(_ annotation: Annotation, look: Look, on surface: Surface, now: Date = Date()) async -> CGImage? {
        guard let view = await page() else { return nil }
        let width = surface == .glass ? Double(FigureComposer.size.width) : Self.widths[annotation.width] ?? 600, document = Self.document(annotation, look: look, width: width, on: surface)
        if showing != document {
            showing = document; view.frame = CGRect(x: 0, y: 0, width: width, height: 200)
            await withCheckedContinuation { done in finish(); loaded = done; view.loadHTMLString(document, baseURL: nil); Task { try? await Task.sleep(for: .seconds(4)); if self.loaded != nil, self.showing == document { self.finish() } } }
        }
        guard showing == document else { return nil }
        if annotation.ends != nil { _ = try? await view.evaluateJavaScript(Self.tick(now), in: nil, contentWorld: .defaultClient) }
        let measured = try? await view.evaluateJavaScript("document.getElementById('thea').getBoundingClientRect().height", in: nil, contentWorld: .defaultClient) as? Double, height = min(1400, max(40, ceil(measured ?? 300)))
        if view.frame.height != height { view.frame = CGRect(x: 0, y: 0, width: width, height: height) }
        let how = WKSnapshotConfiguration(); how.rect = CGRect(x: 0, y: 0, width: width, height: height); how.snapshotWidth = NSNumber(value: width * 1.5); how.afterScreenUpdates = true
        guard let picture = try? await view.takeSnapshot(configuration: how), showing == document else { return nil }
        return picture.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
    static func tick(_ now: Date) -> String {
        "document.querySelectorAll('[data-ends]').forEach(e=>{const s=Math.max(0,Math.ceil((+e.dataset.ends-\(Int(now.timeIntervalSince1970 * 1000)))/1000)),h=Math.floor(s/3600),m=Math.floor(s/60)%60,p=n=>String(n).padStart(2,'0');e.textContent=s?(h?h+':'+p(m):m)+':'+p(s%60):\"Time's up\";e.classList.toggle('late',s<=10)});true"
    }
    static func document(_ annotation: Annotation, look: Look, width: Double, on surface: Surface) -> String {
        let paper = annotation.paper == true, wide = surface == .wall
        // Over the camera, a wide sketch sits low, clear of the face.
        let html = surface == .glass ? annotation.html.replacingOccurrences(of: "<svg class=\"sketch\"", with: "<svg class=\"sketch\" preserveAspectRatio=\"xMidYMax meet\"") : annotation.html
        return
        """
        <!doctype html><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:"><style>
        :root{--accent:\(Look.hex(look.accent));--pale:\(Look.hex(look.pale));--ink:#fff;--muted:rgba(255,255,255,.62);--panel:#12121c;--good:#4fd38a;--warn:#ffc53d;--bad:#ff6b6b}
        *{box-sizing:border-box}html,body{margin:0;background:\(surface == .glass ? "transparent" : paper ? "#fff" : "var(--panel)")}body{color:var(--ink);font:500 26px/1.3 -apple-system,system-ui,sans-serif;-webkit-font-smoothing:antialiased;overflow:hidden}
        #thea{width:\(Int(width))px;padding:\(paper ? (surface == .glass ? "34px 40px" : "22px 24px") : "26px 30px");\(surface == .glass ? "height:720px;" : wide && paper ? "height:\(Int(width * 0.6))px;" : wide ? "min-height:\(Int(width * 0.5625))px;display:flex;flex-direction:column;justify-content:center;" : "")overflow:hidden;overflow-wrap:break-word}
        h1,h2,h3,p,ul,ol,table,figure{margin:0 0 14px}#thea>:last-child{margin-bottom:0}h1,.h1{font-size:36px;line-height:1.15;font-weight:750;color:var(--pale)}h2,.h2{font-size:29px;font-weight:700;color:var(--pale)}h3,.h3{font-size:25px;font-weight:700}.h1,.h2,.h3{margin-bottom:14px}
        .muted{color:var(--muted)}.center{text-align:center}.row{display:flex;gap:16px;align-items:center;justify-content:center}.col{display:flex;flex-direction:column;gap:14px;align-items:stretch}.col>.arrow,.col>.icon{align-self:center}.row>.col{flex:0 1 auto}.grid{display:grid;grid-template-columns:repeat(var(--cols,2),minmax(0,1fr));gap:14px}
        .card,.node{background:rgba(255,255,255,.085);border:1.5px solid rgba(255,255,255,.13);border-radius:16px;padding:14px 16px}.node{display:flex;flex-direction:column;align-items:center;justify-content:center;gap:8px;text-align:center;font-size:21px;line-height:1.2;font-weight:600;min-width:112px}.node .icon{width:52px;height:52px;margin:0}
        .group{position:relative;border:2px dashed color-mix(in srgb,var(--pale) 55%,transparent);border-radius:18px;padding:38px 16px 16px}.group::before{content:attr(data-label);position:absolute;top:9px;left:16px;font-size:18px;font-weight:650;color:var(--pale)}
        .icon{width:1.25em;height:1.25em;vertical-align:-.25em;flex:none}.icon.large{width:60px;height:60px}.icon.huge{width:112px;height:112px}
        .arrow{flex:none;position:relative;width:46px;height:4px;border-radius:2px;background:var(--pale);font-size:0;color:transparent}.arrow>*{display:none}.arrow::after{content:"";position:absolute;right:-3px;top:-7px;border-left:14px solid var(--pale);border-top:9px solid transparent;border-bottom:9px solid transparent}.arrow.down{width:4px;height:36px}.arrow.down::after{right:auto;left:-7px;top:auto;bottom:-3px;border-top:14px solid var(--pale);border-left:9px solid transparent;border-right:9px solid transparent;border-bottom:0}
        .tag{display:inline-block;background:var(--accent);border-radius:99px;padding:3px 14px;font-size:20px;font-weight:650}.big{display:block;text-align:center;font-size:104px;line-height:1.05;font-weight:780;font-variant-numeric:tabular-nums;letter-spacing:-.02em}.late{color:#ff9e59}
        .bar{height:22px;border-radius:11px;background:linear-gradient(90deg,var(--accent),var(--pale)) 0/var(--value,50%) 100% no-repeat rgba(255,255,255,.12)}
        ul,ol{padding-left:1.1em}li{margin:7px 0}ul.ticks{list-style:none;padding:0}ul.ticks li{position:relative;padding-left:42px}ul.ticks li::before{content:"";position:absolute;left:0;top:4px;width:26px;height:26px;border:2.5px solid var(--pale);border-radius:50%}ul.ticks li.done{color:var(--muted);text-decoration:line-through}ul.ticks li.done::before{content:"\\2713";background:var(--accent);border-color:var(--accent);color:#fff;font:800 19px/26px system-ui;text-align:center;text-decoration:none}
        table{width:100%;border-collapse:collapse;font-size:23px}th{color:var(--pale);text-align:left;font-weight:700;border-bottom:2px solid rgba(255,255,255,.35)}td{border-bottom:1px solid rgba(255,255,255,.14)}th,td{padding:8px 10px 8px 0}svg:not(.icon){max-width:100%}svg.sketch{display:block;width:100%;height:\(surface == .panel ? "auto" : "100%")}\(surface == .glass ? ".sketch .pad{fill:#fff;opacity:.88}.sketch .veil{fill:#fff;opacity:.13}.sketch text{paint-order:stroke;stroke:#fff;stroke-width:7px;stroke-linejoin:round}.sketch path:not(.pad){filter:drop-shadow(0 0 1.5px #fff) drop-shadow(0 0 1.5px #fff) drop-shadow(0 0 3px #fff)}" : ".sketch .pad,.sketch .veil{display:none}")img{max-width:100%}
        </style><body><div id="thea">\(html)</div>
        """
    }
    /// A sketch over the whole camera picture. Smaller sizes tuck into the corner away from Thea.
    public static func glass(_ page: CGImage, placement: Placement, look: Look, size: Double, clear: CGFloat) -> CIImage {
        let frame = FigureComposer.size, k = min(1, size) * Double((frame.height - clear) / frame.height), w = Double(frame.width) * k, left = Caption.head(placement.valid, look: look).center.x >= frame.width / 2
        return CIImage(cgImage: page).transformed(by: CGAffineTransform(scaleX: w / Double(page.width), y: w / Double(page.width))).transformed(by: CGAffineTransform(translationX: k > 0.97 || clear > 0 && size >= 1 ? (frame.width - w) / 2 : left ? 0 : frame.width - w, y: frame.height - clear - Double(page.height) * w / Double(page.width)))
    }
    /// A rounded panel over the camera picture, opposite Thea, scaled to fit.
    public static func panel(_ page: CGImage, placement: Placement, look: Look, size: Double, clear: CGFloat, foot: CGFloat) -> CIImage? {
        let frame = FigureComposer.size, natural = CGSize(width: CGFloat(page.width) / 1.5, height: CGFloat(page.height) / 1.5), room = CGSize(width: frame.width * min(0.62, 0.38 * max(1, size)), height: frame.height - clear - foot - 36), scale = min(size * 0.86, room.width / natural.width, room.height / natural.height), w = ceil(natural.width * scale), h = ceil(natural.height * scale)
        guard w > 1, h > 1, let context = CGContext(data: nil, width: Int(w), height: Int(h), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let all = CGRect(x: 0, y: 0, width: w, height: h); context.addPath(CGPath(roundedRect: all, cornerWidth: 20, cornerHeight: 20, transform: nil)); context.clip(); context.interpolationQuality = .high; context.setAlpha(0.93); context.draw(page, in: all); guard let made = context.makeImage() else { return nil }
        let left = Caption.head(placement.valid, look: look).center.x >= frame.width / 2
        return CIImage(cgImage: made).transformed(by: CGAffineTransform(translationX: left ? 24 : frame.width - w - 24, y: frame.height - clear - 18 - h))
    }
}

public enum AnnotationPlace: String, CaseIterable { case camera, wall }
/// Where something sits between the lens and the people in the picture.
public enum Depth: String, CaseIterable, Sendable { case front, head, back }

struct WhiteboardCameraCard: View {
    @ObservedObject var model: AppModel
    @ObservedObject var camera: TheaCamera
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: Binding(get: { model.whiteboard.on }, set: { model.setWhiteboardOnCamera($0) })) { VStack(alignment: .leading, spacing: 3) { Text("Whiteboard on camera").font(.system(size: 14, weight: .semibold)); Text("Lets Thea show her whiteboard in your picture during a meeting, when you ask. You can leave this on. What was written before a meeting never appears by itself.").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }.frame(maxWidth: .infinity, alignment: .leading) }.toggleStyle(.switch).disabled(!model.online)
            if model.whiteboard.on {
                FormRow("Where") { Picker("", selection: $camera.annotationPlace) { Text("Over the picture").tag(AnnotationPlace.camera); Text("On the wall").tag(AnnotationPlace.wall) }.pickerStyle(.segmented).labelsHidden().frame(width: 300) }
                if camera.annotationPlace == .camera { EndsRow("Size", $camera.annotationSize, 0.6...1.6, "Small", "Large"); FormRow("Layer") { Picker("", selection: $camera.annotationDepth) { Text("Behind my head").tag(Depth.head); Text("Behind me").tag(Depth.back); Text("In front").tag(Depth.front) }.pickerStyle(.segmented).labelsHidden().frame(width: 330) } } else { WallControls(model: model, camera: camera, thing: .annotation) }
                Button("Try it in the preview") { camera.sample(model.whiteboard.content) }.disabled(!camera.previewing || camera.watched || model.whiteboard.live).help("Only you see this")
            }
        }.font(.system(size: 13)).card()
    }
}

/// Thea's whiteboard as it stands, whether or not a meeting is going on.
struct WhiteboardPage: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var appearance = Appearance.shared
    @State private var picture: CGImage?
    @State private var page = AnnotationPage()
    @State private var wiping = false
    private var board: WhiteboardView { model.whiteboard }
    private struct Wanted: Equatable { let content: Annotation?, look: Look }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            surface
            HStack(spacing: 10) {
                if model.meeting, model.inCall {
                    if board.live { Button("Take off camera") { model.present(false) }.buttonStyle(.borderedProminent) }
                    else { Button("Show in meeting") { if !board.on { model.setWhiteboardOnCamera(true) }; model.present(true) }.buttonStyle(.borderedProminent).disabled(board.content == nil) }
                }
                if board.live { StatusPill(text: "On camera now", color: .orange) }
                Spacer()
                Button("Save for Excalidraw…", action: model.saveSketch).disabled(board.content?.paper != true).help("Opens in Excalidraw, with every box and arrow still separate")
                Button("Save picture…") { if let picture { model.savePicture(picture) } }.disabled(picture == nil)
                Button("Wipe…") { wiping = true }.disabled(board.content == nil)
            }
            Text(board.content == nil ? "Ask Thea to draw or write something, by voice or on WhatsApp: “sketch how our app fits together”, “write up a packing list”." : "Ask her to change it: “add a cache in front”, “tick off the first one”, “start again”.").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .confirmationDialog("Wipe the whiteboard?", isPresented: $wiping) { Button("Wipe", role: .destructive, action: model.wipeWhiteboard) } message: { Text("This cannot be undone. Save it first if you want to keep it.") }
        .task(id: Wanted(content: board.content, look: appearance.look)) { await draw() }
    }
    private var surface: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5).fill(board.content != nil && board.content?.paper != true ? Color(red: 0.05, green: 0.055, blue: 0.075) : Color(white: 0.985))
            if let picture { Image(decorative: picture, scale: 1).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 5)).accessibilityLabel("What is on the whiteboard") }
            else if board.content == nil { Text("Nothing on it yet").font(.system(size: 15)).foregroundStyle(Color(white: 0.6)) }
        }
        .aspectRatio(1 / 0.6, contentMode: .fit).padding(9)
        .background(LinearGradient(colors: [Color(white: 0.86), Color(white: 0.6), Color(white: 0.78)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 10)).shadow(color: .black.opacity(0.45), radius: 14, y: 8)
    }
    private func draw() async {
        guard let content = board.content else { picture = nil; return }
        repeat {
            if let made = await page.draw(content, look: appearance.look, on: .wall), !Task.isCancelled { picture = made }
            guard let ends = content.ends, ends / 1000 + 1 > Date().timeIntervalSince1970 else { return }
            try? await Task.sleep(for: .seconds(1 - Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 1) + 0.02))
        } while !Task.isCancelled
    }
}
/// The same controls Thea has, for anything on the wall.
struct WallControls: View {
    @ObservedObject var model: AppModel
    @ObservedObject var camera: TheaCamera
    let thing: TheaCamera.Hung
    private var spot: Binding<WallSpot> { thing == .sign ? $camera.signSpot : $camera.annotationSpot }
    private var size: Binding<Double> { thing == .sign ? Binding(get: { model.style.banner.size }, set: { size in model.restyle { $0.banner.size = size } }) : $camera.annotationSize }
    var body: some View {
        Text(camera.previewing ? "Drag it in the preview to hang it somewhere else." : "Turn on Preview to drag it where you want.").font(.system(size: 12)).foregroundStyle(.secondary)
        HStack { Button(camera.fitting ? "Looking…" : "Find a clear wall") { camera.hang(thing) }.buttonStyle(.borderedProminent).disabled(camera.fitting || !(camera.previewing || camera.watched)); Spacer(); Button("Reset") { spot.wrappedValue = thing.start; size.wrappedValue = 1 }.controlSize(.small) }
        if let note = camera.hangNote, note.thing == thing { Text(note.text).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        EndsRow("Size", size, 0.6...1.8, "Small", "Large")
        EndsRow("Wall angle", Binding(get: { -spot.wrappedValue.turn }, set: { spot.wrappedValue.turn = -$0 }), -65...65, "Left wall", "Right wall")
        EndsRow("Camera angle", $camera.placement.horizon, -0.3...0.55, "Looks down", "Level")
        LampRows(lamp: spot.lamp)
        EndsRow("Shadow", spot.shadow, 0...1, "Faint", "Strong")
        SwitchRow("Let people pass in front of it", spot.behindPeople)
    }
}
#endif

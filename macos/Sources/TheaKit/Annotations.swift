import Foundation

/// What is on Thea's whiteboard: one Excalidraw drawing, with its font and icons inside.
public struct Annotation: Decodable, Equatable { public let html: String; public init(html: String) { self.html = html } }
/// `on`: it is showing in the camera picture.
public struct WhiteboardView: Decodable, Equatable { public var on: Bool; public var content: Annotation?; public init(on: Bool = false, content: Annotation? = nil) { self.on = on; self.content = content } }

#if os(macOS)
import AppKit
import CoreImage
import SwiftUI
import TheaFigure
import WebKit

/// Turns a drawing into a picture. Scripts and all loading are off.
@MainActor public final class AnnotationPage: NSObject, WKNavigationDelegate {
    /// The white board itself, or drawing straight onto the whole camera picture.
    public enum Surface { case board, glass; var size: CGSize { self == .glass ? FigureComposer.size : CGSize(width: 860, height: 516) } }
    private var view: WKWebView?, loaded: CheckedContinuation<Void, Never>?, showing: String?

    private func page() async -> WKWebView? {
        if let view { return view }
        let setup = WKWebViewConfiguration(); setup.websiteDataStore = .nonPersistent(); setup.defaultWebpagePreferences.allowsContentJavaScript = false
        let rules = #"[{"trigger":{"url-filter":".*"},"action":{"type":"block"}},{"trigger":{"url-filter":"^about:"},"action":{"type":"ignore-previous-rules"}},{"trigger":{"url-filter":"^data:"},"action":{"type":"ignore-previous-rules"}}]"#
        // Nothing is drawn unless this is in force.
        guard let list = try? await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "thea-nothing-loads", encodedContentRuleList: rules) else { NSLog("The whiteboard is unavailable: the block on loading could not be set up."); return nil }
        setup.userContentController.add(list)
        let made = WKWebView(frame: CGRect(x: 0, y: 0, width: 860, height: 516), configuration: setup); made.navigationDelegate = self; made.setValue(false, forKey: "drawsBackground"); view = made; return made
    }
    public nonisolated func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy { await MainActor.run { action.navigationType == .other && (action.request.url?.scheme == "about" || action.request.url == nil) ? .allow : .cancel } }
    public nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { Task { @MainActor in self.finish() } }
    public nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { Task { @MainActor in self.finish() } }
    public nonisolated func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { Task { @MainActor in self.view = nil; self.showing = nil; self.finish() } }
    private func finish() { let waiting = loaded; loaded = nil; waiting?.resume() }

    public func draw(_ annotation: Annotation, on surface: Surface) async -> CGImage? {
        guard let view = await page() else { return nil }
        let size = surface.size, document = Self.document(annotation, on: surface)
        if showing != document {
            showing = document; view.frame = CGRect(origin: .zero, size: size)
            await withCheckedContinuation { done in finish(); loaded = done; view.loadHTMLString(document, baseURL: nil); Task { try? await Task.sleep(for: .seconds(4)); if self.loaded != nil, self.showing == document { self.finish() } } }
        }
        let how = WKSnapshotConfiguration(); how.rect = CGRect(origin: .zero, size: size); how.snapshotWidth = NSNumber(value: Double(size.width) * 1.5); how.afterScreenUpdates = true
        guard showing == document, let picture = try? await view.takeSnapshot(configuration: how), showing == document else { return nil }
        return picture.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
    static func document(_ annotation: Annotation, on surface: Surface) -> String {
        let glass = surface == .glass
        // Over the camera, a wide drawing sits low, clear of the face.
        let html = glass ? annotation.html.replacingOccurrences(of: "<svg class=\"sketch\"", with: "<svg class=\"sketch\" preserveAspectRatio=\"xMidYMax meet\"") : annotation.html
        return
        """
        <!doctype html><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:"><style>
        *{box-sizing:border-box}html,body{margin:0;overflow:hidden;background:\(glass ? "transparent" : "#fff")}
        #thea{width:\(Int(surface.size.width))px;height:\(Int(surface.size.height))px;padding:\(glass ? "34px 40px" : "22px 24px");overflow:hidden}svg.sketch{display:block;width:100%;height:100%}
        \(glass ? ".sketch .pad{fill:#fff;opacity:.88}.sketch .veil{fill:#fff;opacity:.13}.sketch text{paint-order:stroke;stroke:#fff;stroke-width:7px;stroke-linejoin:round}.sketch path:not(.pad){filter:drop-shadow(0 0 1.5px #fff) drop-shadow(0 0 1.5px #fff) drop-shadow(0 0 3px #fff)}" : ".sketch .pad,.sketch .veil{display:none}")
        </style><body><div id="thea">\(html)</div>
        """
    }
    /// A sketch over the whole camera picture. Smaller sizes tuck into the corner away from Thea.
    public static func glass(_ page: CGImage, placement: Placement, look: Look, size: Double, clear: CGFloat) -> CIImage {
        let frame = FigureComposer.size, k = min(1, size) * Double((frame.height - clear) / frame.height), w = Double(frame.width) * k, left = Caption.head(placement.valid, look: look).center.x >= frame.width / 2
        return CIImage(cgImage: page).transformed(by: CGAffineTransform(scaleX: w / Double(page.width), y: w / Double(page.width))).transformed(by: CGAffineTransform(translationX: k > 0.97 || clear > 0 && size >= 1 ? (frame.width - w) / 2 : left ? 0 : frame.width - w, y: frame.height - clear - Double(page.height) * w / Double(page.width)))
    }
}

public enum AnnotationPlace: String, CaseIterable { case camera, wall }
/// Where something sits between the lens and the people in the picture.
public enum Depth: String, CaseIterable, Sendable { case front, head, back }

/// One switch, like the banner's: on is showing.
struct WhiteboardCameraCard: View {
    @ObservedObject var model: AppModel
    @ObservedObject var camera: TheaCamera
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: Binding(get: { model.whiteboard.on }, set: { model.setWhiteboardOnCamera($0) })) { VStack(alignment: .leading, spacing: 3) { Text("Whiteboard").font(.system(size: 14, weight: .semibold)); Text("Thea's whiteboard in the picture, with whatever is on it.").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }.frame(maxWidth: .infinity, alignment: .leading) }.toggleStyle(.switch).disabled(!model.online)
            FormRow("Where") { Picker("", selection: $camera.annotationPlace) { Text("Over the picture").tag(AnnotationPlace.camera); Text("On the wall").tag(AnnotationPlace.wall) }.pickerStyle(.segmented).labelsHidden().frame(width: 330) }
            if camera.annotationPlace == .camera {
                EndsRow("Size", $camera.annotationSize, 0.6...1.6, "Small", "Large")
                FormRow("Layer") { Picker("", selection: $camera.annotationDepth) { Text("Behind my head").tag(Depth.head); Text("Behind me").tag(Depth.back); Text("In front").tag(Depth.front) }.pickerStyle(.segmented).labelsHidden().frame(width: 330) }
                if model.whiteboard.on, model.whiteboard.content == nil { Text("The whiteboard is empty, so there is nothing to see yet.").font(.system(size: 12)).foregroundStyle(.secondary) }
            }
        }.font(.system(size: 13)).card()
        if model.whiteboard.on, camera.annotationPlace == .wall { VStack(alignment: .leading, spacing: 12) { Text("The whiteboard's place in the picture").font(.system(size: 14, weight: .semibold)); WallControls(model: model, camera: camera, thing: .annotation) }.font(.system(size: 13)).card() }
    }
}

/// Thea's whiteboard as it stands, whether or not a meeting is going on.
struct WhiteboardPage: View {
    @ObservedObject var model: AppModel
    @State private var picture: CGImage?
    @State private var page = AnnotationPage()
    @State private var wiping = false
    private var board: WhiteboardView { model.whiteboard }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            surface
            HStack(spacing: 10) {
                if board.on { StatusPill(text: "On camera", color: .orange) }
                Spacer()
                Button("Save for Excalidraw…", action: model.saveSketch).disabled(board.content == nil).help("Opens in Excalidraw, with every box and arrow still separate")
                Button("Save picture…") { if let picture { model.savePicture(picture) } }.disabled(picture == nil)
                Button("Wipe…") { wiping = true }.disabled(board.content == nil)
            }
            Text(board.content == nil ? "Ask Thea to draw or write something, by voice or on WhatsApp: “sketch how our app fits together”, “write up a packing list”." : "Ask her to change it: “add a cache in front”, “tick off the first one”, “start again”.").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .confirmationDialog("Wipe the whiteboard?", isPresented: $wiping) { Button("Wipe", role: .destructive, action: model.wipeWhiteboard) } message: { Text("This cannot be undone. Save it first if you want to keep it.") }
        .task(id: board.content) { await draw() }
    }
    private var surface: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5).fill(.white)
            if let picture { Image(decorative: picture, scale: 1).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 5)).accessibilityLabel("What is on the whiteboard") }
            else if board.content == nil { Text("Nothing on it yet").font(.system(size: 15)).foregroundStyle(Color(white: 0.6)) }
        }
        .aspectRatio(1 / 0.6, contentMode: .fit).padding(9)
        .background(LinearGradient(colors: [Color(white: 0.86), Color(white: 0.6), Color(white: 0.78)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 10)).shadow(color: .black.opacity(0.45), radius: 14, y: 8)
    }
    private func draw() async {
        guard let content = board.content else { picture = nil; return }
        if let made = await page.draw(content, on: .board), !Task.isCancelled { picture = made }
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

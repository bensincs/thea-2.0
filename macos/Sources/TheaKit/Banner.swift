import SwiftUI
import TheaFigure

/// A strip across the top of her webcam picture, telling everyone she is there.
public struct Banner: Codable, Equatable {
    public enum Shape: String, Codable {
        case bar, pill, sign
        /// A shape from a newer Thea shows as a bar rather than breaking this app.
        public init(from decoder: Decoder) throws { self = Shape(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .bar }
    }
    public var text = "Thea is active in this meeting", color = "#FFB020", size = 1.0, shape = Shape.bar, icon = true
    public init() {}
}
/// What the server keeps about how she appears.
public struct Style: Codable, Equatable { public var look = Look(), banner = Banner(); public init() {} }

/// Her look, for every picture of her in the app.
@MainActor final class Appearance: ObservableObject { static let shared = Appearance(); @Published var look = Look.standard { didSet { Figure.look = look } } }

extension Color {
    init(rgb c: SIMD3<Double>) { self.init(.sRGB, red: c.x, green: c.y, blue: c.z) }
    init(hex: String) { self.init(rgb: Look.rgb(hex) ?? SIMD3(repeating: 0.5)) }
}
#if os(macOS)
import AppKit
import CoreImage

extension Color { var hex: String? { NSColor(self).usingColorSpace(.sRGB).map { Look.hex(SIMD3(Double($0.redComponent), Double($0.greenComponent), Double($0.blueComponent))) } } }

extension Banner {
    /// Black or white, whichever can be read on the chosen colour.
    static func ink(on hex: String) -> NSColor { let c = Look.rgb(hex) ?? .one; return 0.2126 * pow(c.x, 2.2) + 0.7152 * pow(c.y, 2.2) + 0.0722 * pow(c.z, 2.2) > 0.32 ? .black : .white }
    /// Drawn once and laid over each frame. Kept clear of the sides, which meeting apps often crop.
    public func image(width: CGFloat = FigureComposer.size.width) -> CGImage? {
        let c = Look.rgb(color) ?? .one, ink = Self.ink(on: color), most = width * 0.78; var points = 27 * size
        func line(_ points: CGFloat) -> NSAttributedString {
            let font = NSFont.systemFont(ofSize: points, weight: .semibold), full = NSMutableAttributedString(), style = NSMutableParagraphStyle(); style.lineBreakMode = .byTruncatingTail
            if icon, let symbol = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: points * 0.92, weight: .semibold).applying(.init(paletteColors: [NSColor(srgbRed: c.x, green: c.y, blue: c.z, alpha: 1), ink]))) {
                let mark = NSTextAttachment(); mark.image = symbol; mark.bounds = CGRect(x: 0, y: font.descender * 0.55, width: symbol.size.width, height: symbol.size.height); full.append(NSAttributedString(attachment: mark)); full.append(NSAttributedString(string: "  "))
            }
            full.append(NSAttributedString(string: text)); full.addAttributes([.font: font, .foregroundColor: ink, .paragraphStyle: style], range: NSRange(location: 0, length: full.length)); return full
        }
        while line(points).size().width > most, points > 15 { points -= 1 }
        let words = line(points), wide = min(most, ceil(words.size().width)), tall = ceil(words.size().height), pad = points * 0.45, margin: CGFloat = shape == .pill ? 16 : 0, high = tall + pad * 2 + margin
        guard let context = CGContext(data: nil, width: Int(width), height: Int(high), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(srgbRed: c.x, green: c.y, blue: c.z, alpha: shape == .bar ? 0.94 : 1))
        if shape == .bar { context.fill(CGRect(x: 0, y: 0, width: width, height: high)) }
        else { let box = CGRect(x: (width - wide) / 2 - points, y: 0, width: wide + points * 2, height: high - margin); context.addPath(CGPath(roundedRect: box, cornerWidth: box.height / 2, cornerHeight: box.height / 2, transform: nil)); context.fillPath() }
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false); defer { NSGraphicsContext.restoreGraphicsState() }
        words.draw(with: CGRect(x: (width - wide) / 2, y: pad, width: wide + 1, height: tall), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine]); return context.makeImage()
    }
}

struct BannerCard: View {
    @ObservedObject var model: AppModel
    @ObservedObject var camera: TheaCamera
    private var banner: Banner { model.style.banner }
    private static let colors = ["#FFB020", "#E5484D", "#2F9E5B", "#3E7BFA", "#8E5CF7", "#16181F", "#FFFFFF"]
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: $camera.bannerOn) { VStack(alignment: .leading, spacing: 3) { Text("Banner").font(.system(size: 14, weight: .semibold)); Text("A notice across the top of Thea Camera, so everyone knows she is there.").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }.frame(maxWidth: .infinity, alignment: .leading) }.toggleStyle(.switch)
            if !camera.previewing, banner.shape == .sign, let sign = WallSign(banner, spot: SignSpot()) {
                ZStack { LinearGradient(colors: [Color(white: 0.8), Color(white: 0.68)], startPoint: .topLeading, endPoint: .bottomTrailing); Image(decorative: sign.face, scale: 1).resizable().scaledToFit().padding(16).shadow(color: .black.opacity(0.4), radius: 5, x: 2, y: 4) }.frame(height: 130).clipShape(RoundedRectangle(cornerRadius: 8)).opacity(camera.bannerOn ? 1 : 0.55)
            } else if !camera.previewing, let art = banner.image() {
                ZStack(alignment: .top) { LinearGradient(colors: [Color(white: 0.34), Color(white: 0.22)], startPoint: .top, endPoint: .bottom); Image(decorative: art, scale: 1).resizable().scaledToFit() }.frame(height: 92).clipShape(RoundedRectangle(cornerRadius: 8)).opacity(camera.bannerOn ? 1 : 0.55)
            }
            FormRow("Says") { TextField("Thea is active in this meeting", text: Binding(get: { banner.text }, set: { text in model.restyle { $0.banner.text = String(text.prefix(120)) } })).textFieldStyle(.roundedBorder) }
            FormRow("Colour") { Swatches(colors: Self.colors, chosen: Binding(get: { banner.color }, set: { color in model.restyle { $0.banner.color = color } })) }
            FormRow("Shape") { Picker("", selection: Binding(get: { banner.shape }, set: { shape in model.restyle { $0.banner.shape = shape } })) { Text("Full width").tag(Banner.Shape.bar); Text("Pill").tag(Banner.Shape.pill); Text("Sign on the wall").tag(Banner.Shape.sign) }.pickerStyle(.segmented).labelsHidden().frame(width: 330) }
            if banner.shape != .sign { FormRow("Size") { Slider(value: Binding(get: { banner.size }, set: { size in model.restyle { $0.banner.size = size } }), in: 0.6...1.8) } }
            SwitchRow("Warning symbol", Binding(get: { banner.icon }, set: { icon in model.restyle { $0.banner.icon = icon } }))
            HStack { Text("Meeting apps may show it back to front in your own preview. Everyone else sees it the right way round.").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true); Spacer(); if banner != Banner() { Button("Reset") { model.restyle { $0.banner = Banner() } }.controlSize(.small) } }
        }.font(.system(size: 13)).card()
    }
}

/// The sign's place in this room, with the same controls Thea has.
struct SignCard: View {
    @ObservedObject var model: AppModel
    @ObservedObject var camera: TheaCamera
    var body: some View {
        if camera.bannerOn, model.style.banner.shape == .sign {
            VStack(alignment: .leading, spacing: 12) {
                Text("The sign's place in the picture").font(.system(size: 14, weight: .semibold))
                Text(camera.previewing ? "Drag it in the preview to hang it somewhere else." : "Turn on Preview to drag it where you want.").font(.system(size: 12)).foregroundStyle(.secondary)
                HStack { Button(camera.fitting ? "Looking…" : "Find a clear wall") { camera.hangSign() }.buttonStyle(.borderedProminent).disabled(camera.fitting || !(camera.previewing || camera.watched)); Spacer(); Button("Reset") { camera.signSpot = SignSpot(); model.restyle { $0.banner.size = 1 } }.controlSize(.small) }
                if let note = camera.signNote { Text(note).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                EndsRow("Size", Binding(get: { model.style.banner.size }, set: { size in model.restyle { $0.banner.size = size } }), 0.6...1.8, "Small", "Large")
                EndsRow("Wall angle", Binding(get: { -camera.signSpot.turn }, set: { camera.signSpot.turn = -$0 }), -65...65, "Left wall", "Right wall")
                EndsRow("Camera angle", $camera.placement.horizon, -0.3...0.55, "Looks down", "Level")
                LampRows(lamp: $camera.signSpot.lamp)
                EndsRow("Shadow", $camera.signSpot.shadow, 0...1, "Faint", "Strong")
                SwitchRow("Let people pass in front of it", $camera.signSpot.behindPeople)
            }.font(.system(size: 13)).card()
        }
    }
}
/// A slider with a word at each end.
struct EndsRow: View {
    let title: String; @Binding var value: Double; let range: ClosedRange<Double>, low: String, high: String
    init(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ low: String, _ high: String) { self.title = title; _value = value; self.range = range; self.low = low; self.high = high }
    var body: some View { HStack { Text(title).frame(width: 92, alignment: .leading); Text(low).font(.system(size: 10)).foregroundStyle(.tertiary).frame(width: 60, alignment: .trailing); Slider(value: $value, in: range).accessibilityLabel(title); Text(high).font(.system(size: 10)).foregroundStyle(.tertiary).frame(width: 52, alignment: .leading) } }
}
/// Light taken from the room, or set by hand.
struct LampRows: View {
    @Binding var lamp: Placement.Lamp?
    var body: some View {
        SwitchRow("Light from the room", Binding(get: { lamp == nil }, set: { lamp = $0 ? nil : Placement.Lamp(around: -60, high: 45) }))
        if lamp != nil {
            EndsRow("Light from", Binding(get: { lamp?.around ?? 0 }, set: { lamp?.around = $0 }), -180...180, "Behind", "Behind")
            EndsRow("Light height", Binding(get: { lamp?.high ?? 45 }, set: { lamp?.high = $0 }), 12...85, "Low", "Overhead")
        }
    }
}

/// Ready-made colours, and any other.
struct Swatches: View {
    let colors: [String]; @Binding var chosen: String
    var body: some View {
        HStack(spacing: 8) {
            ForEach(colors, id: \.self) { color in
                Button { chosen = color } label: { Circle().fill(Color(hex: color)).overlay(Circle().strokeBorder(.white.opacity(0.25))).frame(width: 24, height: 24).padding(3).overlay(Circle().strokeBorder(.white, lineWidth: chosen == color ? 2 : 0)) }.buttonStyle(.plain).accessibilityLabel("Colour \(color)").accessibilityAddTraits(chosen == color ? .isSelected : [])
            }
            ColorPicker("", selection: Binding(get: { Color(hex: chosen) }, set: { if let hex = $0.hex { chosen = hex } }), supportsOpacity: false).labelsHidden().help("Any colour")
        }
    }
}

struct AppearancePage: View {
    @ObservedObject var model: AppModel
    @State private var mood = Mood.listening
    private var look: Look { model.style.look }
    private static let colors = ["#A082FF", "#4C9BFF", "#2FD3C4", "#4FD36B", "#FFC53D", "#FF7A45", "#FF5C8A", "#E9ECF5", "#23262F"]
    var body: some View {
        VStack(spacing: 14) {
            TheaView(mood: mood, speech: model.speech).frame(width: 232, height: 261)
            Picker("", selection: $mood) { Text("Listening").tag(Mood.listening); Text("Thinking").tag(Mood.thinking); Text("Happy").tag(Mood.happy); Text("Asleep").tag(Mood.asleep) }.pickerStyle(.segmented).labelsHidden().frame(width: 330).accessibilityLabel("Preview mood")
        }.frame(maxWidth: .infinity).padding(.vertical, 6).card()
        VStack(alignment: .leading, spacing: 14) {
            FormRow("Colour") { Swatches(colors: Self.colors, chosen: Binding(get: { look.color }, set: { color in model.restyle { $0.look.color = color } })) }
            FormRow("Head") { Text("Small").font(.system(size: 11)).foregroundStyle(.tertiary); Slider(value: Binding(get: { look.head }, set: { head in model.restyle { $0.look.head = head } }), in: Look.heads); Text("Big").font(.system(size: 11)).foregroundStyle(.tertiary) }
            HStack { Text("Saved with Thea, so she looks the same in every app, on your webcam and on your iPhone. You can also just ask her.").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true); Spacer(); if look != .standard { Button("Original look") { model.restyle { $0.look = .standard } }.controlSize(.small) } }
        }.font(.system(size: 13)).card()
    }
}
#endif

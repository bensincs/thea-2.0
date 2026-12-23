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
        HStack(spacing: 5) {
            ForEach(colors, id: \.self) { color in
                Button { chosen = color } label: { Circle().fill(Color(hex: color)).overlay(Circle().strokeBorder(Color.primary.opacity(0.2))).frame(width: 24, height: 24).padding(3).overlay(Circle().strokeBorder(Color.primary.opacity(0.75), lineWidth: chosen == color ? 2 : 0)) }.buttonStyle(.plain).accessibilityLabel("Colour \(color)").accessibilityAddTraits(chosen == color ? .isSelected : [])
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
    @AppStorage("animate") private var animate = true
    @AppStorage(FloatingThea.shownKey) private var floating = false
    @AppStorage(FloatingThea.sizeKey) private var size = FloatingThea.defaultSize
    var body: some View {
        Block("Thea", "The same in every app, on your webcam and on your iPhone. You can also just ask her.") {
            VStack(spacing: 12) {
                TheaView(mood: mood, speech: model.speech).frame(width: 196, height: 220)
                Picker("", selection: $mood) { Text("Listening").tag(Mood.listening); Text("Thinking").tag(Mood.thinking); Text("Happy").tag(Mood.happy); Text("Asleep").tag(Mood.asleep) }.pickerStyle(.segmented).labelsHidden().fixedSize().accessibilityLabel("Preview mood")
            }.frame(maxWidth: .infinity).padding(.vertical, 6)
            Row("Colour") { Swatches(colors: Self.colors, chosen: Binding(get: { look.color }, set: { color in model.restyle { $0.look.color = color } })) }
            EndsRow("Head", Binding(get: { look.head }, set: { head in model.restyle { $0.look.head = head } }), Look.heads, "Small", "Big")
        } accessory: { if look != .standard { Button("Original look") { model.restyle { $0.look = .standard } }.controlSize(.small) } }
        Block("App", "Only on this Mac.") {
            Row("Theme", "System follows your Mac.") { ThemePicker() }
            SwitchRow("Keep her moving", "Even when your Mac is set to reduce motion.", $animate)
        }
        Block("On your desktop", "Only on this Mac.") {
            SwitchRow("Show Thea on screen", "She floats above your windows. Click to talk or mute, drag to move, right-click for more. She also appears if you share your whole screen.", $floating)
            if floating { EndsRow("Size", $size, 90...420, "Small", "Big") }
        }
    }
}
#endif

#if os(macOS)
import AppKit
import CoreImage
import SwiftUI
import TheaFigure
import simd

/// Where something hangs in this room, with the same choices Thea has. It belongs to the room, so it stays on this Mac.
public struct WallSpot: Codable, Equatable, Sendable {
    /// Its middle, as fractions of the picture from the top left.
    public var x: Double, y: Double
    /// Degrees the wall is turned: positive when its right side is further away.
    public var turn = 0.0
    public var shadow = 0.7, behindPeople = true
    public var lamp: Placement.Lamp?
    public init(x: Double = 0.5, y: Double = 0.17) { self.x = x; self.y = y }
    var valid: WallSpot { var s = self; s.shadow = min(1, max(0, shadow)); s.x = min(0.97, max(0.03, x)); s.y = min(0.95, max(0.04, y)); s.turn = min(65, max(-65, turn)); return s }
}

/// A sign or a screen on the wall.
public struct WallItem {
    public let face: CGImage, kind: WallObject.Kind
    public var spot: WallSpot
    /// Width as a part of the picture's width.
    public var width: Double
    public init(face: CGImage, kind: WallObject.Kind, spot: WallSpot, width: Double) { self.face = face; self.kind = kind; self.spot = spot; self.width = width }
    var aspect: Double { Double(face.height) / Double(face.width) }
    static let focal = Double(FigureComposer.size.height) * 1.04

    /// Seen through the same lens and tilt as Thea.
    func object(_ placement: Placement, light: RoomLight?) -> WallObject {
        let frame = FigureComposer.size, w = Double(frame.width), h = Double(frame.height), f = Self.focal, p = placement.valid, s = spot.valid, pitch = atan((0.5 - p.horizon) * h / f), a = s.turn * .pi / 180
        // The room's upright leans with the camera's tilt.
        let up = SIMD3(0, -cos(pitch), -sin(pitch)), away = SIMD3(0, -sin(pitch), cos(pitch)), along = simd_normalize(SIMD3(cos(a), 0, 0) + away * sin(a)), wide = width * w / f
        let toward = s.lamp?.toward ?? light?.toward ?? SIMD3(-0.4, 0.7, 0.6), local = SIMD3(toward.x * cos(a) - toward.z * sin(a), toward.y, toward.x * sin(a) + toward.z * cos(a))
        var item = WallObject(kind: kind, middle: SIMD3((s.x - 0.5) * w / f, (s.y - 0.5) * h / f, 1), along: along, up: up, size: SIMD2(wide, wide * aspect), light: local, left: .one * 0.85, right: .one * 0.85)
        item.shadow = s.shadow
        if let light {
            let c = corners(item); item.left = light.white(near: c[0], c[3]); item.right = light.white(near: c[1], c[2]); item.black = light.darkest
            // Someone standing at one end must not darken it: a wall is lit fairly evenly.
            let best = item.left.sum() > item.right.sum() ? item.left : item.right; item.left = item.left * 0.35 + best * 0.65; item.right = item.right * 0.35 + best * 0.65
            // A light set by hand brightens the side it comes from.
            if let lamp = s.lamp { let lean = lamp.toward.x * 0.14; item.left = simd_clamp(item.left * (1 - lean), .zero, .one); item.right = simd_clamp(item.right * (1 + lean), .zero, .one) }
        }
        return item
    }
    /// Top left, top right, bottom right, bottom left, in picture points.
    func corners(_ o: WallObject) -> [CGPoint] {
        let frame = FigureComposer.size; return [(-0.5, 0.5), (0.5, 0.5), (0.5, -0.5), (-0.5, -0.5)].map { let v = o.middle + o.along * (o.size.x * $0.0) + o.up * (o.size.y * $0.1), z = max(0.12, v.z); return CGPoint(x: Double(frame.width) / 2 + v.x / z * Self.focal, y: Double(frame.height) / 2 + v.y / z * Self.focal) }
    }
    func corners(_ placement: Placement) -> [CGPoint] { corners(object(placement, light: nil)) }
    func bounds(_ placement: Placement) -> CGRect { let c = corners(placement), xs = c.map(\.x), ys = c.map(\.y); return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!) }
}

/// Draws wall items, and only again when something about them or the light has changed.
public final class WallPainter {
    private let renderer = WallRenderer()
    private struct Kept { let face: CGImage, object: WallObject, layer: CIImage }
    private var kept: Kept?
    public init() {}
    public func layer(_ item: WallItem, placement: Placement, light: RoomLight?) -> CIImage? {
        let object = item.object(placement, light: light), frame = CGRect(origin: .zero, size: FigureComposer.size)
        if let kept, kept.face === item.face, Self.same(kept.object, object) { return kept.layer }
        let box = item.bounds(placement), room = max(16, box.width * 0.14), area = box.insetBy(dx: -room, dy: -room).integral.intersection(frame)
        guard !area.isEmpty, let drawn = renderer?.image(object, art: item.face, area: area, size: frame.size, focal: WallItem.focal) else { return nil }
        // As soft as the webcam itself, or it would look pasted on.
        let layer = CIImage(cgImage: drawn).transformed(by: CGAffineTransform(translationX: area.minX, y: frame.height - area.maxY)).applyingGaussianBlur(sigma: item.kind == .screen ? 0.5 : 0.6).cropped(to: frame)
        kept = Kept(face: item.face, object: object, layer: layer); return layer
    }
    private static func same(_ a: WallObject, _ b: WallObject) -> Bool { a.middle == b.middle && a.along == b.along && a.up == b.up && a.size == b.size && a.shadow == b.shadow && simd_distance(a.light, b.light) < 0.02 && simd_distance(a.left, b.left) < 0.008 && simd_distance(a.right, b.right) < 0.008 && abs(a.black - b.black) < 0.01 }
}

extension Banner {
    /// The banner laid out like a printed safety notice: a coloured heading over plain words, or one painted colour without the symbol.
    func sign() -> CGImage? {
        let wide: CGFloat = 1200, pad: CGFloat = 76, c = Look.rgb(color) ?? .one, paint = NSColor(srgbRed: c.x, green: c.y, blue: c.z, alpha: 1), onPaint = Self.ink(on: color), head: CGFloat = icon ? 236 : 0, plain = !icon
        func font(_ size: CGFloat) -> NSFont { NSFont(name: "DINAlternate-Bold", size: size) ?? .systemFont(ofSize: size, weight: .bold) }
        let style = NSMutableParagraphStyle(); style.alignment = .center; style.lineHeightMultiple = 0.98; var points: CGFloat = 138, words = NSAttributedString(), tall: CGFloat = 0; let room = wide - pad * 2
        // As large as fits in three lines.
        repeat { let looks: [NSAttributedString.Key: Any] = [.font: font(points), .foregroundColor: plain ? onPaint : NSColor(white: 0.07, alpha: 1), .paragraphStyle: style]; words = NSAttributedString(string: text, attributes: looks); tall = ceil(words.boundingRect(with: CGSize(width: room, height: 1e5), options: [.usesLineFragmentOrigin, .usesFontLeading]).height); if tall <= points * 3.8, text.split(separator: " ").allSatisfy({ NSAttributedString(string: String($0), attributes: looks).size().width <= room }) { break }; points -= 5 } while points > 44
        let high = head + tall + pad * (plain ? 2.1 : 1.7)
        guard let context = CGContext(data: nil, width: Int(wide), height: Int(high), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false); defer { NSGraphicsContext.restoreGraphicsState() }
        let all = CGRect(x: 0, y: 0, width: wide, height: high); (plain ? paint : NSColor(white: 0.97, alpha: 1)).setFill(); all.fill()
        let border = NSBezierPath(roundedRect: all.insetBy(dx: 17, dy: 17), xRadius: 18, yRadius: 18); border.lineWidth = 9; (plain ? onPaint : NSColor(white: 0.07, alpha: 1)).setStroke()
        if head > 0 {
            let band = CGRect(x: 0, y: high - head, width: wide, height: head); paint.setFill(); NSGraphicsContext.saveGraphicsState(); border.addClip(); band.fill(); NSGraphicsContext.restoreGraphicsState(); NSColor(white: 0.07, alpha: 1).setFill(); CGRect(x: 17, y: high - head - 9, width: wide - 34, height: 9).fill()
            let title = NSAttributedString(string: "NOTICE", attributes: [.font: font(158), .foregroundColor: onPaint, .kern: 14]), size = title.size(); var x = (wide - size.width) / 2
            if let symbol = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 128, weight: .bold).applying(.init(paletteColors: [paint, onPaint]))) { let k = 142 / symbol.size.height, w = symbol.size.width * k; x = (wide - size.width - w - 44) / 2; symbol.draw(in: CGRect(x: x, y: band.midY - 67, width: w, height: 142)); x += w + 44 }
            title.draw(at: CGPoint(x: x, y: band.midY - size.height / 2 - 6))
        }
        border.stroke(); words.draw(with: CGRect(x: pad, y: (high - head - tall) / 2 + (plain ? 0 : 2), width: room, height: tall), options: [.usesLineFragmentOrigin, .usesFontLeading]); return context.makeImage()
    }
    public func wallItem(_ spot: WallSpot) -> WallItem? { sign().map { WallItem(face: $0, kind: .sign, spot: spot, width: 0.2 * size) } }
}

extension RoomLight {
    /// Small steps, because older compilers give up on this in one line.
    private func tile(_ i: Int) -> SIMD3<Double> { let red = Double(pixels[i + 2]), green = Double(pixels[i + 1]), blue = Double(pixels[i]); return SIMD3<Double>(red, green, blue) / 255.0 }
    private func at(_ x: Int, _ y: Int) -> SIMD3<Double> { let row = min(Self.height - 1, max(0, y)), column = min(Self.width - 1, max(0, x)); return tile((row * Self.width + column) * 4) }
    private var sorted: [SIMD3<Double>] { let tiles: [SIMD3<Double>] = stride(from: 0, to: pixels.count, by: 16).map(tile); return tiles.sorted { $0.sum() < $1.sum() } }
    /// What something white would look like at this place: the wall's own colour, or the room's brightest parts if the wall is dark.
    func white(near a: CGPoint, _ b: CGPoint) -> SIMD3<Double> {
        let x = Int((a.x + b.x) / 2 / FigureComposer.size.width * CGFloat(Self.width)), y = Int((a.y + b.y) / 2 / FigureComposer.size.height * CGFloat(Self.height)); var wall = SIMD3<Double>.zero; for j in -1...1 { for i in -1...1 { wall += at(x + i, y + j) / 9 } }
        let all = sorted, room = all[all.count * 85 / 100], lit: SIMD3<Double> = wall * 1.06, dim: SIMD3<Double> = room * 0.8, base = lit.sum() > dim.sum() ? lit : dim, grey = base.sum() / 3
        let mixed: SIMD3<Double> = SIMD3<Double>(repeating: grey * 0.25) + base * 0.75; return simd_clamp(mixed, SIMD3<Double>(repeating: 0.2), SIMD3<Double>(repeating: 1))
    }
    /// Webcams never show true black in a lit room.
    var darkest: Double { let all = sorted; return min(0.16, all[all.count * 2 / 100].sum() / 3 * 0.75) }
}
#endif

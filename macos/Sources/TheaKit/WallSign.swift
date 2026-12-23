#if os(macOS)
import AppKit
import CoreImage
import SwiftUI
import TheaFigure
import simd

/// The banner as a real sign fixed to the wall behind everyone. Where it hangs belongs to this room, so it stays on this Mac.
public struct SignSpot: Codable, Equatable, Sendable {
    /// Its middle, as fractions of the picture from the top left.
    public var x = 0.5, y = 0.16
    /// Degrees the wall is turned: positive when its right side is further away.
    public var turn = 0.0
    /// The same choices Thea has: how strong its shadow is, who passes in front, and light set by hand.
    public var shadow = 0.7, behindPeople = true
    public var lamp: Placement.Lamp?
    public init() {}
    var valid: SignSpot { var s = self; s.shadow = min(1, max(0, shadow)); s.x = min(0.97, max(0.03, x)); s.y = min(0.95, max(0.04, y)); s.turn = min(65, max(-65, turn)); return s }
}

public struct WallSign {
    public let face: CGImage
    public var spot: SignSpot, size: Double
    var aspect: CGFloat { CGFloat(face.height) / CGFloat(face.width) }

    public init?(_ banner: Banner, spot: SignSpot) {
        guard let art = Self.draw(banner) else { return nil }; face = art; self.spot = spot; size = banner.size
    }
    /// Painted board with a fine border and a screw in each corner.
    private static func draw(_ banner: Banner) -> CGImage? {
        let wide: CGFloat = 960, pad: CGFloat = 62, c = Look.rgb(banner.color) ?? .one, ink = Banner.ink(on: banner.color), paint = NSColor(srgbRed: c.x, green: c.y, blue: c.z, alpha: 1), mark: CGFloat = banner.icon ? 150 : 0, room = wide - pad * 2 - (mark > 0 ? mark + 34 : 0)
        let style = NSMutableParagraphStyle(); style.alignment = banner.icon ? .left : .center; style.lineHeightMultiple = 0.96; var points: CGFloat = 92, words = NSAttributedString(), tall: CGFloat = 0
        // As large as fits in three lines.
        repeat { words = NSAttributedString(string: banner.text, attributes: [.font: NSFont.systemFont(ofSize: points, weight: .bold), .foregroundColor: ink, .paragraphStyle: style]); tall = ceil(words.boundingRect(with: CGSize(width: room, height: 1e5), options: [.usesLineFragmentOrigin, .usesFontLeading]).height); if tall <= points * 3.7, longest(words) <= room { break }; points -= 4 } while points > 34
        let high = max(tall, mark) + pad * 2
        guard let context = CGContext(data: nil, width: Int(wide), height: Int(high), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false); defer { NSGraphicsContext.restoreGraphicsState() }
        let all = CGRect(x: 0, y: 0, width: wide, height: high), board = NSBezierPath(roundedRect: all, xRadius: 26, yRadius: 26); paint.setFill(); board.fill(); board.addClip()
        NSGradient(colors: [NSColor.white.withAlphaComponent(0.13), .clear, NSColor.black.withAlphaComponent(0.10)])?.draw(in: all, angle: -78)
        // Thin edges: lit along the top, dark below, as on anything with thickness.
        NSColor.white.withAlphaComponent(0.45).setFill(); CGRect(x: 0, y: high - 5, width: wide, height: 5).fill(); NSColor.black.withAlphaComponent(0.32).setFill(); CGRect(x: 0, y: 0, width: wide, height: 8).fill()
        let line = NSBezierPath(roundedRect: all.insetBy(dx: 20, dy: 20), xRadius: 15, yRadius: 15); line.lineWidth = 6; ink.withAlphaComponent(0.85).setStroke(); line.stroke()
        for x in [40.0, Double(wide) - 40] { for y in [40.0, Double(high) - 40] { let screw = CGRect(x: x - 9, y: y - 9, width: 18, height: 18); NSGradient(colors: [NSColor(white: 0.93, alpha: 1), NSColor(white: 0.55, alpha: 1)])?.draw(in: NSBezierPath(ovalIn: screw), angle: -60); NSColor(white: 0.3, alpha: 1).setStroke(); let slot = NSBezierPath(); slot.move(to: CGPoint(x: x - 5, y: y - 3)); slot.line(to: CGPoint(x: x + 5, y: y + 3)); slot.lineWidth = 2.4; slot.stroke() } }
        if mark > 0, let symbol = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 118, weight: .semibold).applying(.init(paletteColors: [paint, ink]))) { let s = symbol.size, k = min(mark / s.width, mark / s.height); symbol.draw(in: CGRect(x: pad + 8, y: (high - s.height * k) / 2 + 4, width: s.width * k, height: s.height * k)) }
        words.draw(with: CGRect(x: pad + (mark > 0 ? mark + 34 : 0), y: (high - tall) / 2, width: room, height: tall), options: [.usesLineFragmentOrigin, .usesFontLeading]); return context.makeImage()
    }
    private static func longest(_ text: NSAttributedString) -> CGFloat { let looks = text.attributes(at: 0, effectiveRange: nil); return text.string.split(separator: " ").map { NSAttributedString(string: String($0), attributes: looks).size().width }.max() ?? 0 }

    /// Corners in the picture: top left, top right, bottom right, bottom left. Seen through the same lens and tilt as Thea.
    func corners(_ placement: Placement) -> [CGPoint] {
        let frame = FigureComposer.size, w = Double(frame.width), h = Double(frame.height), f = h * 1.04, p = placement.valid, s = spot.valid, pitch = atan((0.5 - p.horizon) * h / f), a = s.turn * .pi / 180
        // Camera space: x right, y down, z ahead. The room's upright leans with the camera's tilt.
        let up = SIMD3(0, -cos(pitch), -sin(pitch)), flat = SIMD3(0, -sin(pitch), cos(pitch)), along = SIMD3(cos(a), 0, 0) + flat * sin(a)
        let middle = SIMD3((s.x - 0.5) * w / f, (s.y - 0.5) * h / f, 1), wide = 0.235 * size * w / f, tall = wide * Double(aspect)
        func seen(_ v: SIMD3<Double>) -> CGPoint { let z = max(0.15, v.z); return CGPoint(x: w / 2 + v.x / z * f, y: h / 2 + v.y / z * f) }
        return [(-0.5, 0.5), (0.5, 0.5), (0.5, -0.5), (-0.5, -0.5)].map { seen(middle + along * (wide * $0.0) + up * (tall * $0.1)) }
    }
    func contains(_ point: CGPoint, _ placement: Placement, slack: CGFloat = 14) -> Bool { let c = corners(placement); return CGRect(x: c.map(\.x).min()!, y: c.map(\.y).min()!, width: c.map(\.x).max()! - c.map(\.x).min()!, height: c.map(\.y).max()! - c.map(\.y).min()!).insetBy(dx: -slack, dy: -slack).contains(point) }

    /// The sign and its shadow, lit like the wall it hangs on. Lay it over the empty room, under everyone.
    public func layer(_ placement: Placement, light: RoomLight?) -> CIImage {
        let c = corners(placement), high = FigureComposer.size.height; func up(_ p: CGPoint) -> CIVector { CIVector(x: p.x, y: high - p.y) }
        func hang(_ image: CIImage) -> CIImage { image.applyingFilter("CIPerspectiveTransform", parameters: ["inputTopLeft": up(c[0]), "inputTopRight": up(c[1]), "inputBottomRight": up(c[2]), "inputBottomLeft": up(c[3])]) }
        var art = CIImage(cgImage: face); let extent = art.extent
        if let light {
            var left = light.white(near: c[0], c[3]), right = light.white(near: c[1], c[2])
            // A light set by hand brightens the side it comes from.
            if let lamp = spot.lamp { let lean = lamp.toward.x * 0.14; left *= 1 - lean; right *= 1 + lean; left = simd_clamp(left, .zero, .one); right = simd_clamp(right, .zero, .one) }
            let shade = CIFilter(name: "CILinearGradient", parameters: ["inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: extent.width, y: 0), "inputColor0": CIColor(red: left.x, green: left.y, blue: left.z), "inputColor1": CIColor(red: right.x, green: right.y, blue: right.z)])!.outputImage!.cropped(to: extent)
            art = shade.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: art]).applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: art])
        }
        let toward = spot.lamp?.toward ?? light?.toward ?? SIMD3(-0.4, 0.7, 0.6), strength = spot.valid.shadow, reach = CGFloat(hypot(c[1].x - c[0].x, c[1].y - c[0].y)) * 0.022, black = hang(CIImage(cgImage: face)).applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: strength)])
        func shadow(_ far: CGFloat, _ blur: Double, _ dark: Double) -> CIImage { black.transformed(by: CGAffineTransform(translationX: -toward.x * far, y: -max(0.35, toward.y) * far)).applyingGaussianBlur(sigma: blur).applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: dark)]) }
        // As soft as the webcam itself, or it would look pasted on.
        return hang(art).applyingGaussianBlur(sigma: 0.55).composited(over: shadow(reach * 0.5, 1.6, 0.5)).composited(over: shadow(reach * 2.2, 7, 0.42)).cropped(to: CGRect(origin: .zero, size: FigureComposer.size))
    }
}

extension RoomLight {
    /// What something white would look like at this place: the wall's own colour, or the room's brightest parts if the wall is dark.
    func white(near a: CGPoint, _ b: CGPoint) -> SIMD3<Double> {
        func at(_ x: Int, _ y: Int) -> SIMD3<Double> { let i = (min(Self.height - 1, max(0, y)) * Self.width + min(Self.width - 1, max(0, x))) * 4; return SIMD3(Double(pixels[i + 2]), Double(pixels[i + 1]), Double(pixels[i])) / 255 }
        let x = Int((a.x + b.x) / 2 / FigureComposer.size.width * CGFloat(Self.width)), y = Int((a.y + b.y) / 2 / FigureComposer.size.height * CGFloat(Self.height)); var wall = SIMD3<Double>.zero; for j in -1...1 { for i in -1...1 { wall += at(x + i, y + j) / 9 } }
        let bright = stride(from: 0, to: pixels.count, by: 16).map { SIMD3(Double(pixels[$0 + 2]), Double(pixels[$0 + 1]), Double(pixels[$0])) / 255 }.sorted { $0.sum() < $1.sum() }, room = bright[bright.count * 85 / 100]
        let base = wall.sum() * 1.08 > room.sum() * 0.8 ? wall * 1.08 : room * 0.8, grey = base.sum() / 3
        return simd_clamp(SIMD3(repeating: grey) * 0.35 + base * 0.65, SIMD3(repeating: 0.22), SIMD3(repeating: 1))
    }
}
#endif

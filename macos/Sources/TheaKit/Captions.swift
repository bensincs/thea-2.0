#if os(macOS)
import AppKit
import CoreImage
import SwiftUI
import TheaFigure

/// Thea's own words, shown in the webcam picture as she says them.
public struct Caption {
    public enum Place: String, CaseIterable { case bubble, bottom }
    /// Lines on show at once. Longer speech scrolls up, like live captions.
    static let lines = 3
    public let image: CGImage
    /// Top left corner, measured from the picture's top left.
    public let corner: CGPoint

    /// Where her head is in the picture, and how big.
    static func head(_ placement: Placement, look: Look) -> (center: CGPoint, radius: CGFloat) {
        guard placement.inRoom else { let r = CGFloat(look.skull); return (CGPoint(x: FigureComposer.corner.midX, y: FigureComposer.size.height - FigureComposer.corner.minY - 22 - 2 * CGFloat(look.body) - r), r) }
        let camera = RoomCamera(placement, size: FigureComposer.size), up = 2 * look.body + look.skull + 4, middle = camera.project(SIMD3(0, up, 0)), top = camera.project(SIMD3(0, up + look.skull, 0))
        return (middle, hypot(top.x - middle.x, top.y - middle.y))
    }
    /// `clear` is how much of the top the banner takes.
    public init?(_ text: String, place: Place, placement: Placement, look: Look, clear: CGFloat = 0) {
        let words = text.split(whereSeparator: \.isWhitespace).joined(separator: " "), frame = FigureComposer.size; guard !words.isEmpty else { return nil }
        let head = Self.head(placement.valid, look: look), gap: CGFloat = 16, left = head.center.x - head.radius - gap * 2, right = frame.width - head.center.x - head.radius - gap * 2
        let onLeft = left >= right, tail: CGFloat = place == .bubble ? 14 : 0, most = place == .bottom ? 900 : min(460, max(220, max(left, right) - tail))
        let pad = CGSize(width: 20, height: 13), style = NSMutableParagraphStyle(); style.alignment = place == .bottom ? .center : .left
        let body = NSAttributedString(string: words, attributes: [.font: NSFont.systemFont(ofSize: 25, weight: .medium), .foregroundColor: NSColor.white, .paragraphStyle: style])
        let storage = NSTextStorage(attributedString: body), layout = NSLayoutManager(), box = NSTextContainer(size: CGSize(width: most - pad.width * 2, height: 1e5)); box.lineFragmentPadding = 0; layout.addTextContainer(box); storage.addLayoutManager(layout); layout.ensureLayout(for: box)
        var rows: [(rect: CGRect, range: NSRange)] = []; layout.enumerateLineFragments(forGlyphRange: layout.glyphRange(for: box)) { rect, used, _, range, _ in rows.append((CGRect(x: used.minX, y: rect.minY, width: used.width, height: rect.height), range)) }
        let shown = rows.suffix(Self.lines); guard let first = shown.first, let last = shown.last else { return nil }
        let wide = ceil(place == .bottom ? (shown.map(\.rect.width).max() ?? 0) : rows.count > 1 ? most - pad.width * 2 : first.rect.width), tall = ceil(last.rect.maxY - first.rect.minY), bubble = CGSize(width: wide + pad.width * 2, height: tall + pad.height * 2), whole = CGSize(width: bubble.width + tail, height: bubble.height)
        var x = place == .bottom ? (frame.width - whole.width) / 2 : onLeft ? head.center.x - head.radius - gap - whole.width : head.center.x + head.radius + gap, y = place == .bottom ? frame.height - whole.height - 26 : head.center.y - whole.height * 0.62
        x = min(frame.width - whole.width - 8, max(8, x)); y = min(frame.height - whole.height - 14, max(clear + 12, y)); corner = CGPoint(x: x.rounded(), y: y.rounded())

        guard let context = CGContext(data: nil, width: Int(whole.width), height: Int(whole.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.translateBy(x: 0, y: whole.height); context.scaleBy(x: 1, y: -1)
        let area = CGRect(x: onLeft || tail == 0 ? 0 : tail, y: 0, width: bubble.width, height: bubble.height), path = CGMutablePath(); path.addRoundedRect(in: area, cornerWidth: 20, cornerHeight: 20)
        if tail > 0 { let point = min(area.maxY - 24, max(24, head.center.y - corner.y)), edge = onLeft ? area.maxX - 1 : area.minX + 1, tip = onLeft ? whole.width : 0; path.move(to: CGPoint(x: edge, y: point - 11)); path.addLine(to: CGPoint(x: tip, y: point)); path.addLine(to: CGPoint(x: edge, y: point + 11)); path.closeSubpath() }
        context.addPath(path); context.setFillColor(CGColor(srgbRed: 0.07, green: 0.07, blue: 0.11, alpha: 0.86)); context.fillPath(using: .winding)
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        let inset = place == .bottom ? (most - pad.width * 2 - wide) / 2 : 0
        layout.drawGlyphs(forGlyphRange: NSUnionRange(first.range, last.range), at: CGPoint(x: area.minX + pad.width - inset, y: pad.height - first.rect.minY)); NSGraphicsContext.restoreGraphicsState()
        guard let made = context.makeImage() else { return nil }; image = made
    }
    var layer: CIImage { CIImage(cgImage: image).transformed(by: CGAffineTransform(translationX: corner.x, y: FigureComposer.size.height - corner.y - CGFloat(image.height))) }
}

struct CaptionsCard: View {
    @ObservedObject var camera: TheaCamera
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: $camera.captionsOn) { VStack(alignment: .leading, spacing: 3) { Text("Captions").font(.system(size: 14, weight: .semibold)); Text("Shows what Thea says in the picture, as she says it.").font(.system(size: 12)).foregroundStyle(.secondary) }.frame(maxWidth: .infinity, alignment: .leading) }.toggleStyle(.switch)
            if camera.captionsOn { FormRow("Where") { Picker("", selection: $camera.captionPlace) { Text("Beside her").tag(Caption.Place.bubble); Text("Along the bottom").tag(Caption.Place.bottom) }.pickerStyle(.segmented).labelsHidden().frame(width: 280) } }
            Text("Only her own words, and only from a call on this Mac. Never what other people say, and never her messages.").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.font(.system(size: 13)).card()
    }
}
#endif

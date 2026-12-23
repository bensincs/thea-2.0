import Foundation

/// What Thea is showing in the webcam picture during a meeting.
public struct Board: Decodable, Equatable {
    public struct Item: Decodable, Equatable { public let text: String; public let done: Bool? }
    public struct Arrow: Decodable, Equatable { public let from, to: Int }
    public let kind: String
    public var title, text, value, label: String?
    public var items: [Item]?, rows: [[String]]?, boxes: [String]?, arrows: [Arrow]?
    public var ends: Double?
    /// Time left on a countdown.
    func remaining(_ now: Date = Date()) -> Int? { ends.map { max(0, Int(($0 / 1000 - now.timeIntervalSince1970).rounded(.up))) } }
}

#if os(macOS)
import AppKit
import CoreImage
import SwiftUI
import TheaFigure

/// Draws a board as a panel on the side of the picture Thea is not on.
public struct BoardArt {
    public let image: CGImage, corner: CGPoint
    private static let pad: CGFloat = 24
    private static func text(_ string: String, _ size: CGFloat, _ weight: NSFont.Weight = .medium, _ color: NSColor = .white, center: Bool = false, digits: Bool = false, struck: Bool = false) -> NSAttributedString {
        let style = NSMutableParagraphStyle(); style.alignment = center ? .center : .left; style.lineBreakMode = .byWordWrapping
        var looks: [NSAttributedString.Key: Any] = [.font: digits ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: style]; if struck { looks[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        return NSAttributedString(string: string, attributes: looks)
    }
    private static func tall(_ string: NSAttributedString, _ width: CGFloat) -> CGFloat { ceil(string.boundingRect(with: CGSize(width: width, height: 1e5), options: [.usesLineFragmentOrigin, .usesFontLeading]).height) }
    private static func put(_ string: NSAttributedString, _ rect: CGRect) { string.draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading]) }

    /// `clear` is how much of the top the banner takes, `foot` what captions need at the bottom.
    public init?(_ board: Board, placement: Placement, look: Look, clear: CGFloat = 0, foot: CGFloat = 0, now: Date = Date()) {
        let frame = FigureComposer.size, tint = NSColor(srgbRed: look.pale.x, green: look.pale.y, blue: look.pale.z, alpha: 1), fill = NSColor(srgbRed: look.accent.x, green: look.accent.y, blue: look.accent.z, alpha: 1), dim = NSColor.white.withAlphaComponent(0.62)
        let columns = board.rows?.first?.count ?? 1, wide: CGFloat = board.kind == "diagram" ? 500 : board.kind == "table" ? (columns > 3 ? 520 : columns > 2 ? 430 : 360) : board.kind == "number" || board.kind == "timer" ? 330 : 420, inner = wide - Self.pad * 2
        // Each part measures itself first, then draws from the given top.
        var parts: [(height: CGFloat, draw: (CGFloat) -> Void)] = []
        func words(_ string: NSAttributedString, after space: CGFloat = 0) { let h = Self.tall(string, inner); parts.append((h + space, { Self.put(string, CGRect(x: Self.pad, y: $0, width: inner, height: h)) })) }
        if let title = board.title { words(Self.text(title, 27, .bold, tint, center: board.kind == "number" || board.kind == "timer"), after: 12) }
        switch board.kind {
        case "list":
            for item in board.items ?? [] {
                let done = item.done == true, line = Self.text(item.text, 24, .medium, done ? dim : .white, struck: done), h = max(30, Self.tall(line, inner - 38))
                parts.append((h + 9, { y in
                    let ring = NSBezierPath(ovalIn: CGRect(x: Self.pad + 1, y: y + 4, width: 22, height: 22)); if done { fill.setFill(); ring.fill(); let tick = NSBezierPath(); tick.move(to: CGPoint(x: Self.pad + 6.5, y: y + 15.5)); tick.line(to: CGPoint(x: Self.pad + 10.5, y: y + 19.5)); tick.line(to: CGPoint(x: Self.pad + 17.5, y: y + 10.5)); tick.lineWidth = 2.6; tick.lineCapStyle = .round; tick.lineJoinStyle = .round; NSColor.white.setStroke(); tick.stroke() } else { ring.lineWidth = 2.2; tint.setStroke(); ring.stroke() }
                    Self.put(line, CGRect(x: Self.pad + 38, y: y, width: inner - 38, height: h)) }))
            }
        case "note": words(Self.text(board.text ?? "", 25))
        case "number":
            let value = board.value ?? "", size = min(96, 560 / CGFloat(max(4, value.count))); words(Self.text(value, size, .bold, .white, center: true, digits: true)); if let label = board.label { words(Self.text(label, 22, .medium, dim, center: true)) }
        case "timer":
            let left = board.remaining(now) ?? 0, over = left == 0, clock = left >= 3600 ? String(format: "%d:%02d:%02d", left / 3600, left / 60 % 60, left % 60) : String(format: "%d:%02d", left / 60, left % 60)
            words(Self.text(over ? "Time's up" : clock, over ? 46 : left >= 3600 ? 62 : 84, .bold, left <= 10 ? NSColor(srgbRed: 1, green: 0.62, blue: 0.35, alpha: 1) : .white, center: true, digits: true))
        case "table":
            let rows = board.rows ?? [], columns = CGFloat(rows.first?.count ?? 1), cell = inner / columns
            for (i, row) in rows.enumerated() {
                let cells = row.map { Self.text($0, 21, i == 0 ? .bold : .medium, i == 0 ? tint : .white) }, h = cells.map { Self.tall($0, cell - 12) }.max() ?? 26
                parts.append((h + 15, { y in for (j, one) in cells.enumerated() { Self.put(one, CGRect(x: Self.pad + CGFloat(j) * cell, y: y, width: cell - 12, height: h)) }; if i < rows.count - 1 { NSColor.white.withAlphaComponent(i == 0 ? 0.35 : 0.14).setFill(); CGRect(x: Self.pad, y: y + h + 6, width: inner, height: i == 0 ? 2 : 1).fill() } }))
            }
        case "diagram":
            let boxes = board.boxes ?? [], arrows = (board.arrows ?? []).filter { boxes.indices.contains($0.from) && boxes.indices.contains($0.to) }, spots = Self.arrange(boxes.count, arrows, width: inner)
            let size = CGSize(width: spots.box, height: 54), h = (spots.places.map(\.y).max() ?? 0) + size.height
            parts.append((h, { top in
                func area(_ i: Int) -> CGRect { CGRect(x: Self.pad + spots.places[i].x, y: top + spots.places[i].y, width: size.width, height: size.height) }
                for arrow in arrows { Self.arrow(area(arrow.from), area(arrow.to), tint) }
                for i in boxes.indices { let r = area(i), shape = NSBezierPath(roundedRect: r, xRadius: 12, yRadius: 12); fill.setFill(); shape.fill(); var points: CGFloat = 20; while points > 12, Self.tall(Self.text(boxes[i], points, .semibold), r.width - 14) > 48 { points -= 1 }; let label = Self.text(boxes[i], points, .semibold, .white, center: true), lh = Self.tall(label, r.width - 14); Self.put(label, CGRect(x: r.minX + 7, y: r.midY - lh / 2, width: r.width - 14, height: lh)) }
            }))
        default: return nil
        }
        let high = parts.map(\.height).reduce(0, +) + Self.pad * 1.7, room = frame.height - clear - foot - 36, scale = min(1, room / high), size = CGSize(width: ceil(wide * scale), height: ceil(high * scale))
        guard high > 0, let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.translateBy(x: 0, y: size.height); context.scaleBy(x: scale, y: -scale)
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        NSColor(srgbRed: 0.07, green: 0.07, blue: 0.11, alpha: 0.88).setFill(); NSBezierPath(roundedRect: CGRect(x: 0, y: 0, width: wide, height: high), xRadius: 22, yRadius: 22).fill()
        var y = Self.pad * 0.85; for part in parts { part.draw(y); y += part.height }
        NSGraphicsContext.restoreGraphicsState(); guard let made = context.makeImage() else { return nil }; image = made
        let onLeft = Caption.head(placement.valid, look: look).center.x >= frame.width / 2
        corner = CGPoint(x: onLeft ? 24 : frame.width - size.width - 24, y: clear + 18)
    }
    public var layer: CIImage { CIImage(cgImage: image).transformed(by: CGAffineTransform(translationX: corner.x, y: FigureComposer.size.height - corner.y - CGFloat(image.height))) }

    /// Rows from what comes first to what follows. Loops cannot push a box down for ever.
    static func arrange(_ count: Int, _ arrows: [Board.Arrow], width: CGFloat) -> (places: [CGPoint], box: CGFloat) {
        guard count > 0 else { return ([], 0) }
        var level = Array(repeating: 0, count: count); for _ in 0..<count { for arrow in arrows where level[arrow.to] <= level[arrow.from] && level[arrow.from] + 1 < count { level[arrow.to] = level[arrow.from] + 1 } }
        // Unconnected boxes simply fill rows of three.
        if arrows.isEmpty { level = (0..<count).map { $0 / 3 } }
        let used = Array(Set(level)).sorted(), rows = used.map { row in (0..<count).filter { level[$0] == row } }, most = CGFloat(rows.map(\.count).max() ?? 1), box = min(190, (width - (most - 1) * 18) / most)
        var places = Array(repeating: CGPoint.zero, count: count)
        for (y, row) in rows.enumerated() { let span = CGFloat(row.count) * box + CGFloat(row.count - 1) * 18; for (x, i) in row.enumerated() { places[i] = CGPoint(x: (width - span) / 2 + CGFloat(x) * (box + 18), y: CGFloat(y) * 96) } }
        return (places, box)
    }
    private static func arrow(_ a: CGRect, _ b: CGRect, _ color: NSColor) {
        func edge(_ r: CGRect, _ to: CGPoint) -> CGPoint { let dx = to.x - r.midX, dy = to.y - r.midY, s = min(dx == 0 ? .infinity : (r.width / 2 + 4) / abs(dx), dy == 0 ? .infinity : (r.height / 2 + 4) / abs(dy)); return CGPoint(x: r.midX + dx * s, y: r.midY + dy * s) }
        let from = edge(a, CGPoint(x: b.midX, y: b.midY)), to = edge(b, CGPoint(x: a.midX, y: a.midY)), turn = atan2(to.y - from.y, to.x - from.x), line = NSBezierPath(), head = NSBezierPath(); color.set()
        line.move(to: from); line.line(to: CGPoint(x: to.x - cos(turn) * 9, y: to.y - sin(turn) * 9)); line.lineWidth = 3; line.stroke()
        head.move(to: to); for side in [-0.45, 0.45] { head.line(to: CGPoint(x: to.x - cos(turn + side) * 15, y: to.y - sin(turn + side) * 15)) }; head.close(); head.fill()
    }
}

struct BoardCard: View {
    @ObservedObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: Binding(get: { model.drawing }, set: { model.setDrawing($0) })) { VStack(alignment: .leading, spacing: 3) { Text("Board").font(.system(size: 14, weight: .semibold)); Text("Lets Thea show things in your picture when you ask: a list, a note, a number, a table, a countdown or a simple diagram.").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }.frame(maxWidth: .infinity, alignment: .leading) }.toggleStyle(.switch).disabled(!model.canDraw)
            Text(model.canDraw ? "Try “Thea, put up an agenda: budget, hiring, launch”, then “tick off the first one” or “take that down”. It switches off when the meeting ends." : "Available during a call in Meeting mode.").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if model.board != nil { Button("Clear the board", action: model.clearBoard) }
        }.font(.system(size: 13)).card()
    }
}
#endif

import CoreGraphics
import Foundation
import simd

/// Works out a webcam's tilt and a clear place to stand from one small picture. Knows nothing about any
/// particular room: only that walls, doors and furniture have upright edges, and that floors are at the bottom.
public struct RoomFinder {
    public static let width = 640, height = 360
    let pixels: [UInt8], people: [UInt8]?
    private let grey: [Float]
    private var w: Int { Self.width }
    private var h: Int { Self.height }

    /// BGRA rows from the top, and an optional mask of the same size that is bright where people are.
    public init(pixels: [UInt8], people: [UInt8]? = nil) {
        self.pixels = pixels; self.people = people
        grey = stride(from: 0, to: pixels.count, by: 4).map { Float(pixels[$0]) * 0.11 + Float(pixels[$0 + 1]) * 0.59 + Float(pixels[$0 + 2]) * 0.3 }
    }
    private func isPerson(_ x: Int, _ y: Int) -> Bool { (people?[y * w + x] ?? 0) > 90 }

    /// The horizon's height in the picture, or nil when there are too few upright edges to tell.
    /// Looking down makes uprights lean apart toward the top; how much they lean gives the tilt.
    public func horizon() -> Double? {
        var edges: [(x: Double, y: Double, lean: Double, weight: Double)] = []
        for y in stride(from: 3, to: h - 3, by: 2) { for x in stride(from: 3, to: w - 3, by: 1) {
            func g(_ dx: Int, _ dy: Int) -> Float { grey[(y + dy) * w + x + dx] }
            let gx = Double(g(1, -1) + 2 * g(1, 0) + g(1, 1) - g(-1, -1) - 2 * g(-1, 0) - g(-1, 1)), gy = Double(g(-1, 1) + 2 * g(0, 1) + g(1, 1) - g(-1, -1) - 2 * g(0, -1) - g(1, -1)), strength = hypot(gx, gy)
            guard strength > 45, abs(gy) < abs(gx) * 0.6, !isPerson(x, y) else { continue }
            edges.append((Double(x) - Double(w) / 2, Double(y) - Double(h) / 2, atan(-gy / gx), min(strength, 260)))
        } }
        guard edges.count > 500 else { return nil }
        if edges.count > 14000 { let step = Double(edges.count) / 14000; edges = stride(from: 0, to: Double(edges.count), by: step).map { edges[Int($0)] } }
        let f = Double(h) * RoomCamera.focal, total = edges.reduce(0) { $0 + $1.weight }
        func score(_ tilt: Double, _ roll: Double) -> Double {
            let t = tan(tilt * .pi / 180), sr = sin(roll * .pi / 180) * f, cr = cos(roll * .pi / 180) * f
            return edges.reduce(0) { sum, e in let off = (atan((-e.x * t - sr) / (-e.y * t + cr)) - e.lean) * 180 / .pi / 1.6; return off * off > 9 ? sum : sum + e.weight * exp(-off * off) } / total
        }
        var best = (tilt: 0.0, roll: 0.0, score: -1.0)
        for tilt in stride(from: -16.0, through: 46, by: 1) { for roll in stride(from: -4.0, through: 4, by: 1) { let s = score(tilt, roll); if s > best.score { best = (tilt, roll, s) } } }
        for tilt in stride(from: best.tilt - 1, through: best.tilt + 1, by: 0.25) { let s = score(tilt, best.roll); if s > best.score { best.tilt = tilt; best.score = s } }
        // A real answer stands clear of the alternatives.
        let others = max(score(best.tilt - 9, best.roll), score(best.tilt + 9, best.roll))
        guard best.score > 0.12, best.score > others * 1.12 else { return nil }
        return 0.5 - tan(best.tilt * .pi / 180) * RoomCamera.focal
    }

    private func patch(_ cx: Double, _ cy: Double, _ rx: Double, _ ry: Double) -> (color: SIMD3<Double>, rough: Double, people: Double) {
        var color = SIMD3<Double>(), rough = 0.0, blocked = 0.0, n = 0.0
        for y in stride(from: max(1, Int(cy - ry)), to: min(h - 1, Int(cy + ry) + 1), by: 2) { for x in stride(from: max(1, Int(cx - rx)), to: min(w - 1, Int(cx + rx) + 1), by: 2) {
            let i = (y * w + x) * 4; let here = grey[y * w + x], across = abs(grey[y * w + x + 1] - here), down = abs(grey[(y + 1) * w + x] - here); color += SIMD3<Double>(Double(pixels[i + 2]), Double(pixels[i + 1]), Double(pixels[i])); rough += Double(across + down); if isPerson(x, y) { blocked += 1 }; n += 1
        } }
        return n > 0 ? (color / n, rough / n, blocked / n) : (color, 99, 1)
    }
    /// The middle of a plain, unblocked piece of wall big enough for a sign, as fractions of the picture.
    /// Prefers high and central, and keeps away from where Thea stands.
    public func wall(width: Double, aspect: Double, avoiding thea: Placement) -> SIMD2<Double>? {
        let rx = Double(w) * width / 2, ry = rx * aspect, camera = RoomCamera(thea, size: CGSize(width: w, height: h)), head = camera.project(SIMD3(0, 178, 0)), feet = camera.project(.zero), half = (feet.y - head.y) * 0.34
        var best: SIMD2<Double>?, top = -Double.infinity
        // Meeting apps trim the edges of small pictures.
        for y in stride(from: ry + 20, through: Double(h) * 0.52, by: 6) { for x in stride(from: rx + 28, through: Double(w) - rx - 28, by: 8) {
            if thea.inRoom, abs(x - feet.x) < rx + half, y + ry > head.y - 6 { continue }
            let here = patch(x, y, rx * 1.06, ry * 1.12); guard here.people < 0.02 else { continue }
            let light = (here.color.x + here.color.y + here.color.z) / 3, score = -here.rough * 3 - abs(x / Double(w) - 0.5) * 9 - y / Double(h) * 8 - (light < 45 ? 8 : 0)
            if score > top { top = score; best = SIMD2(x / Double(w), y / Double(h)) }
        } }
        return top > -30 ? best : nil
    }
    /// A spot low in the picture that looks like floor and that nobody is in front of.
    public func place(_ start: Placement) -> Placement {
        var best = start.valid, top = -Double.infinity
        for y in stride(from: 0.74, through: 0.95, by: 0.035) { for x in stride(from: 0.08, through: 0.92, by: 0.03) {
            var p = start; p.x = x; p.y = y; guard p.valid == p else { continue }
            let camera = RoomCamera(p, size: CGSize(width: w, height: h)), feet = camera.project(.zero), head = camera.project(SIMD3(0, 178, 0)), tall = feet.y - head.y
            guard tall > 20, feet.x - tall * 0.34 > 4, feet.x + tall * 0.34 < Double(w) - 4, head.y > 0 else { continue }
            let body = patch(feet.x, (feet.y + head.y) / 2, tall * 0.36, tall * 0.5), ground = patch(feet.x, feet.y - tall * 0.03, tall * 0.34, tall * 0.09)
            // Floor carries on toward the camera; a wall or bed changes to something else below.
            let near = patch(feet.x + (Double(w) / 2 - feet.x) * 0.05, min(Double(h) - 8, feet.y + tall * 0.24), tall * 0.25, tall * 0.06)
            let value = -body.people * 9 - ground.people * 4 - near.people * 1.5 - min(ground.rough, 40) * 0.035 - simd_length(ground.color - near.color) * 0.012 - abs(y - 0.88) * 2.2 - abs(x - start.x) * 0.25
            if value > top { top = value; best = p }
        } }
        return best
    }
}

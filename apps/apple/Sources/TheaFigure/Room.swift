import CoreGraphics
import Foundation
import simd

/// Where Thea stands in a webcam picture. Positions are fractions of the picture, from its top left.
public struct Placement: Codable, Equatable, Sendable {
    /// False draws her flat in the corner instead.
    public var inRoom = true
    /// The point on the floor she stands on.
    public var x = 0.89, y = 0.885
    /// Her height in metres.
    public var height = 0.5
    /// Where the horizon would be. Near the top means the camera looks down.
    public var horizon = 0.15
    /// Whether people in the picture pass in front of her.
    public var behindPeople = true
    /// Nil follows the brightest part of the room.
    public var lamp: Lamp?
    public var shadow = 0.7
    /// Light set by hand, in degrees. Around: 0 is in front of her, -90 the picture's left, 90 its right.
    public struct Lamp: Codable, Equatable, Sendable { public var around: Double, high: Double; public init(around: Double, high: Double) { self.around = around; self.high = high }
        public var toward: SIMD3<Double> { let a = around * .pi / 180, e = high * .pi / 180; return SIMD3(sin(a) * cos(e), sin(e), cos(a) * cos(e)) } }
    public init() {}
    /// Settings saved by an older version keep working.
    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self); self.init()
        inRoom = try box.decodeIfPresent(Bool.self, forKey: .inRoom) ?? inRoom; x = try box.decodeIfPresent(Double.self, forKey: .x) ?? x; y = try box.decodeIfPresent(Double.self, forKey: .y) ?? y
        height = try box.decodeIfPresent(Double.self, forKey: .height) ?? height; horizon = try box.decodeIfPresent(Double.self, forKey: .horizon) ?? horizon
        behindPeople = try box.decodeIfPresent(Bool.self, forKey: .behindPeople) ?? behindPeople; lamp = try box.decodeIfPresent(Lamp.self, forKey: .lamp); shadow = try box.decodeIfPresent(Double.self, forKey: .shadow) ?? shadow
    }
    /// Keeps her on visible floor, well below the horizon.
    public var valid: Placement { var p = self; p.horizon = min(0.6, max(-0.4, horizon)); p.x = min(0.98, max(0.02, x)); p.y = min(0.99, max(p.horizon + 0.22, y)); p.height = min(1.2, max(0.2, height)); return p }
}

/// The webcam's viewpoint, expressed around Thea's feet with her facing the camera.
public struct RoomCamera {
    /// Typical of a webcam on a monitor.
    static let metresUp = 1.25, focal = 1.04
    public let eye, right, up, ahead: SIMD3<Double>
    /// Centre of the picture, and the part of it worth drawing, in pixels from the top left.
    public let center: SIMD2<Double>, crop: CGRect
    let toFigure: (SIMD3<Double>) -> SIMD3<Double>

    public init(_ placement: Placement, size: CGSize) {
        let p = placement.valid, w = Double(size.width), h = Double(size.height), f = h * Self.focal
        let pitch = atan((0.5 - p.horizon) * h / f), s = sin(pitch), c = cos(pitch)
        let units = 178 / p.height, high = Self.metresUp * units
        // World: x right, y up, -z away from the camera.
        let forward = SIMD3(0, -s, -c), upward = SIMD3(0, c, -s), sideways = SIMD3(1.0, 0, 0)
        let gx = (p.x - 0.5) * w / f, gy = (0.5 - p.y) * h / f, ray = forward + sideways * gx + upward * gy, reach = high / -ray.y
        let feet = SIMD3(0, high, 0) + ray * reach, z = simd_normalize(SIMD3(-feet.x, 0, -feet.z)), x = simd_cross(SIMD3(0, 1, 0), z)
        let turn: (SIMD3<Double>) -> SIMD3<Double> = { SIMD3(simd_dot($0, x), $0.y, simd_dot($0, z)) }
        toFigure = turn
        let from = turn(SIMD3(0, high, 0) - SIMD3(feet.x, 0, feet.z)), r1 = turn(sideways), u1 = turn(upward), a1 = turn(forward)
        func seen(_ point: SIMD3<Double>) -> SIMD2<Double> { let v = point - from, depth = simd_dot(v, a1); return SIMD2(w / 2 + simd_dot(v, r1) * f / depth, h / 2 - simd_dot(v, u1) * f / depth) }
        let foot = seen(.zero), top = seen(SIMD3(0, 178, 0)), stands = top - foot
        // A wide lens stretches things near its edge until spheres look like eggs. Aim a second lens straight
        // at her instead, keeping her size, her place on the floor and the way uprights lean there.
        let aim = simd_normalize(SIMD3(0, 85, 0) - from), r0 = simd_normalize(simd_cross(aim, SIMD3(0, 1, 0))), u0 = simd_cross(r0, aim), lean = atan2(stands.x, -stands.y)
        let r2 = r0 * cos(lean) + u0 * sin(lean), u2 = u0 * cos(lean) - r0 * sin(lean)
        func plain(_ point: SIMD3<Double>) -> SIMD2<Double> { let v = point - from, depth = simd_dot(v, aim); return SIMD2(simd_dot(v, r2) / depth, -simd_dot(v, u2) / depth) }
        let zoom = simd_length(stands) / simd_length(plain(SIMD3(0, 178, 0)) - plain(.zero))
        eye = from; right = r2; up = u2; ahead = aim * zoom; center = foot - plain(.zero) * zoom
        let scale = zoom / simd_length(from)
        crop = CGRect(x: foot.x - 230 * scale, y: foot.y - 285 * scale, width: 460 * scale, height: 400 * scale).integral.intersection(CGRect(origin: .zero, size: size)).integral
    }
    /// Where a point near Thea appears in the picture.
    public func project(_ point: SIMD3<Double>) -> CGPoint {
        let v = point - eye, f = simd_length(ahead), depth = simd_dot(v, ahead) / f
        return CGPoint(x: center.x + simd_dot(v, right) * f / depth, y: center.y - simd_dot(v, up) * f / depth)
    }
}

/// The room's light, measured from a tiny copy of the webcam picture.
public struct RoomLight: Equatable {
    public static let width = 48, height = 27
    /// BGRA rows from the top.
    public var pixels: [UInt8]
    /// Toward the brightest side of the room: x right, y up, z toward the camera.
    public var toward: SIMD3<Double>
    public var color, ambient, floor: SIMD3<Double>
    public var shadow = 0.7

    public init(pixels: [UInt8], feet: Placement) {
        self.pixels = pixels
        func linear(_ v: UInt8) -> Double { pow(Double(v) / 255, 2.2) }
        var sum = SIMD3<Double>(), bright = SIMD3<Double>(), weight = 0.0, sideways = 0.0, ground = SIMD3<Double>(), tiles = 0.0
        for y in 0..<Self.height { for x in 0..<Self.width {
            let i = (y * Self.width + x) * 4, c = SIMD3(linear(pixels[i + 2]), linear(pixels[i + 1]), linear(pixels[i])), l = simd_dot(c, SIMD3(0.21, 0.72, 0.07))
            sum += c; let w = pow(l, 12); weight += w; bright += c * w; sideways += w * (Double(x) / Double(Self.width - 1) * 2 - 1)
            let dx = Double(x) / Double(Self.width) - feet.x, dy = Double(y) / Double(Self.height) - feet.y
            if abs(dx) < 0.09, abs(dy) < 0.11 { ground += c; tiles += 1 }
        } }
        let count = Double(Self.width * Self.height)
        ambient = sum / count; color = weight > 0 ? bright / weight : SIMD3(repeating: 0.5); floor = tiles > 0 ? ground / tiles : ambient
        // Only the very brightest parts count, so a white wall does not outvote a window.
        let lean = weight > 0 ? max(-1, min(1, sideways / weight * 3)) : 0
        toward = feet.lamp?.toward ?? simd_normalize(SIMD3(lean * 1.05, 0.95, 0.35)); shadow = feet.shadow
    }
    /// Changes gradually, so she never flickers as people move.
    public func blended(toward next: RoomLight, _ amount: Double) -> RoomLight {
        var out = next; out.toward = simd_normalize(toward + (next.toward - toward) * amount); out.color = color + (next.color - color) * amount; out.ambient = ambient + (next.ambient - ambient) * amount; out.floor = floor + (next.floor - floor) * amount
        out.pixels = zip(pixels, next.pixels).map { (old: UInt8, new: UInt8) -> UInt8 in let from = Double(old), step = (Double(new) - from) * amount; return UInt8(max(0, min(255, from + step))) }
        return out
    }
}

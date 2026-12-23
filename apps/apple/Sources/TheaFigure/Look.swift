import Foundation
import simd

/// How this Thea looks. The server keeps it, so she is the same on every device.
public struct Look: Codable, Equatable, Sendable {
    public static let standard = Look()
    public static let heads = 0.4...1.2
    /// Her glass, as #RRGGBB.
    public var color = "#A082FF"
    /// Head size compared with her body.
    public var head = 0.635
    public init(color: String = "#A082FF", head: Double = 0.635) { self.color = color; self.head = head }
    public var valid: Look { Look(color: Self.rgb(color) == nil ? Look.standard.color : color.uppercased(), head: min(Self.heads.upperBound, max(Self.heads.lowerBound, head.isFinite ? head : 0.635))) }

    /// Ready-made colours. iPhones can only show icons built into the app, so these are also the icons.
    public static let colors = [("Violet", "#A082FF"), ("Blue", "#4C9BFF"), ("Teal", "#2FD3C4"), ("Green", "#4FD36B"), ("Yellow", "#FFC53D"), ("Orange", "#FF7A45"), ("Pink", "#FF5C8A"), ("White", "#E9ECF5"), ("Black", "#23262F")]
    /// The ready-made colour that looks most like hers.
    public var nearest: String {
        func seen(_ hex: String) -> SIMD3<Double> {
            let c = Self.linear(Self.rgb(hex) ?? .one), l = cbrt(0.4122 * c.x + 0.5363 * c.y + 0.0515 * c.z), m = cbrt(0.2119 * c.x + 0.6807 * c.y + 0.1074 * c.z), s = cbrt(0.0883 * c.x + 0.2817 * c.y + 0.63 * c.z)
            // Lightness counts for less than colour: dark green is still green.
            return SIMD3((0.2105 * l + 0.7936 * m - 0.0041 * s) * 0.22, 1.978 * l - 2.4286 * m + 0.4506 * s, 0.0259 * l + 0.7828 * m - 0.8087 * s)
        }
        let hers = seen(valid.color); return Self.colors.min { simd_distance(seen($0.1), hers) < simd_distance(seen($1.1), hers) }!.0
    }
    /// Behind her on an app icon, top and bottom.
    func plate(_ style: Figure.IconStyle) -> [SIMD3<Double>] {
        let c = Self.rgb(valid.color) ?? .one, light = Self.bright(c)
        func mix(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ t: Double) -> SIMD3<Double> { a + (b - a) * t }
        switch style {
        // A pale Thea needs something darker behind her than white.
        case .light: return light > 0.7 ? [SIMD3(0.66, 0.7, 0.8), SIMD3(0.8, 0.83, 0.9)] : [mix(.one, c, 0.12), mix(.one, c, 0.34)]
        // A black one needs something lighter than black.
        case .dark: return light < 0.05 ? [SIMD3(0.42, 0.44, 0.52), SIMD3(0.25, 0.27, 0.33)] : valid.color == Look.standard.color ? [SIMD3(0.2, 0.18, 0.33), SIMD3(0.07, 0.07, 0.12)] : [mix(SIMD3(0.11, 0.11, 0.15), c, 0.17), mix(SIMD3(0.05, 0.05, 0.08), c, 0.05)]
        case .tinted: return [SIMD3(repeating: 0.16), SIMD3(repeating: 0.04)]
        }
    }

    /// Her height never changes, so a bigger head means a smaller body.
    public var body: Double { 85 / (1 + valid.head) }
    public var skull: Double { 85 - body }

    public static func rgb(_ hex: String) -> SIMD3<Double>? {
        let digits = hex.hasPrefix("#") ? hex.dropFirst() : hex[...]
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        return SIMD3(Double(value >> 16 & 255), Double(value >> 8 & 255), Double(value & 255)) / 255
    }
    public static func hex(_ c: SIMD3<Double>) -> String { "#" + [c.x, c.y, c.z].map { String(format: "%02X", Int((min(1, max(0, $0)) * 255).rounded())) }.joined() }

    static func linear(_ c: SIMD3<Double>) -> SIMD3<Double> { SIMD3(pow(c.x, 2.2), pow(c.y, 2.2), pow(c.z, 2.2)) }
    /// Everything about her was designed in violet and a pinker neighbour of it. This carries both to the chosen
    /// colour and leaves white alone, so highlights stay clean. The original colour gives back exactly the original.
    var tint: simd_double3x3 {
        guard self.valid.color != Look.standard.color, let picked = Self.rgb(color), let first = Self.rgb(Look.standard.color) else { return matrix_identity_double3x3 }
        func pair(_ c: SIMD3<Double>) -> simd_double3x3 {
            var own = Self.linear(c); let bright = simd_dot(own, SIMD3(0.2126, 0.7152, 0.0722)); own *= min(1, (0.42 / max(0.001, bright)).squareRoot())
            return simd_double3x3(SIMD3(repeating: 1), own, Self.neighbour(own))
        }
        return pair(picked) * pair(first).inverse
    }
    /// The same colour, paler and a little further round the wheel.
    private static func neighbour(_ c: SIMD3<Double>) -> SIMD3<Double> {
        let high = c.max(), low = c.min(), range = high - low; guard range > 1e-6 else { return c * 0.999 }
        var hue = high == c.x ? (c.y - c.z) / range : high == c.y ? 2 + (c.z - c.x) / range : 4 + (c.x - c.y) / range
        hue = (hue + 0.65 + 6).truncatingRemainder(dividingBy: 6); let s = range / high * 0.56
        func part(_ n: Double) -> Double { let k = (n + hue).truncatingRemainder(dividingBy: 6); return high * (1 - s * max(0, min(k, 4 - k, 1))) }
        return SIMD3(part(5), part(3), part(1))
    }
    private static func bright(_ c: SIMD3<Double>) -> Double { simd_dot(linear(c), SIMD3(0.2126, 0.7152, 0.0722)) }
    private static func screen(_ l: SIMD3<Double>) -> SIMD3<Double> { SIMD3(pow(min(1, max(0, l.x)), 1 / 2.2), pow(min(1, max(0, l.y)), 1 / 2.2), pow(min(1, max(0, l.z)), 1 / 2.2)) }
    /// Her colour for buttons, dark enough for white words and light enough to show on a dark window.
    public var accent: SIMD3<Double> {
        guard valid.color != Look.standard.color, let c = Self.rgb(color) else { return SIMD3(0.46, 0.36, 0.85) }
        let light = Self.bright(c); return light > 0.17 ? Self.screen(Self.linear(c) * (0.17 / light)) : light < 0.07 ? Self.screen(Self.linear(c) + (0.07 - light)) : c
    }
    /// Her colour for small icons and words on a dark window.
    public var pale: SIMD3<Double> {
        guard valid.color != Look.standard.color, let c = Self.rgb(color) else { return SIMD3(0.76, 0.69, 1) }
        let light = Self.bright(c); guard light < 0.46 else { return c }
        let mix = (0.46 - light) / (1 - light); return Self.screen(Self.linear(c) * (1 - mix) + mix)
    }
    public func paint(_ c: SIMD3<Double>) -> SIMD3<Double> { let l = tint * Self.linear(c); return SIMD3(pow(min(1, max(0, l.x)), 1 / 2.2), pow(min(1, max(0, l.y)), 1 / 2.2), pow(min(1, max(0, l.z)), 1 / 2.2)) }
}

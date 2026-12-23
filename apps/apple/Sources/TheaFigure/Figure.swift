import CoreGraphics
import Foundation
import simd

public enum Mood: Equatable { case asleep, listening, thinking, talking, happy }

/// Where every part of Thea is at one instant.
public struct Pose: Equatable {
    public var headX = 0.0, headY = 0.0, tilt = 0.0
    public var eyes = 1.0, lookX = 0.0, lookY = 0.0, smile = 0.0, mouth = 0.0
    public var wide = 1.0, tall = 1.0, glow = 0.0, color = 1.0
    /// How far she floats above the ground, and how far she has drifted sideways.
    public var lift = 0.0, sway = 0.0
    /// Drives the slow movement inside the glass.
    public var time = 0.0

    /// Repeatable randomness: the same moment always gives the same choice.
    private static func chance(_ n: Double, _ salt: Double) -> Double { let v = sin(n * 12.9898 + salt * 78.233) * 43758.5453; return v - v.rounded(.down) }
    /// Swings that never line up, so no loop is visible.
    private static func drift(_ t: Double, _ salt: Double) -> Double { (sin(t * 0.83 + salt) + sin(t * 1.31 + salt * 2.3) * 0.7 + sin(t * 2.17 + salt * 4.1) * 0.35) / 2.05 }

    static func target(_ mood: Mood, level: Double, time t: Double) -> Pose {
        var p = Pose()
        switch mood {
        case .asleep:
            // Deep, slow breathing; her head sinks, then catches itself.
            let breath = sin(t * 1.5), nod = (t / 7).truncatingRemainder(dividingBy: 1), sink = nod < 0.8 ? nod / 0.8 : (1 - nod) / 0.2
            p.tall = 1 + breath * 0.05; p.wide = 1 - breath * 0.03; p.sway = sin(t * 0.75) * 4
            p.headX = 5 + sin(t * 1.1) * 5; p.headY = 8 + sink * 5 - breath * 3; p.tilt = 9 + sink * 10 + sin(t * 1.1 + 0.7) * 7
            p.eyes = 0; p.color = 0.5; p.glow = 0.05 + breath * 0.04
        case .listening, .thinking, .talking:
            let float = sin(t * 2.0)
            p.lift = 8 + float * 4.5; p.sway = drift(t * 0.9, 1) * 5
            p.tall = 1 - cos(t * 2.0) * 0.022; p.wide = 1 + cos(t * 2.0) * 0.016
            p.headY = -2 - sin(t * 2.0 - 0.9) * 3.5; p.headX = drift(t, 5) * 5; p.tilt = drift(t * 0.9, 9) * 7
            p.glow = 0.12 + 0.06 * sin(t * 1.4)
            // Glances: quick to arrive, then held for a second or two.
            let glance = (t / 1.9).rounded(.down)
            if chance(glance, 1) > 0.3 { p.lookX = (chance(glance, 2) - 0.5) * 9; p.lookY = (chance(glance, 3) - 0.55) * 6; p.headX += p.lookX * 0.5; p.tilt += p.lookX * 0.8 }
            if mood == .listening {
                // Every few seconds, one small gesture.
                let turn = (t / 5.5).rounded(.down), into = (t - turn * 5.5) / 1.3
                if into < 1 {
                    let swell = pow(sin(into * .pi), 2), kind = chance(turn, 7)
                    if kind < 0.28 { p.tilt += swell * (chance(turn, 8) > 0.5 ? 17 : -17); p.headY -= swell * 4 }                                  // curious
                    else if kind < 0.52 { p.headY += sin(into * .pi * 4) * 5 * swell; p.lookY = 2 * swell }                                           // nod
                    else if kind < 0.76 { p.lift += swell * 13; p.tall += sin(into * .pi * 2) * 0.09; p.wide -= sin(into * .pi * 2) * 0.06 }          // hop
                    else { p.headX += sin(into * .pi * 2) * 9; p.lookX = sin(into * .pi * 2) * 6; p.tilt += sin(into * .pi * 2) * 9 }                 // look around
                }
            } else if mood == .thinking {
                // Her head circles slowly while the light inside turns over.
                p.headX = 6 + sin(t * 2.3) * 7; p.headY = -5 + cos(t * 2.3) * 4; p.tilt = 9 + sin(t * 2.3 + 0.6) * 7
                p.lookX = 3.5 + sin(t * 1.15) * 2.5; p.lookY = -5 + cos(t * 1.7) * 1.5; p.glow = 0.3 + 0.22 * sin(t * 3.4)
            } else {
                // Her voice sets the size of every movement; between words she still floats.
                p.lift += level * 7 + sin(t * 8.6) * level * 3; p.sway += sin(t * 2.9) * level * 5
                p.headY -= level * 9 - sin(t * 10.4) * level * 3.5; p.headX += sin(t * 3.7) * level * 5; p.tilt += sin(t * 3.1) * level * 10
                p.mouth = level; p.wide += level * 0.07; p.tall -= level * 0.06; p.glow = 0.18 + level * 0.82
            }
        case .happy:
            let hop = abs(sin(t * 6))
            p.lift = 4 + hop * 20; p.headY = -3 - hop * 5; p.tilt = sin(t * 6) * 11; p.sway = sin(t * 6) * 5
            p.smile = 1; p.wide = 1.06 - hop * 0.11; p.tall = 0.94 + hop * 0.13; p.glow = 0.55
        }
        return p
    }
    /// A still pose for reduced motion, icons and standby pictures.
    public static func still(_ mood: Mood) -> Pose {
        var p = Pose(); p.lift = 6
        switch mood {
        case .asleep: p.lift = 0; p.headX = 6; p.headY = 12; p.tilt = 15; p.eyes = 0; p.color = 0.5
        case .listening: p.glow = 0.12
        case .thinking: p.headX = 8; p.headY = -3; p.tilt = 12; p.lookX = 4; p.lookY = -6; p.glow = 0.3
        case .talking: p.headY = -9; p.tilt = -4; p.mouth = 0.5; p.wide = 1.035; p.tall = 0.97; p.glow = 0.6
        case .happy: p.lift = 14; p.headY = -6; p.smile = 1; p.glow = 0.5
        }
        return p
    }
}

/// Follows the target pose on springs, so her parts lag, overshoot and settle like real things.
public struct Animator {
    private var pose = Pose.still(.asleep), speed: [PartialKeyPath<Pose>: Double] = [:], last: Double?
    public init() {}
    /// Slower than life only while filming, where drawing a window takes longer than a frame.
    nonisolated(unsafe) public static var pace = 1.0
    public mutating func step(_ mood: Mood, level: Double, time clock: Double) -> Pose {
        let time = clock * Self.pace
        let dt = min(0.1, max(0, time - (last ?? time))); last = time
        let want = Pose.target(mood, level: min(1, max(0, level)), time: time), pieces = max(1, Int((dt * 240).rounded(.up))), h = dt / Double(pieces)
        /// Lower `calm` wobbles more; 1 never overshoots.
        func spring(_ path: WritableKeyPath<Pose, Double>, _ stiffness: Double, calm: Double) {
            var v = speed[path] ?? 0
            for _ in 0..<pieces { v += ((want[keyPath: path] - pose[keyPath: path]) * stiffness * stiffness - v * 2 * calm * stiffness) * h; pose[keyPath: path] += v * h }
            speed[path] = v
        }
        for path in [\Pose.headX, \.headY, \.tilt] { spring(path, 13, calm: 0.42) }
        for path in [\Pose.lift, \.sway] { spring(path, 11, calm: 0.62) }
        for path in [\Pose.wide, \.tall] { spring(path, 17, calm: 0.38) }
        for path in [\Pose.lookX, \.lookY] { spring(path, 20, calm: 0.85) }
        for path in [\Pose.eyes, \.smile, \.mouth, \.glow] { spring(path, 26, calm: 1) }
        spring(\.color, 7, calm: 1)
        pose.lift = max(0, pose.lift)
        var shown = pose; shown.time = time; shown.eyes = min(1.1, max(0, shown.eyes)); shown.mouth = max(0, shown.mouth); shown.glow = max(0, shown.glow)
        // Uneven blinks, sometimes two in a row.
        let slot = (time / 3.4).rounded(.down), start = slot * 3.4 + 0.6 + 2 * abs(sin(slot * 12.9898))
        for since in [time - start, sin(slot * 7.7) > 0.45 ? time - start - 0.26 : -1] where since > 0 && since < 0.17 { shown.eyes *= abs(since / 0.085 - 1) }
        return shown
    }
}

/// Draws Thea: a floating head above a larger body. The same code serves the app, webcam and icons.
/// `draw` is the flat version, used only without a GPU.
public enum Figure {
    /// Design space, y pointing down.
    public static let size = CGSize(width: 240, height: 270)
    private static let space = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let lock = NSLock()
    nonisolated(unsafe) private static var current = Look.standard
    /// Her look everywhere, unless a picture asks for another.
    public static var look: Look { get { lock.withLock { current } } set { lock.withLock { current = newValue.valid } } }

    public static func draw(_ p: Pose, in context: CGContext, rect: CGRect, shadow: Bool = true, look: Look = Figure.look) {
        func tint(_ r: Double, _ g: Double, _ b: Double, _ color: Double, _ alpha: Double = 1) -> CGColor { let c = look.paint(SIMD3(r, g, b)); return Self.tint(c.x, c.y, c.z, color, alpha) }
        context.saveGState(); defer { context.restoreGState() }
        let scale = min(rect.width / size.width, rect.height / size.height)
        context.translateBy(x: rect.midX - size.width * scale / 2, y: rect.midY - size.height * scale / 2); context.scaleBy(x: scale, y: scale)
        let ground = 246.0, half = look.body, skull = look.skull, body = CGPoint(x: 120 + p.sway, y: ground - 8 - half * p.tall - p.lift)
        if shadow { fill(context, CGRect(x: 120 - 46, y: ground - 5, width: 92, height: 11), CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.26)) }
        // Kept inside the frame at full strength so its edge never shows.
        radial(context, center: body, radius: 74 + p.glow * 32, colors: [tint(0.63, 0.55, 1, p.color, 0.22 + p.glow * 0.5), tint(0.63, 0.55, 1, p.color, 0)], stops: [0, 1], from: body)
        ball(context, center: body, rx: half * p.wide, ry: half * p.tall, color: p.color, look: look)

        context.translateBy(x: body.x + p.headX, y: body.y - half * p.tall - skull - 3 + p.headY); context.rotate(by: p.tilt * .pi / 180)
        ball(context, center: .zero, rx: skull, ry: skull, color: p.color, look: look)
        context.scaleBy(x: skull / 33, y: skull / 33)
        let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.62 + 0.38 * p.color)
        context.setStrokeColor(white); context.setLineWidth(4); context.setLineCap(.round)
        for side in [-10.0, 10] {
            let x = 2 + side + p.lookX, y = 1 + p.lookY
            if p.smile > 0.5 { context.move(to: CGPoint(x: x - 6, y: y + 3)); context.addQuadCurve(to: CGPoint(x: x + 6, y: y + 3), control: CGPoint(x: x, y: y - 8)); context.strokePath() }
            else if p.eyes < 0.25 { context.move(to: CGPoint(x: x - 5, y: y)); context.addLine(to: CGPoint(x: x + 5, y: y)); context.strokePath() }
            else { fill(context, CGRect(x: x - 4.8, y: y - 8 * p.eyes, width: 9.6, height: 16 * p.eyes), white) }
        }
        if p.mouth > 0.06 { let w = 4 + p.mouth * 8, h = 2 + p.mouth * 9; fill(context, CGRect(x: 2 + p.lookX * 0.6 - w / 2, y: 17 - h / 2, width: w, height: h), white) }
    }
    private static func fill(_ context: CGContext, _ rect: CGRect, _ color: CGColor) { context.setFillColor(color); context.fillEllipse(in: rect) }
    private static func tint(_ r: Double, _ g: Double, _ b: Double, _ color: Double, _ alpha: Double = 1) -> CGColor {
        let grey = (r * 0.3 + g * 0.59 + b * 0.11) * 0.82, c = min(1, max(0, color))
        return CGColor(srgbRed: grey + (r - grey) * c, green: grey + (g - grey) * c, blue: grey + (b - grey) * c, alpha: alpha)
    }
    private static func radial(_ context: CGContext, center: CGPoint, radius: Double, colors: [CGColor], stops: [CGFloat], from: CGPoint) {
        guard let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: stops) else { return }
        context.drawRadialGradient(gradient, startCenter: from, startRadius: 0, endCenter: center, endRadius: radius, options: [])
    }
    private static func ball(_ context: CGContext, center: CGPoint, rx: Double, ry: Double, color: Double, look: Look) {
        func tint(_ r: Double, _ g: Double, _ b: Double, _ color: Double) -> CGColor { let c = look.paint(SIMD3(r, g, b)); return Self.tint(c.x, c.y, c.z, color) }
        context.saveGState(); defer { context.restoreGState() }
        context.addEllipse(in: CGRect(x: center.x - rx, y: center.y - ry, width: rx * 2, height: ry * 2)); context.clip()
        context.translateBy(x: center.x, y: center.y); context.scaleBy(x: rx, y: ry)
        guard let gradient = CGGradient(colorsSpace: space, colors: [tint(0.94, 0.92, 1, color), tint(0.72, 0.65, 0.95, color), tint(0.44, 0.38, 0.72, color), tint(0.17, 0.14, 0.31, color)] as CFArray, locations: [0, 0.3, 0.68, 1]) else { return }
        let light = CGPoint(x: -0.32, y: -0.48)
        context.drawRadialGradient(gradient, startCenter: light, startRadius: 0, endCenter: light, endRadius: 1.7, options: .drawsAfterEndLocation)
    }

    /// In 3D where there is a GPU, otherwise drawn flat.
    public static func image(_ pose: Pose, width: Int, height: Int, samples: Int = 3, background: ((CGContext) -> Void)? = nil, rect: CGRect? = nil, shadow: Bool = true, look: Look = Figure.look) -> CGImage? {
        let area = rect ?? CGRect(x: 0, y: 0, width: width, height: height), solid = FigureRenderer.shared?.image(pose, width: Int(area.width), height: Int(area.height), samples: samples, shadow: shadow, look: look)
        if background == nil, rect == nil, let solid { return solid }
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.translateBy(x: 0, y: CGFloat(height)); context.scaleBy(x: 1, y: -1)
        background?(context)
        if let solid { context.saveGState(); context.translateBy(x: area.minX, y: area.maxY); context.scaleBy(x: 1, y: -1); context.draw(solid, in: CGRect(origin: .zero, size: area.size)); context.restoreGState() }
        else { draw(pose, in: context, rect: area, shadow: shadow, look: look) }
        return context.makeImage()
    }
    /// iOS cuts its own corners, so `full` fills the square.
    public enum IconStyle: String, CaseIterable { case light, dark, tinted }
    /// Her on a plate in her own colour; the phone adds its own for `tinted`. `full` is for iPhones, which round the corners themselves.
    public static func appIcon(_ side: Int, full: Bool = false, look: Look = .standard, style: IconStyle = .dark) -> CGImage? {
        let s = CGFloat(side), plate = full ? CGRect(x: 0, y: 0, width: s, height: s) : CGRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8), shades = look.plate(style)
        return image(.still(.listening), width: side, height: side, background: { context in
            context.saveGState(); context.addPath(CGPath(roundedRect: plate, cornerWidth: full ? 0 : s * 0.18, cornerHeight: full ? 0 : s * 0.18, transform: nil)); context.clip()
            if let gradient = CGGradient(colorsSpace: space, colors: shades.map { CGColor(srgbRed: $0.x, green: $0.y, blue: $0.z, alpha: 1) } as CFArray, locations: [0, 1]) { context.drawLinearGradient(gradient, start: plate.origin, end: CGPoint(x: plate.minX, y: plate.maxY), options: []) }
            context.restoreGState()
        }, rect: plate.insetBy(dx: s * (full ? -0.07 : -0.06), dy: s * (full ? -0.07 : -0.06)), shadow: false, look: Look(color: style == .tinted ? "#E9ECF5" : look.color))
    }
}

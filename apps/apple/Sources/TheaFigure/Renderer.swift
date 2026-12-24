import CoreGraphics
import Foundation
import Metal

/// Ray-traces Thea as two glass-like orbs. Falls back to `Figure.draw` where there is no GPU.
public final class FigureRenderer: @unchecked Sendable {
    public static let shared = FigureRenderer()
    public let device: MTLDevice
    private let queue: MTLCommandQueue, pipeline: MTLComputePipelineState
    private let lock = NSLock()
    private var texture: MTLTexture?, surroundings: MTLTexture?

    private struct Scene { var head, face, body, look, eye, right, up, ahead, light, lightColor, ambient, floor, tint0, tint1, tint2, size: SIMD4<Float>; var middle: SIMD2<Float>; var samples: Int32; var pad: Int32 = 0 }

    /// The shared one serves the app's windows; the camera uses its own so they never wait for each other.
    public init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        do {
            let library = try device.makeLibrary(source: Self.source, options: nil)
            guard let function = library.makeFunction(name: "thea") else { return nil }
            pipeline = try device.makeComputePipelineState(function: function)
        } catch { NSLog("Thea's 3D look is unavailable: %@", error.localizedDescription); return nil }
        self.device = device; self.queue = queue
    }

    /// Transparent, premultiplied. `samples` is per axis, per pixel.
    public func image(_ p: Pose, width: Int, height: Int, samples: Int = 3, shadow: Bool = true, room: (camera: RoomCamera, light: RoomLight)? = nil, look: Look = Figure.look) -> CGImage? {
        lock.lock(); defer { lock.unlock() }
        guard let texture = render(p, width: width, height: height, samples: samples, shadow: shadow, room: room, look: look) else { return nil }
        var pixels = Data(count: width * height * 4)
        pixels.withUnsafeMutableBytes { texture.getBytes($0.baseAddress!, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0) }
        guard let provider = CGDataProvider(data: pixels as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
    /// The finished picture on the GPU, top row first. Valid until this renderer draws again.
    public func render(_ p: Pose, width: Int, height: Int, samples: Int = 3, shadow: Bool = true, room: (camera: RoomCamera, light: RoomLight)? = nil, look: Look = Figure.look) -> MTLTexture? {
        if texture?.width != width || texture?.height != height {
            let wanted = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
            wanted.usage = [.shaderWrite, .shaderRead]; wanted.storageMode = .shared; texture = device.makeTexture(descriptor: wanted)
        }
        guard let texture, let commands = queue.makeCommandBuffer(), let encoder = commands.makeComputeCommandEncoder() else { return nil }
        func f(_ value: Double) -> Float { Float(value) }
        var scene = Scene(head: [f(p.headX), f(-p.headY), f(p.tilt * .pi / 180), f(p.color)], face: [f(p.eyes), f(p.smile), f(p.mouth), f(p.glow)], body: [f(p.wide), f(p.tall), shadow ? 1 : 0, f(p.time.truncatingRemainder(dividingBy: 3600))], look: [f(p.lookX), f(-p.lookY), f(p.lift), f(p.sway)], eye: [0, 128, 640, 0], right: [0, 0, 0, 0], up: [0, 0, 0, 0], ahead: [0, -17, -640, 0], light: [0, 1, 0, 0], lightColor: [1, 1, 1, 0], ambient: [1, 1, 1, 0], floor: [0, 0, 0, 0], tint0: .zero, tint1: .zero, tint2: .zero, size: [f(look.body), f(look.skull), 0, 0], middle: [Float(width) / 2, Float(height) / 2], samples: Int32(samples))
        let tint = look.tint; scene.tint0 = [f(tint[0].x), f(tint[0].y), f(tint[0].z), 0]; scene.tint1 = [f(tint[1].x), f(tint[1].y), f(tint[1].z), 0]; scene.tint2 = [f(tint[2].x), f(tint[2].y), f(tint[2].z), 0]
        let scale = Float(max(240 / Double(width), 270 / Double(height))); scene.right.x = scale; scene.up.y = scale
        if surroundings == nil { let small = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: RoomLight.width, height: RoomLight.height, mipmapped: false); small.storageMode = .shared; surroundings = device.makeTexture(descriptor: small) }
        if let room {
            func four(_ v: SIMD3<Double>, _ w: Double = 0) -> SIMD4<Float> { [f(v.x), f(v.y), f(v.z), f(w)] }
            scene.eye = four(room.camera.eye); scene.right = four(room.camera.right); scene.up = four(room.camera.up); scene.ahead = four(room.camera.ahead, 1)
            scene.light = four(room.camera.toFigure(room.light.toward), room.light.shadow / 0.7); scene.lightColor = four(room.light.color); scene.ambient = four(room.light.ambient); scene.floor = four(room.light.floor)
            scene.middle = [f(room.camera.center.x - room.camera.crop.minX), f(room.camera.center.y - room.camera.crop.minY)]
            room.light.pixels.withUnsafeBytes { surroundings?.replace(region: MTLRegionMake2D(0, 0, RoomLight.width, RoomLight.height), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: RoomLight.width * 4) }
        }
        encoder.setComputePipelineState(pipeline); encoder.setTexture(texture, index: 0); encoder.setTexture(surroundings, index: 1); encoder.setBytes(&scene, length: MemoryLayout<Scene>.stride, index: 0)
        let group = MTLSize(width: pipeline.threadExecutionWidth, height: pipeline.maxTotalThreadsPerThreadgroup / pipeline.threadExecutionWidth, depth: 1)
        encoder.dispatchThreads(MTLSize(width: width, height: height, depth: 1), threadsPerThreadgroup: group)
        encoder.endEncoding(); commands.commit(); commands.waitUntilCompleted()
        guard commands.status == .completed else { return nil }
        return texture
    }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Scene { float4 head, face, body, look, eye, right, up, ahead, light, lightColor, ambient, floor, tint0, tint1, tint2, size; float2 middle; int samples; int pad; };
    struct Ball { float3 center, radius; };
    /// Carries light that is hers from the violet it was designed in to her chosen colour. White stays white.
    static float3 hers(float3 c, constant Scene &s) { return max(float3(0), s.tint0.rgb * c.r + s.tint1.rgb * c.g + s.tint2.rgb * c.b); }

    static float hash(float3 p) { p = fract(p * 0.3183099 + 0.1); p *= 17.0; return fract(p.x * p.y * p.z * (p.x + p.y + p.z)); }
    static float noise(float3 x) {
        float3 i = floor(x), f = fract(x); f = f * f * (3 - 2 * f);
        return mix(mix(mix(hash(i), hash(i + float3(1,0,0)), f.x), mix(hash(i + float3(0,1,0)), hash(i + float3(1,1,0)), f.x), f.y),
                   mix(mix(hash(i + float3(0,0,1)), hash(i + float3(1,0,1)), f.x), mix(hash(i + float3(0,1,1)), hash(i + float3(1,1,1)), f.x), f.y), f.z);
    }
    static float cloud(float3 p) { return noise(p) * 0.55 + noise(p * 2.1 + 4.7) * 0.3 + noise(p * 4.3 + 1.3) * 0.15; }

    static float trace(float3 o, float3 d, Ball b) {
        float3 oo = (o - b.center) / b.radius, dd = d / b.radius; float a = dot(dd, dd), h = dot(oo, dd), c = dot(oo, oo) - 1, k = h * h - a * c;
        if (k < 0) return -1; float t = (-h - sqrt(k)) / a; return t > 0.01 ? t : -1;
    }
    static float3 normalOf(float3 p, Ball b) { return normalize((p - b.center) / (b.radius * b.radius)); }
    /// How much of the sky around a point another ball hides.
    static float shade(float3 p, float3 n, Ball b) { float3 to = b.center - p; float far = length(to), r = b.radius.x / far; return 1 - 0.85 * saturate(dot(n, to / far) * 0.9 + 0.25) * r * r; }

    static float panel(float3 d, float3 toward, float2 half_, float soft) {
        float3 w = normalize(toward), u = normalize(cross(float3(0,1,0), w)), v = cross(w, u); float z = dot(d, w); if (z <= 0) return 0;
        float2 q = abs(float2(dot(d, u), dot(d, v)) / z) - half_; return (1 - smoothstep(0, soft, q.x)) * (1 - smoothstep(0, soft, q.y));
    }
    /// A small photo studio: a large window-like softbox, a tall strip light and a dim violet room.
    static float3 studio(float3 d) {
        float3 c = mix(float3(0.012,0.007,0.035), float3(0.16,0.13,0.36), smoothstep(-0.5, 1.0, d.y));
        c += float3(1.0,0.97,1.0) * 13.0 * panel(d, float3(-0.58,1.18,0.62), float2(0.33,0.20), 0.16);
        c += float3(0.72,0.66,1.0) * 3.0 * panel(d, float3(0.98,0.10,0.02), float2(0.07,0.62), 0.26);
        c += float3(0.95,0.55,0.85) * 0.9 * panel(d, float3(-0.8,-0.55,0.15), float2(0.5,0.22), 0.4);
        return c;
    }
    /// The real room around her, as far as one webcam picture can tell.
    static float3 surround(float3 d, constant Scene &s, texture2d<float> room) {
        if (s.ahead.w < 0.5) return hers(studio(d), s);
        constexpr sampler smooth(filter::linear, address::clamp_to_edge);
        float3 c = pow(room.sample(smooth, float2(0.5 + 0.46 * d.x, 0.5 - 0.46 * d.y)).rgb, 2.2);
        // A webcam clips bright windows; give them their strength back.
        c += c * 4.0 * smoothstep(0.70, 0.97, dot(c, float3(0.21,0.72,0.07)));
        c = mix(c * 0.8, s.floor.rgb * 0.55, smoothstep(0.05, -0.55, d.y));
        return c + s.lightColor.rgb * 7.0 * panel(d, s.light.xyz, float2(0.20,0.34), 0.16);
    }
    /// How much of a soft light a ball hides from a point.
    static float blocked(float3 p, float3 l, Ball b, float soft) {
        float3 to = b.center - p; float along = dot(to, l); if (along < 0) return 0; float miss = length(to - l * along) / b.radius.x;
        return 1 - smoothstep(1 - soft, 1 + soft * (0.5 + along / 120), miss);
    }
    static float3 tone(float3 c) { return saturate((c * (2.51 * c + 0.03)) / (c * (2.43 * c + 0.59) + 0.14)); }

    /// Light travelling through the glass and the slow violet cloud inside it.
    static float3 inside(float3 p, float3 d, float3 n, Ball b, float time, float glow, float amount) {
        float3 local = (p - b.center) / b.radius, way = normalize(refract(d, n, 1 / 1.33) / b.radius), sum = 0; float clear = 1;
        float3 at = local; float step = 1.7 * abs(dot(way, normalize(local))) / 7;
        for (int i = 0; i < 7; i++) {
            at += way * step; float reach = 1 - dot(at, at); if (reach <= 0) break;
            float3 q = at * 1.9 + float3(sin(time * 0.4), -time * 0.24, time * 0.19); q.xy += 0.55 * float2(cloud(q.yzx + 3.1), cloud(q.zxy)) ;
            float density = smoothstep(0.36, 0.78, cloud(q)) * smoothstep(0, 0.45, reach) * amount;
            float3 tint = mix(float3(0.42,0.30,1.0), float3(0.92,0.56,1.0), smoothstep(-0.7, 0.8, at.y + 0.4 * at.x)); tint = mix(tint, float3(0.62,0.80,1.0), 0.45 * smoothstep(0.55, 0.95, cloud(q * 1.7 + 9)));
            sum += clear * density * tint * tint * (0.060 + 0.13 * glow); clear *= 1 - 0.22 * density;
            sum += clear * exp(-dot(at, at) * 5) * float3(0.62,0.36,1.0) * glow * 0.085;
        }
        return sum;
    }
    static float3 glass(float3 p, float3 d, float3 n, Ball me, Ball other, float time, float glow, float amount, constant Scene &s, texture2d<float> room) {
        const bool real = s.ahead.w > 0.5; float own = 1; float3 v = -d, key = real ? s.light.xyz : normalize(float3(-0.55,0.85,0.55)); float facing = saturate(dot(n, v)), edge = pow(1 - facing, 5.0), open = shade(p, n, other);
        float wrap = saturate((dot(n, key) + 0.32) / 1.32);
        float3 base = mix(float3(0.006,0.003,0.036), float3(0.170,0.112,0.640), pow(wrap, 1.7)) * (0.35 + 0.65 * open);
        // Light entering at the lit side gathers on the far side, as in real glass.
        base += float3(0.25,0.085,0.70) * pow(saturate(dot(n, normalize(float3(0.45,-0.75,0.35)))), 2.2) * 0.30;
        if (real) {
            // Take on the room's brightness and colour, and the floor's light from below.
            float level = clamp(dot(s.ambient.rgb, float3(0.21,0.72,0.07)) / 0.42, 0.35, 1.05); float3 tintOf = s.lightColor.rgb / max(0.05, dot(s.lightColor.rgb, float3(0.333)));
            base *= level * mix(float3(1), tintOf, 0.6) * mix(0.42, 1.12, wrap); base += float3(0.30,0.22,0.62) * s.floor.rgb * saturate(0.2 - 0.8 * n.y) * 0.34 + float3(0.03,0.02,0.10) * s.ambient.rgb;
            // The cloud inside is lit by the room as well, so it fades on her dark side and in a dim room.
            own = mix(0.30, 1.0, saturate((level - 0.35) / 0.7)) * mix(0.45, 1.0, wrap);
        }
        base = hers(base + inside(p, d, n, me, time, glow, amount) * own, s);
        if (real) {
            // Glass shows a little of what is behind it, upside down and coloured by her. Averaged, because thick glass blurs it.
            float3 behind = 0; for (int i = -1; i <= 1; i++) for (int j = -1; j <= 1; j++) behind += min(surround(normalize(float3(-n.x * 0.75 + i * 0.28, -n.y * 0.55 + 0.2 + j * 0.25, 0.7)), s, room), float3(0.7)) / 9;
            base += (hers(float3(0.17,0.10,0.52), s) * dot(behind, float3(0.33)) + behind * 0.030) * (1 - edge) * 0.55;
            // The room's light reaches her from one side, so the other falls into shadow. In an evenly lit room it hardly does.
            float side = saturate(length(s.light.xz) * 1.25); base *= mix(1.0, mix(0.13, 1.0, smoothstep(-0.55, 0.86, dot(n, key))), side) * mix(0.78, 1.0, saturate((dot(s.ambient.rgb, float3(0.21,0.72,0.07)) - 0.2) / 0.3));
        }
        float3 r = reflect(d, n), seen = surround(r, s, room); float t = trace(p + n * 0.3, r, other);
        if (t > 0) { float3 q = p + n * 0.3 + r * t, m = normalOf(q, other); seen = hers(mix(float3(0.02,0.01,0.09), float3(0.30,0.19,0.78), saturate(dot(m, key) * 0.6 + 0.4)) + float3(0.35,0.18,0.8) * glow * 0.3, s) + surround(reflect(r, m), s, room) * 0.06; }
        float mirror = (real ? 0.075 : 0.045) + 0.80 * edge; float3 c = base * (1 - mirror * 0.7) + seen * mirror * (0.55 + 0.45 * open);
        // A thin film of colour toward the rim.
        float rim = pow(1 - facing, 2.6); c += (0.5 + 0.5 * cos(6.283 * (float3(0.62,0.78,0.95) + facing * 0.9))) * rim * 0.07 * own;
        c += hers(float3(0.34,0.22,1.0) * rim * (0.30 + 0.6 * glow) * saturate(0.6 + n.y * 0.5) * own, s);
        return c;
    }

    kernel void thea(texture2d<float, access::write> out [[texture(0)]], texture2d<float> room [[texture(1)]], constant Scene &s [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
        const float color = s.head.w, eyes = s.face.x, smile = s.face.y, mouth = s.face.z, glow = s.face.w, time = s.body.w, B = s.size.x, H = s.size.y;
        Ball body = { float3(s.look.w, (s.ahead.w > 0.5 ? 0.5 + s.look.z * 0.45 : 8 + s.look.z) + B * s.body.y, 0), float3(B * s.body.x, B * s.body.y, B * s.body.x) };
        Ball head = { float3(s.look.w + s.head.x, body.center.y + B * s.body.y + H + 4 + s.head.y, 4), float3(H) };
        // The head turns to look, then tilts.
        const float yaw = s.look.x * 0.075, pitch = s.look.y * 0.06 - 0.03 + (s.ahead.w > 0.5 ? 0.85 * atan2(s.eye.y - 150, length(s.eye.xz)) : 0), roll = s.head.z;
        const float3x3 turn = float3x3(float3(cos(roll),-sin(roll),0), float3(sin(roll),cos(roll),0), float3(0,0,1)) * float3x3(float3(cos(yaw),0,-sin(yaw)), float3(0,1,0), float3(sin(yaw),0,cos(yaw))) * float3x3(float3(1,0,0), float3(0,cos(pitch),-sin(pitch)), float3(0,sin(pitch),cos(pitch)));
        const float3 eye = s.eye.xyz;
        float4 total = 0;
        for (int sy = 0; sy < s.samples; sy++) for (int sx = 0; sx < s.samples; sx++) {
            float2 px = float2(id) + (float2(sx, sy) + 0.5) / s.samples - s.middle;
            float3 d = normalize(s.ahead.xyz + s.right.xyz * px.x - s.up.xyz * px.y); float2 at = (eye + d * (-eye.z / d.z)).xy; float tb = trace(eye, d, body), th = trace(eye, d, head); float3 c = 0; float a = 1;
            if (th > 0 && (tb < 0 || th < tb)) {
                float3 p = eye + d * th, n = normalOf(p, head); c = glass(p, d, n, head, body, time + 40, glow * 0.8, 0.55, s, room);
                float3 f = transpose(turn) * n; float2 q = f.xy * 33; float lit = 0, halo = 0;
                if (f.z > 0) {
                    for (int side = -1; side <= 1; side += 2) {
                        float2 e = q - float2(side * 10.5, 1.5); float dist;
                        if (smile > 0.5) { float2 w = float2(abs(e.x), e.y + 3.6); const float2 end = float2(6.0, 0.9); dist = (w.y > w.x * 0.15 ? abs(length(w) - 6.07) : length(w - end)) - 1.75; }
                        else { float tall = max(1.7, 8.6 * eyes), wide = mix(6.0, 4.9, saturate(eyes)); float2 k = e / float2(wide, tall); float m = length(k); dist = (m - 1) * m / max(0.001, length(k / float2(wide, tall))); }
                        lit = max(lit, 1 - smoothstep(-0.45, 0.45, dist)); halo += exp(-max(dist, 0.0) * 0.42);
                    }
                    if (mouth > 0.04) { float2 k = (q - float2(0, -14.5)) / float2(2.4 + mouth * 4.2, 1.2 + mouth * 5.2); float m = length(k), dist = (m - 1) * m / max(0.001, length(k / float2(2.4 + mouth * 4.2, 1.2 + mouth * 5.2))), show = smoothstep(0.04, 0.12, mouth); lit = max(lit, (1 - smoothstep(-0.45, 0.45, dist)) * show); halo += exp(-max(dist, 0.0) * 0.42) * show; }
                }
                // Lights set just under the glass: a soft halo, a bright face, and the studio still reflecting over them.
                float awake = 0.45 + 0.55 * color; c += hers(float3(0.42,0.27,1.0) * halo * 0.20 * awake, s);
                c = mix(c, float3(2.6,2.5,3.0) * awake, lit) + lit * surround(reflect(d, n), s, room) * 0.03;
            } else if (tb > 0) {
                float3 p = eye + d * tb, n = normalOf(p, body); c = glass(p, d, n, body, head, time, glow, 1.0, s, room);
                c += hers(float3(0.34,0.2,0.9) * 0.10 * (0.4 + glow) * pow(saturate(1 - length(p - head.center) / (H + 62)), 2.0), s);
            } else if (s.ahead.w > 0.5) {
                // Real floor: contact darkness, a shadow cast away from the window, and her own light.
                float dark = 0; float3 light = 0;
                if (d.y < 0) {
                    float3 g = eye + d * (-eye.y / d.y); float3 toBody = body.center - g, toHead = head.center - g; float nb = length(toBody), nh = length(toHead);
                    float hidden = saturate(body.radius.x * body.radius.x * body.center.y / (nb * nb * nb) * 1.75) + saturate(head.radius.x * head.radius.x * head.center.y / (nh * nh * nh) * 0.8);
                    float cast = max(blocked(g, s.light.xyz, body, 0.55), blocked(g, s.light.xyz, head, 0.75) * 0.8), fade = exp(-length(g.xz) / 190);
                    float directed = saturate(length(s.light.xz) * 1.3); dark = 1 - (1 - saturate(hidden) * min(0.95, 0.86 * s.light.w)) * (1 - s.light.w * cast * fade * (0.20 + 0.46 * directed));
                    light = float3(0.50,0.36,1.0) * glow * 1.1 * body.radius.x * body.radius.x * body.center.y / (nb * nb * nb);
                }
                float3 near = eye + d * dot(body.center - eye, d); light += float3(0.50,0.38,1.0) * glow * 0.16 * pow(saturate(1 - length(near - body.center) / (B + 53)), 2.0); light = hers(light, s);
                float3 l = saturate(light * 0.55); a = saturate(dark + max3(l.x, l.y, l.z) * 0.6 * (1 - dark)); total += float4(min(l, a), a); continue;
            } else {
                // Around her: a soft aura, a contact shadow and coloured light on the ground.
                float high = saturate(s.look.z / 34); float2 g = (at - float2(s.look.w, 2.5)) / (float2(50, 6.5) * (B / 52) * mix(1.0, 0.72, high)); float dark = s.body.z * mix(0.66, 0.34, high) * exp(-dot(g, g) * 1.5), spill = s.body.z * exp(-dot(g, g) * 0.8) * (0.14 + 0.5 * glow);
                float aura = pow(saturate(1 - length((at - body.center.xy) / (float2(118, 100) * (B / 52)))), 2.2) * (0.18 + 0.85 * glow) + pow(saturate(1 - length((at - head.center.xy) / (2 * H))), 2.0) * (0.10 + 0.4 * glow);
                float light = saturate(aura * 0.75 + spill * 0.5); float3 own = min(float3(1), pow(hers(pow(float3(0.60,0.47,1.0), 2.2), s), 1 / 2.2));
                a = saturate(dark + light * (1 - dark)); total += float4(own * light, a); continue;
            }
            c = tone(c * 1.08); total += float4(pow(c, 1 / 2.2), 1);
        }
        total /= s.samples * s.samples;
        // Asleep, she fades toward grey.
        float grey = dot(total.rgb, float3(0.3,0.59,0.11)); total.rgb = mix(float3(grey) * 0.82, total.rgb, color);
        total.rgb += (hash(float3(float2(id), 1.7 + s.ahead.w * fract(time) * 50)) - 0.5) * mix(1.0, 5.0, s.ahead.w) / 255 * total.a;
        out.write(float4(clamp(total.rgb, 0, total.a), total.a), id);
    }
    """
}

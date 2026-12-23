import CoreGraphics
import Foundation
import Metal
import simd

/// Something solid fixed to a wall: a printed sign, or a screen. Ray-traced, so its thickness, edges and shadow are
/// right from any angle, then given the webcam's own contrast so it does not look cleaner than the room.
public struct WallObject {
    public enum Kind: Int32 { case sign, screen, whiteboard }
    public var kind: Kind
    /// Camera space, one unit ahead at the middle: x right, y down, z away. `along` and `up` are unit vectors on the wall.
    public var middle, along, up: SIMD3<Double>
    public var size: SIMD2<Double>
    /// Toward the light, measured from the wall: right, up, out into the room.
    public var light: SIMD3<Double>
    /// What white looks like at its left and right ends, 0...1 as shown on screen.
    public var left, right: SIMD3<Double>
    public var shadow = 0.7
    /// The darkest the camera shows anything here.
    public var black = 0.0
    public init(kind: Kind, middle: SIMD3<Double>, along: SIMD3<Double>, up: SIMD3<Double>, size: SIMD2<Double>, light: SIMD3<Double>, left: SIMD3<Double>, right: SIMD3<Double>) { self.kind = kind; self.middle = middle; self.along = along; self.up = up; self.size = size; self.light = light; self.left = left; self.right = right }
    var thickness: Double { size.x * (kind == .sign ? 0.017 : kind == .screen ? 0.05 : 0.02) }
}

public final class WallRenderer {
    private let device: MTLDevice, queue: MTLCommandQueue, pipeline: MTLComputePipelineState
    private var art: (image: CGImage, texture: MTLTexture)?
    private struct Item { var middle, along, up, normal, light, left, right, view: SIMD4<Float>; var origin: SIMD2<Float>; var kind: Int32; var pad: Int32 = 0 }
    public init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        do { guard let f = try device.makeLibrary(source: Self.source, options: nil).makeFunction(name: "wall") else { return nil }; pipeline = try device.makeComputePipelineState(function: f) } catch { NSLog("Wall drawing is unavailable: %@", error.localizedDescription); return nil }
        self.device = device; self.queue = queue
    }
    private func texture(_ image: CGImage) -> MTLTexture? {
        if let art, art.image === image { return art.texture }
        let w = image.width, h = image.height, wanted = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: w, height: h, mipmapped: true); wanted.usage = .shaderRead; wanted.storageMode = .shared
        guard let made = device.makeTexture(descriptor: wanted), let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h)); made.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: context.data!, bytesPerRow: w * 4)
        if let commands = queue.makeCommandBuffer(), let blit = commands.makeBlitCommandEncoder() { blit.generateMipmaps(for: made); blit.endEncoding(); commands.commit(); commands.waitUntilCompleted() }
        art = (image, made); return made
    }
    /// The object with its shadow, premultiplied, covering `area` of a picture of `size` (both from the top left).
    public func image(_ o: WallObject, art image: CGImage, area: CGRect, size: CGSize, focal: Double) -> CGImage? {
        let w = Int(area.width), h = Int(area.height); guard w > 1, h > 1, let art = texture(image) else { return nil }
        let wanted = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false); wanted.usage = [.shaderWrite]; wanted.storageMode = .shared
        guard let out = device.makeTexture(descriptor: wanted), let commands = queue.makeCommandBuffer(), let encoder = commands.makeComputeCommandEncoder() else { return nil }
        func four(_ v: SIMD3<Double>, _ w: Double = 0) -> SIMD4<Float> { [Float(v.x), Float(v.y), Float(v.z), Float(w)] }
        func linear(_ c: SIMD3<Double>) -> SIMD3<Double> { SIMD3(pow(max(0, c.x), 2.2), pow(max(0, c.y), 2.2), pow(max(0, c.z), 2.2)) }
        var item = Item(middle: four(o.middle, o.size.x / 2), along: four(o.along, o.size.y / 2), up: four(o.up, o.thickness), normal: four(simd_cross(o.along, o.up), o.size.x * (o.kind == .sign ? 0.022 : 0.012)), light: four(simd_normalize(SIMD3(o.light.x, o.light.y, max(0.32, o.light.z))), o.shadow), left: four(linear(o.left)), right: four(linear(o.right)), view: [Float(focal), Float(size.width / 2), Float(size.height / 2), Float(pow(max(0, o.black), 2.2))], origin: [Float(area.minX), Float(area.minY)], kind: o.kind.rawValue)
        encoder.setComputePipelineState(pipeline); encoder.setTexture(art, index: 0); encoder.setTexture(out, index: 1); encoder.setBytes(&item, length: MemoryLayout<Item>.stride, index: 0)
        encoder.dispatchThreads(MTLSize(width: w, height: h, depth: 1), threadsPerThreadgroup: MTLSize(width: pipeline.threadExecutionWidth, height: pipeline.maxTotalThreadsPerThreadgroup / pipeline.threadExecutionWidth, depth: 1)); encoder.endEncoding(); commands.commit(); commands.waitUntilCompleted()
        guard commands.status == .completed else { return nil }
        var pixels = Data(count: w * h * 4); pixels.withUnsafeMutableBytes { out.getBytes($0.baseAddress!, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0) }
        guard let provider = CGDataProvider(data: pixels as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Item { float4 middle, along, up, normal, light, left, right, view; float2 origin; int kind; int pad; };
    static float hash(float2 p) { float3 q = fract(float3(p.xyx) * 0.1031); q += dot(q, q.yzx + 33.33); return fract((q.x + q.y) * q.z); }
    static float noise(float2 x) { float2 i = floor(x), f = fract(x); f = f * f * (3 - 2 * f); return mix(mix(hash(i), hash(i + float2(1,0)), f.x), mix(hash(i + float2(0,1)), hash(i + float2(1,1)), f.x), f.y); }
    /// Distance to a rectangle with rounded corners: negative inside.
    static float edge(float2 p, float2 half_, float r) { float2 q = abs(p) - half_ + r; return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r; }
    static float2 outward(float2 p, float2 half_, float r) { float e = half_.x * 0.002; return normalize(float2(edge(p + float2(e,0), half_, r) - edge(p - float2(e,0), half_, r), edge(p + float2(0,e), half_, r) - edge(p - float2(0,e), half_, r)) + 1e-9); }

    kernel void wall(texture2d<float> art [[texture(0)]], texture2d<float, access::write> out [[texture(1)]], constant Item &s [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
        constexpr sampler smooth(filter::linear, mip_filter::linear, max_anisotropy(8), address::clamp_to_edge);
        const float2 half_ = float2(s.middle.w, s.along.w); const float T = s.up.w, R = s.normal.w, W = half_.x * 2; const float3 L = s.light.xyz, a = s.along.xyz, u = s.up.xyz, n = s.normal.xyz, m = s.middle.xyz;
        const float3 o = float3(dot(-m, a), dot(-m, u), dot(-m, n)); float4 total = 0; const int count = 3;
        for (int sy = 0; sy < count; sy++) for (int sx = 0; sx < count; sx++) {
            float2 px = float2(id) + s.origin + (float2(sx, sy) + 0.5) / count; float3 v = float3((px - s.view.yz) / s.view.x, 1), d = normalize(float3(dot(v, a), dot(v, u), dot(v, n))); if (d.z > -0.02) continue;
            float3 p = o + d * ((T - o.z) / d.z), nrm = float3(0,0,1); bool front = edge(p.xy, half_, R) < 0, side = false;
            if (!front) for (int i = 1; i <= 10; i++) { float3 q = o + d * ((T * (1 - i / 10.0) - o.z) / d.z); if (edge(q.xy, half_, R) < 0) { side = true; p = q; nrm = float3(outward(q.xy, half_, R), 0); break; } }
            float3 white = mix(s.left.rgb, s.right.rgb, saturate(p.x / W + 0.5));
            if (!front && !side) {
                // The wall: a large soft light leaves a soft-edged shadow, and the gap behind is dark at the very edge.
                float2 g = (o + d * (-o.z / d.z)).xy; float hidden = 0;
                for (int i = 0; i < 16; i++) { float turn = i * 2.39996, far = sqrt((i + 0.5) / 16) * 0.62; float3 l = normalize(L + float3(cos(turn), sin(turn), 0) * far); float hit = 0; for (int k = 1; k <= 3; k++) { float2 q = g + l.xy / max(0.25, l.z) * T * k / 3.0; hit = max(hit, 1 - smoothstep(-W * 0.002, W * 0.002, edge(q, half_, R))); } hidden += hit / 16; }
                float away = max(0.0, edge(g, half_, R)), contact = exp(-away / (T * 0.55)) * 0.42 + exp(-away / (T * 2.6)) * 0.16;
                float dark = (1 - (1 - hidden * 0.5) * (1 - contact)) * s.light.w * 1.25; total += float4(0, 0, 0, saturate(dark)); continue;
            }
            float3 c; const float2 uv = float2(p.x / W + 0.5, 0.5 - p.y / (half_.y * 2)); const float inside = front ? -edge(p.xy, half_, R) : 0;
            // Edges are slightly rounded, so they catch or lose the light.
            const float bevel = W * (s.kind == 0 ? 0.0065 : 0.006); if (front && inside < bevel) { float k = 1 - inside / bevel; nrm = normalize(float3(outward(p.xy, half_, R) * k * 1.1, 1)); }
            float lit = (0.30 + 0.70 * saturate(dot(nrm, L)) / L.z * 0.92) ; lit = min(lit, 1.45); float3 r = reflect(d, nrm); float gloss = saturate(dot(r, L)), facing = saturate(-dot(d, nrm)), rim = pow(1 - facing, 5.0);
            if (s.kind == 0) {
                float3 print = side ? float3(0.62) : art.sample(smooth, uv).rgb; print = print * 0.92 + 0.028;
                // Coated metal is never quite even: faint cloudiness, and fine grain in the paint.
                float cloud = (noise(p.xy / W * 7 + 3) - 0.5) * 0.07 + (noise(p.xy / W * 260) - 0.5) * 0.035; print *= 1 + cloud;
                c = print * white * lit * (1 + 0.10 * p.y / half_.y * L.y); c += white * (pow(gloss, 9.0) * 0.055 + pow(gloss, 60.0) * 0.10 + rim * 0.25 + 0.012);
                if (front) for (int i = 0; i < 4; i++) {
                    float2 at = (half_ - W * 0.034) * float2(i % 2 ? 1 : -1, i / 2 ? 1 : -1), q = p.xy - at; float rr = W * 0.0105, far = length(q);
                    if (far < rr * 1.7) c *= mix(1.0, 0.62 + 0.38 * smoothstep(rr * 0.9, rr * 1.7, length(q + L.xy * rr * 0.35)), s.light.w);
                    if (far < rr) { float2 k = q / rr; float3 dome = normalize(float3(k * 0.75, 1)); float turn = i * 1.9 + 0.6; float2 cut = float2(cos(turn), sin(turn)); float slot = min(abs(dot(k, cut)), abs(dot(k, float2(-cut.y, cut.x)))); float shine = saturate(dot(dome, L)); c = white * (0.16 + 0.42 * shine + 0.55 * pow(saturate(dot(reflect(d, dome), L)), 14.0)); if (slot < 0.17 && length(k) < 0.62) c *= 0.28; }
                }
            } else if (s.kind == 2) {
                // White enamel in an aluminium frame, with the strokes on its surface.
                const float border = W * 0.017; float2 room = half_ - border, at = p.xy / room;
                if (front && all(abs(at) < 1)) {
                    float3 ink = art.sample(smooth, float2(at.x * 0.5 + 0.5, 0.5 - at.y * 0.5)).rgb; float used = dot(1 - ink, float3(0.333));
                    float ghost = (noise(p.xy / W * float2(9, 5) + 11) - 0.5) * 0.045 + (noise(p.xy / W * float2(40, 14)) - 0.5) * 0.018;
                    c = (ink * 1.06 + 0.022) * white * lit * (1 + 0.08 * p.y / half_.y * L.y) * (1 + ghost * (1 - used)); c += white * (pow(gloss, 14.0) * 0.045 + pow(gloss, 120.0) * 0.22 + rim * 0.30 + 0.010);
                    // The frame stands proud, so it shades the edge nearest the light.
                    float2 rimAt = p.xy - L.xy / L.z * W * 0.006; float in_ = max(abs(rimAt.x) - room.x, abs(rimAt.y) - room.y); c *= 1 - 0.38 * s.light.w * smoothstep(-W * 0.006, W * 0.002, in_);
                } else {
                    float across = front ? saturate(inside / border) : 0.5; float3 metal = float3(0.60,0.61,0.63) * (0.80 + 0.20 * noise(p.xy / W * float2(500, 500))); float round_ = sin(across * 3.1416);
                    c = metal * white * (side ? 0.45 + 0.5 * saturate(dot(nrm, L)) : 0.52 + 0.50 * round_ * lit) + white * (pow(gloss, 22.0) * 0.28 + rim * 0.2);
                    if (front) { float2 k = half_ - abs(p.xy); if (k.x < W * 0.030 && k.y < W * 0.030) c = float3(0.075,0.078,0.085) * white * (0.7 + 0.6 * round_) + white * pow(gloss, 18.0) * 0.08; }
                }
            } else {
                const float border = W * 0.014; float2 room = half_ - border; float2 at = p.xy / room;
                if (front && all(abs(at) < 1)) {
                    // Its own light, under glass that still mirrors the room a little.
                    float3 glow = art.sample(smooth, float2(at.x * 0.5 + 0.5, 0.5 - at.y * 0.5)).rgb; float level = clamp(dot(white, float3(0.333)) * 1.15, 0.42, 0.95);
                    c = glow * level * (0.90 + 0.10 * facing) + white * (0.010 + rim * 0.5 + pow(gloss, 5.0) * 0.018 + pow(gloss, 40.0) * 0.12);
                    c *= 1 - 0.35 * (1 - smoothstep(0.0, 0.012, min(1 - abs(at.x), (1 - abs(at.y)) * room.y / room.x)));
                } else c = white * (0.020 * lit + rim * 0.3 + pow(gloss, 24.0) * 0.10 + (side ? 0.012 : 0.0) + (front && inside < bevel ? 0.05 * saturate(dot(nrm, L)) : 0.0));
            }
            // The camera's response: nothing is truly black, and strong colour is a little muted.
            float grey = dot(c, float3(0.21,0.72,0.07)); c = mix(float3(grey), c, 0.90); c = s.view.w + c * (1 - s.view.w); total += float4(pow(saturate(c), 1 / 2.2), 1);
        }
        out.write(total / (count * count), id);
    }
    """
}

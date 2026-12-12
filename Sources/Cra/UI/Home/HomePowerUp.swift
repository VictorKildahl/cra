import AppKit
import Metal
import QuartzCore

/// Rise's first-time light, drawn on the GPU every frame for 3.75 s: a wash of the space's colours that climbs the page
/// from the bottom (drawn at a quarter of the page's size, blurred 24 pt, scaled up), and a light that runs round the
/// bar from the bottom's middle to the top's and fades. Both sit under the mark and the bar. The clock starts at the
/// light's first frame on screen and hands that moment to `play`'s `onStart`, so the mark's rise starts with it.
/// The frames are drawn on a queue of their own: waiting for a free drawable never holds up the main thread.
@MainActor
final class HomePowerUp {
    /// How long the light lasts.
    nonisolated static let seconds: Double = 3.75
    /// cra://debug?homePageLightSlow=<factor>: the light plays that many times slower, so a capture on a busy Mac can see it.
    static var debugSlowdown: Double = 1
    /// The page's wash is drawn this much smaller and blurred this far (points).
    nonisolated static let pageScale: CGFloat = 0.25
    nonisolated static let pageBlur: Float = 24
    /// The bar's light is drawn this far round the bar, at this many pixels a point.
    nonisolated static let haloInset: CGFloat = 50
    nonisolated static let haloScale: CGFloat = 2
    /// The bar's light starts this much later, and both fade from these points of their own clocks.
    nonisolated static let haloDelay: Float = 0.18
    nonisolated static let haloFade: (start: Float, length: Float) = (1, 0.2)
    nonisolated static let pageFade: (start: Float, length: Float) = (1, 2)

    private let drawer = HomeLightDrawer()
    private var link: CADisplayLink?
    private var start: CFTimeInterval?
    private var onStart: ((CFTimeInterval) -> Void)?

    var playing: Bool { link != nil }

    /// Compiles the shaders off the main thread, so the first light doesn't wait for them.
    static func prepare() { HomePowerUpRenderer.prepare() }

    /// Starts the light over `view`'s page `pageRect`, round the bar at `barRect` (both in `view`'s coordinates).
    /// `onStart` gets the moment (CACurrentMediaTime's clock) the light's first frame shows; it also runs, with a moment
    /// long past, if the light stops before then. False without Metal: nothing plays and `onStart` never runs.
    @discardableResult
    func play(in view: NSView, page pageRect: CGRect, bar barRect: CGRect, palette: [NSColor], dark: Bool,
              onStart: @escaping (CFTimeInterval) -> Void) -> Bool {
        stop()
        guard let device = MTLCreateSystemDefaultDevice(), let host = view.layer else { return false }
        let colors = palette.isEmpty ? [NSColor(srgbRed: 1, green: 0.5176, blue: 0.3098, alpha: 1)] : palette
        let rgba = colors.map(Self.rgba)
        drawer.configure(device: device, pageColors: rgba.map(Self.oklab), haloColors: [rgba[0], rgba.count > 1 ? rgba[1] : rgba[0]],
                         dark: dark)
        // Under everything the view holds: the wash, then the bar's light over it.
        host.insertSublayer(drawer.page, at: 0)
        host.insertSublayer(drawer.halo, at: 1)
        place(page: pageRect, bar: barRect)
        start = nil
        self.onStart = onStart
        let l = view.displayLink(target: self, selector: #selector(frame(_:)))
        l.add(to: .main, forMode: .common)
        link = l
        return true
    }

    /// The page or the bar moved (the window resized) while the light plays.
    func place(page pageRect: CGRect, bar barRect: CGRect) {
        drawer.place(page: pageRect, halo: barRect.insetBy(dx: -Self.haloInset, dy: -Self.haloInset))
    }

    func stop() {
        link?.invalidate()
        link = nil
        drawer.detach()
        // Whatever waits for the first frame lands where it ends.
        let waiting = onStart
        onStart = nil
        waiting?(CACurrentMediaTime() - 60)
    }

    @objc private func frame(_ link: CADisplayLink) {
        // Times are where the frame being drawn will be on screen; the first one is the light's time 0.
        let origin = start ?? link.targetTimestamp
        if start == nil {
            start = origin
            let first = onStart
            onStart = nil
            first?(origin)
        }
        let t = (link.targetTimestamp - origin) / Self.debugSlowdown
        guard t < Self.seconds else { stop(); return }
        drawer.draw(at: Float(t))
    }

    // MARK: Colour

    static func rgba(_ c: NSColor) -> SIMD4<Float> {
        let s = c.usingColorSpace(.sRGB) ?? NSColor(srgbRed: 1, green: 0.5176, blue: 0.3098, alpha: 1)
        return SIMD4(Float(s.redComponent), Float(s.greenComponent), Float(s.blueComponent), Float(s.alphaComponent))
    }

    /// sRGB to OKLab (alpha kept): the wash blends its colours in OKLab, so a two-colour space doesn't go muddy between.
    static func oklab(_ c: SIMD4<Float>) -> SIMD4<Float> {
        func linear(_ x: Float) -> Float { x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        let r = linear(c.x), g = linear(c.y), b = linear(c.z)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return SIMD4(0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                     1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                     0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s,
                     c.w)
    }
}

/// The light's two layers and the frames drawn into them, on a queue of its own. A frame asked for while the last is
/// still being drawn (waiting for a drawable, say) is skipped: the next one is drawn at its own time.
final class HomeLightDrawer: @unchecked Sendable {
    let page = CAMetalLayer()
    let halo = CAMetalLayer()

    private struct Setup {
        var pageColors: [SIMD4<Float>] = []
        var haloColors: [SIMD4<Float>] = []
        var dark = false
        /// The halo's frame in points, which its shader measures in.
        var haloSize = SIMD2<Float>(1, 1)
        var live = false
    }

    private let queue = DispatchQueue(label: "cra.home.light", qos: .userInteractive)
    private let lock = NSLock()
    private var setup = Setup()
    private var busy = false
    /// Only on `queue`.
    private var scratch: (MTLTexture, MTLTexture)?

    init() {
        for l in [page, halo] {
            l.pixelFormat = .rgba16Float
            l.isOpaque = false
            l.framebufferOnly = true
            l.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
            l.actions = ["bounds": NSNull(), "position": NSNull(), "contents": NSNull(), "hidden": NSNull()]
            l.contentsGravity = .resize
            l.magnificationFilter = .linear
        }
    }

    @MainActor func configure(device: MTLDevice, pageColors: [SIMD4<Float>], haloColors: [SIMD4<Float>], dark: Bool) {
        for l in [page, halo] {
            l.removeFromSuperlayer()
            l.device = device
        }
        lock.withLock {
            setup.pageColors = pageColors
            setup.haloColors = haloColors
            setup.dark = dark
            setup.live = true
        }
    }

    @MainActor func place(page pageRect: CGRect, halo haloRect: CGRect) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        page.frame = pageRect
        page.drawableSize = CGSize(width: max(1, ceil(pageRect.width * HomePowerUp.pageScale)),
                                   height: max(1, ceil(pageRect.height * HomePowerUp.pageScale)))
        halo.frame = haloRect
        halo.drawableSize = CGSize(width: max(1, ceil(haloRect.width * HomePowerUp.haloScale)),
                                   height: max(1, ceil(haloRect.height * HomePowerUp.haloScale)))
        CATransaction.commit()
        lock.withLock { setup.haloSize = SIMD2(Float(max(1, haloRect.width)), Float(max(1, haloRect.height))) }
    }

    @MainActor func detach() {
        lock.withLock { setup.live = false }
        page.removeFromSuperlayer()
        halo.removeFromSuperlayer()
    }

    @MainActor func draw(at time: Float) {
        let now: Setup? = lock.withLock {
            guard setup.live, !busy else { return nil }
            busy = true
            return setup
        }
        guard let now else { return }
        queue.async {
            self.render(now, at: time)
            self.lock.withLock { self.busy = false }
        }
    }

    /// On `queue`.
    private func render(_ setup: Setup, at time: Float) {
        guard let r = HomePowerUpRenderer.shared, let buffer = r.queue.makeCommandBuffer() else { return }
        if let drawable = page.nextDrawable() {
            let w = drawable.texture.width, h = drawable.texture.height
            if scratch == nil || scratch?.0.width != w || scratch?.0.height != h {
                scratch = r.scratch(width: w, height: h)
            }
            if let (a, b) = scratch {
                var p = HomePowerUpRenderer.PageParams(time: time, speed: 1, delay: 0, fadeStart: HomePowerUp.pageFade.start,
                                                       fadeLength: HomePowerUp.pageFade.length, origin: 0.5,
                                                       count: Int32(setup.pageColors.count))
                r.pass(buffer, into: a, r.pagePipeline) { e in
                    e.setFragmentBytes(&p, length: MemoryLayout.size(ofValue: p), index: 0)
                    e.setFragmentBytes(setup.pageColors, length: MemoryLayout<SIMD4<Float>>.stride * setup.pageColors.count, index: 1)
                }
                let sigma = HomePowerUp.pageBlur * Float(HomePowerUp.pageScale)
                r.blur(buffer, from: a, into: b, step: SIMD2(1 / Float(w), 0), sigma: sigma)
                r.blur(buffer, from: b, into: drawable.texture, step: SIMD2(0, 1 / Float(h)), sigma: sigma)
                buffer.present(drawable)
            }
        }
        if let drawable = halo.nextDrawable() {
            var p = HomePowerUpRenderer.HaloParams(resolution: setup.haloSize, time: time, speed: 1, delay: HomePowerUp.haloDelay,
                                                   fadeStart: HomePowerUp.haloFade.start, fadeLength: HomePowerUp.haloFade.length,
                                                   inset: Float(HomePowerUp.haloInset), cornerRadius: Float(RiseLayout.barRadius + 2),
                                                   dark: setup.dark ? 1 : 0)
            r.pass(buffer, into: drawable.texture, r.haloPipeline) { e in
                e.setFragmentBytes(&p, length: MemoryLayout.size(ofValue: p), index: 0)
                e.setFragmentBytes(setup.haloColors, length: MemoryLayout<SIMD4<Float>>.stride * 2, index: 1)
            }
            buffer.present(drawable)
        }
        buffer.commit()
    }
}

/// The light's GPU side: one device and queue, the three pipelines, made once.
final class HomePowerUpRenderer: @unchecked Sendable {
    struct PageParams {
        var time: Float, speed: Float, delay: Float, fadeStart: Float, fadeLength: Float, origin: Float
        var count: Int32
    }

    struct HaloParams {
        var resolution: SIMD2<Float>
        var time: Float, speed: Float, delay: Float, fadeStart: Float, fadeLength: Float, inset: Float, cornerRadius: Float
        var dark: Int32
    }

    let device: MTLDevice
    let queue: MTLCommandQueue
    let pagePipeline: MTLRenderPipelineState
    let haloPipeline: MTLRenderPipelineState
    let blurPipeline: MTLRenderPipelineState

    private static let lock = NSLock()
    nonisolated(unsafe) private static var made: HomePowerUpRenderer?
    nonisolated(unsafe) private static var failed = false

    /// The renderer, made now if `prepare()` hasn't finished (nil without Metal).
    static var shared: HomePowerUpRenderer? {
        lock.lock()
        defer { lock.unlock() }
        if made == nil, !failed {
            made = HomePowerUpRenderer()
            failed = made == nil
        }
        return made
    }

    static func prepare() {
        DispatchQueue.global(qos: .utility).async { _ = shared }
    }

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: Self.source, options: nil),
              let vertex = library.makeFunction(name: "homeLightVertex") else { return nil }
        func pipeline(_ name: String) -> MTLRenderPipelineState? {
            guard let fragment = library.makeFunction(name: name) else { return nil }
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = vertex
            d.fragmentFunction = fragment
            d.colorAttachments[0].pixelFormat = .rgba16Float
            return try? device.makeRenderPipelineState(descriptor: d)
        }
        guard let page = pipeline("homeLightPage"), let halo = pipeline("homeLightHalo"), let blur = pipeline("homeLightBlur") else { return nil }
        self.device = device
        self.queue = queue
        pagePipeline = page
        haloPipeline = halo
        blurPipeline = blur
    }

    func scratch(width: Int, height: Int) -> (MTLTexture, MTLTexture)? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .private
        guard let a = device.makeTexture(descriptor: d), let b = device.makeTexture(descriptor: d) else { return nil }
        return (a, b)
    }

    func pass(_ buffer: MTLCommandBuffer, into target: MTLTexture, _ pipeline: MTLRenderPipelineState,
              _ set: (MTLRenderCommandEncoder) -> Void) {
        let d = MTLRenderPassDescriptor()
        d.colorAttachments[0].texture = target
        d.colorAttachments[0].loadAction = .clear
        d.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        d.colorAttachments[0].storeAction = .store
        guard let e = buffer.makeRenderCommandEncoder(descriptor: d) else { return }
        e.setRenderPipelineState(pipeline)
        set(e)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        e.endEncoding()
    }

    func blur(_ buffer: MTLCommandBuffer, from source: MTLTexture, into target: MTLTexture, step: SIMD2<Float>, sigma: Float) {
        var step = step, sigma = sigma
        pass(buffer, into: target, blurPipeline) { e in
            e.setFragmentTexture(source, index: 0)
            e.setFragmentBytes(&step, length: MemoryLayout.size(ofValue: step), index: 0)
            e.setFragmentBytes(&sigma, length: MemoryLayout.size(ofValue: sigma), index: 1)
        }
    }

    /// The shaders. Coordinates: uv (0, 0) is the top left, y down. Output is premultiplied, sRGB-encoded.
    static let source = #"""
    #include <metal_stdlib>
    using namespace metal;

    struct LightOut { float4 position [[position]]; float2 uv; };

    vertex LightOut homeLightVertex(uint vid [[vertex_id]]) {
        const float2 corners[4] = { float2(-1, -1), float2(1, -1), float2(-1, 1), float2(1, 1) };
        LightOut o;
        o.position = float4(corners[vid], 0, 1);
        o.uv = float2((corners[vid].x + 1) * 0.5, (1 - corners[vid].y) * 0.5);
        return o;
    }

    struct PageParams { float time, speed, delay, fadeStart, fadeLength, origin; int count; };
    struct HaloParams { float2 resolution; float time, speed, delay, fadeStart, fadeLength, inset, cornerRadius; int dark; };

    static float outExpo(float t) { return t >= 1.0 ? 1.0 : 1.0 - pow(2.0, -10.0 * t); }
    static float inOutQuart(float t) { return t < 0.5 ? 8.0 * t * t * t * t : 1.0 - pow(-2.0 * t + 2.0, 4.0) * 0.5; }

    // Moves the middle of [0, 1] to 1 - o, keeping the ends.
    static float recentre(float v, float o) {
        float middle = 1.0 - o;
        return v <= 0.5 ? v * 2.0 * middle : middle + o * 2.0 * (v - 0.5);
    }

    static float3 labToLinear(float3 lab) {
        float l = lab.x + 0.3963377774 * lab.y + 0.2158037573 * lab.z;
        float m = lab.x - 0.1055613458 * lab.y - 0.0638541728 * lab.z;
        float s = lab.x - 0.0894841775 * lab.y - 1.2914855480 * lab.z;
        l = l * l * l; m = m * m * m; s = s * s * s;
        return float3( 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
                      -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
                      -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s);
    }

    static float encode(float c) {
        float a = abs(c);
        return a <= 0.0031308 ? c * 12.92 : sign(c) * (1.055 * pow(a, 1.0 / 2.4) - 0.055);
    }

    static float4 colourAt(constant float4 *colours, int last, float v) {
        float f = float(last) * v;
        int i = min(int(floor(f)), last);
        return mix(colours[i], colours[min(i + 1, last)], smoothstep(0.0, 1.0, f - float(i)));
    }

    // Soft at the sides (leaning in toward the top), the top and the bottom.
    static float edges(float2 uv) {
        const float side = 0.45, top = 0.2, bottom = 0.15, lean = 0.25;
        float k = (uv.y - 0.5) * lean;
        return smoothstep(0.0, side, uv.x + k) * (1.0 - smoothstep(1.0 - side, 1.0, uv.x - k))
             * smoothstep(0.0, top, uv.y) * (1.0 - smoothstep(1.0 - bottom, 1.0, uv.y));
    }

    // The wash at `uv` (y down) when it has come `progress` of the way: a front climbs from the bottom, the middle
    // columns a little behind the sides, the colours running along it, a fainter trail below.
    static float4 wash(float2 uv, constant float4 *colours, int count, float progress) {
        float c = uv.x;
        float lag = (c >= 0.4 && c < 0.6) ? 0.05 : ((c >= 0.2 && c < 0.8) ? 0.025 : 0.0);
        float p = clamp(progress - lag, 0.0, 1.0);
        float front = 1.0 - inOutQuart(p) * 0.95;
        float along = uv.y * 0.4;
        float bow = (1.0 - pow(abs(uv.x - 0.5) + 0.5, 5.0)) * -0.05;
        int last = count - 1;
        bool behind = along > front;
        float4 col = colourAt(colours, last, behind ? 1.0 : max(bow + along / front, 0.0));
        col.a *= p * 0.5 + 0.5;
        if (behind) {
            float4 trail = colourAt(colours, last, max(bow + along, 0.0));
            trail.a *= p * 0.5;
            float edge = max(outExpo(1.0 - p) * 0.05, 1e-5);
            col = mix(col, trail, clamp((along - front) / edge, 0.0, 1.0));
        }
        float3 lin = labToLinear(col.rgb);
        return float4(encode(lin.r), encode(lin.g), encode(lin.b), col.a * 0.1);
    }

    fragment float4 homeLightPage(LightOut in [[stage_in]], constant PageParams &k [[buffer(0)]],
                                  constant float4 *colours [[buffer(1)]]) {
        float o = mix(k.origin, 0.5, clamp(k.time * 1.5, 0.0, 1.0));
        float2 uv = float2(recentre(in.uv.x, o), clamp((in.uv.y - 0.2) * 1.25, 0.0, 1.0));
        float t = k.time * 0.75 * k.speed + 0.45 - k.delay;
        float4 col = wash(uv, colours, k.count, t);
        col.a *= edges(uv) * clamp(k.time * 10.0, 0.0, 1.0);
        if (t > k.fadeStart) col.a *= 1.0 - clamp((t - k.fadeStart) / k.fadeLength, 0.0, 1.0);
        return float4(col.rgb * col.a, col.a);
    }

    // Simplex noise in 3D, for the light's flicker.
    static float3 hash3(float3 p) {
        float3 q = fract(p * float3(0.1031, 0.11369, 0.13787));
        q += dot(q, q.yxz + 19.19);
        return -1.0 + 2.0 * fract((q.xxy + q.yzz) * q.zyx);
    }

    static float simplex(float3 p) {
        const float F = 1.0 / 3.0, G = 1.0 / 6.0;
        float3 s = floor(p + (p.x + p.y + p.z) * F);
        float3 x = p - s + (s.x + s.y + s.z) * G;
        float3 e = select(float3(0.0), float3(1.0), x - x.yzx >= 0.0);
        float3 i1 = e * (1.0 - e.zxy);
        float3 i2 = 1.0 - e.zxy * (1.0 - e);
        float3 x1 = x - i1 + G, x2 = x - i2 + 2.0 * G, x3 = x - 0.5;
        float4 w = max(0.6 - float4(dot(x, x), dot(x1, x1), dot(x2, x2), dot(x3, x3)), 0.0);
        w = w * w * w * w;
        float4 d = float4(dot(x, hash3(s)), dot(x1, hash3(s + i1)), dot(x2, hash3(s + i2)), dot(x3, hash3(s + 1.0)));
        return dot(float4(31.316), d * w);
    }

    // The bar's light: a line on its outline and a glow outside it, in a window that sweeps from the bottom's middle
    // up both sides to the top's.
    fragment float4 homeLightHalo(LightOut in [[stage_in]], constant HaloParams &k [[buffer(0)]],
                                  constant float4 *colours [[buffer(1)]]) {
        float2 res = k.resolution;
        float aspect = res.x / res.y;
        float2 p = (in.uv - 0.5) * 2.0;
        p.x *= aspect;
        float hx = 1.0 - k.inset * 2.0 / res.x, hy = 1.0 - k.inset * 2.0 / res.y;
        float2 half_ = aspect > 1.0 ? float2(hx * aspect, hy) : float2(hx, hy / aspect);
        float r = k.cornerRadius / min(res.x - k.inset * 2.0, res.y - k.inset * 2.0);
        float dist = abs(length(max(abs(p) - half_ + r, 0.0)) - r);

        float t = k.speed * 0.8 * k.time - k.delay;
        float sweep = (1.0 - pow(2.0, -10.0 * t)) * 1.25;
        float2 n = p / half_;
        float angle = atan2(n.y, n.x);
        if (angle < 0.0) angle += 6.28318548;
        float around = fmod(1.25 - fmod(angle, 6.28318548) / 6.28318548, 1.0);
        if (around > 0.5) around = 1.0 - around;
        around *= 2.0;
        float arc = smoothstep(0.0, 1.0, clamp((abs(around - sweep) - 0.22) / -0.22, 0.0, 1.0));

        bool dark = k.dark != 0;
        float line = smoothstep(0.0, 1.0, clamp((dist - 0.025) * -40.0, 0.0, 1.0)) * arc * (dark ? 0.4 : 1.0);
        float nz = simplex(float3(p * 0.5, k.time)) + 0.5;
        float reach = mix(0.1, 0.2, nz);
        float shrink = (1.0 - t) * 0.95;
        float g1 = shrink == 0.0 ? 0.0 : clamp((dist - shrink) / -shrink, 0.0, 1.0);
        float g2 = clamp((dist - reach) / -reach, 0.0, 1.0);
        float g = g1 * g2;
        float glow = g * g * (dark ? 0.1 : 0.12) * arc * (3.0 - 2.0 * g1) * (3.0 - 2.0 * g2);

        float alpha = mix(colours[0].a, colours[1].a, nz) * clamp(glow + line, 0.0, 1.0);
        if (t > k.fadeStart) alpha *= 1.0 - clamp((t - k.fadeStart) / k.fadeLength, 0.0, 1.0);
        float3 rgb = clamp(mix(colours[0].rgb, colours[1].rgb, nz) + line, 0.0, 1.0);
        return float4(rgb * alpha, alpha);
    }

    // One direction of a Gaussian blur, premultiplied in and out.
    fragment float4 homeLightBlur(LightOut in [[stage_in]], texture2d<float> source [[texture(0)]],
                                  constant float2 &step [[buffer(0)]], constant float &sigma [[buffer(1)]]) {
        constexpr sampler s(address::clamp_to_zero, filter::linear);
        if (sigma <= 0.0) return source.sample(s, in.uv);
        int radius = int(ceil(sigma * 3.0));
        float4 sum = float4(0.0);
        float total = 0.0;
        for (int i = -radius; i <= radius; i++) {
            float w = exp(-0.5 * float(i * i) / (sigma * sigma));
            sum += source.sample(s, in.uv + step * float(i)) * w;
            total += w;
        }
        return sum / max(total, 1e-6);
    }
    """#
}


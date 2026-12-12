import Metal
import simd

/// One slice as the GPU draws it (PLAN 3.4). Geometry is (start angle, end angle, inner, outer) with radii in ring units:
/// ring k spans k - 1 ... k, and 0 is the edge of the centre disc. A frame interpolates from `from` to `to` by `t`.
nonisolated struct ArcInstance {
    var from: SIMD4<Float>
    var to: SIMD4<Float>
    /// Straight sRGB, alpha 1.
    var colour: SIMD4<Float>
    /// Opacity at t = 0 and t = 1, for slices that come or go during a zoom.
    var alpha: SIMD2<Float>
    var style: UInt32
    /// Index in the current snapshot's arcs, or `ArcInstance.none` for slices on their way out.
    var index: UInt32

    static let striped: UInt32 = 1
    static let none = UInt32.max
}

nonisolated struct Uniforms {
    var viewSize: SIMD2<Float> = .zero
    var scale: Float = 2
    var t: Float = 1
    var centreRadius: Float = 0
    var ringWidth: Float = 0
    /// Half the gap between slices, in points.
    var inset: Float = 0.25
    var hovered: UInt32 = ArcInstance.none
    var selected: UInt32 = ArcInstance.none
    /// Middle angle and inner edge of the hovered slice: slices below it that span the angle are its ancestors.
    var hoverAngle: Float = 0
    var hoverInner: Float = 0
    var contrast: UInt32 = 0
    var separator: SIMD4<Float> = .zero
    var stripe: SIMD4<Float> = .zero
}

/// Device, queue and pipeline, made once on a background thread at launch (PLAN 3.3).
nonisolated final class SunburstRenderer: Sendable {
    /// Most points along each edge of a full ring. Edges are exact anyway: the fragment shader cuts the slice out.
    static let segments = 32
    static var vertexCount: Int { 2 * (segments + 1) }

    static let shared = Task.detached(priority: .userInitiated) { SunburstRenderer() }

    let device: MTLDevice
    let queue: MTLCommandQueue
    let pipeline: MTLRenderPipelineState
    static let pixelFormat = MTLPixelFormat.bgra8Unorm

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: Self.source, options: nil)
        else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "arcVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "arcFragment")
        let attachment = descriptor.colorAttachments[0]!
        attachment.pixelFormat = Self.pixelFormat
        attachment.isBlendingEnabled = true
        attachment.sourceRGBBlendFactor = .one
        attachment.sourceAlphaBlendFactor = .one
        attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
        attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
        self.device = device
        self.queue = queue
        self.pipeline = pipeline
    }

    /// Encodes one frame of `count` instances into `texture`, cleared to transparent.
    func encode(_ buffer: MTLCommandBuffer, texture: MTLTexture, instances: MTLBuffer?, count: Int, uniforms: Uniforms) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        if let instances, count > 0 {
            var u = uniforms
            encoder.setRenderPipelineState(pipeline)
            encoder.setVertexBuffer(instances, offset: 0, index: 0)
            encoder.setVertexBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: Self.vertexCount, instanceCount: count)
        }
        encoder.endEncoding()
    }

    /// Compiled at launch with `makeLibrary(source:)`: `swift build` does not compile `.metal` files.
    private static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct ArcInstance { float4 from; float4 to; float4 colour; float2 alpha; uint style; uint index; };
    struct Uniforms {
        float2 viewSize; float scale; float t; float centreRadius; float ringWidth; float inset;
        uint hovered; uint selected; float hoverAngle; float hoverInner; uint contrast;
        float4 separator; float4 stripe;
    };
    struct Varyings {
        float4 position [[position]];
        float2 local;
        float4 shape [[flat]];   // start angle, span, inner radius, outer radius (points)
        float4 colour [[flat]];
        uint style [[flat]];
        uint marks [[flat]];     // 1 hovered, 2 ancestor of hovered, 4 selected
    };

    constant int segments = \(segments);

    vertex Varyings arcVertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                              const device ArcInstance *arcs [[buffer(0)]], constant Uniforms &u [[buffer(1)]]) {
        ArcInstance a = arcs[iid];
        float4 g = mix(a.from, a.to, u.t);
        float span = max(g.y - g.x, 0.0);
        float r0 = max(0.0, u.centreRadius + g.z * u.ringWidth);
        float r1 = max(0.0, u.centreRadius + g.w * u.ringWidth);
        // The strip is a polygon around the slice: corners pushed out so the exact edge (cut in the fragment
        // shader) is always inside, plus a point for antialiasing. Narrow slices use fewer segments; the spare
        // vertices repeat the last one. Thin slivers would shade far more pixels than they cover.
        int n = clamp(int(ceil(span * segments / 6.283185307)), 1, segments);
        float step = span / n;
        float pad = 1.0 / max(r1, 1.0);
        float angle = g.x - pad + (span + 2 * pad) * float(min(int(vid / 2), n)) / n;
        float r = (vid % 2 == 0) ? max(0.0, r0 - 1.0) : (r1 / cos(min(step * 0.5 + pad, 1.0)) + 1.0);
        float2 p = float2(sin(angle), -cos(angle)) * r;
        float2 screen = u.viewSize * 0.5 + p;
        Varyings out;
        out.position = float4(screen.x / u.viewSize.x * 2 - 1, 1 - screen.y / u.viewSize.y * 2, 0, 1);
        out.local = p;
        out.shape = float4(g.x, span, r0, r1);
        float alpha = mix(a.alpha.x, a.alpha.y, u.t);
        out.colour = float4(a.colour.rgb, alpha);
        out.style = a.style;
        uint marks = 0;
        if (a.index != 0xffffffffu) {
            if (a.index == u.hovered) marks |= 1;
            if (a.index == u.selected) marks |= 4;
            if (u.hovered != 0xffffffffu && a.index != u.hovered && g.w <= u.hoverInner + 0.01
                && g.x <= u.hoverAngle && u.hoverAngle < g.y) marks |= 2;
        }
        out.marks = marks;
        return out;
    }

    fragment float4 arcFragment(Varyings in [[stage_in]], constant Uniforms &u [[buffer(0)]]) {
        const float tau = 6.283185307;
        float r = length(in.local);
        float angle = atan2(in.local.x, -in.local.y);
        float span = in.shape.y;
        // Distance inside the slice in points; negative outside.
        float d = min(r - in.shape.z, in.shape.w - r);
        if (in.shape.z <= 0.0) d = in.shape.w - r;
        if (span < tau - 1e-4) {
            float rel = fmod(angle - in.shape.x, tau);
            if (rel < 0) rel += tau;
            float dA = rel <= span ? min(rel, span - rel) : -min(rel - span, tau - rel);
            d = min(d, dA * max(r, 1.0));
        }
        float px = 1.0 / u.scale;
        float fill = clamp((d - u.inset) / px + 0.5, 0.0, 1.0);
        float3 rgb = in.colour.rgb;
        if ((in.style & 1) != 0 && fract((in.local.x + in.local.y) / 7.0) < 0.5) rgb = mix(rgb, u.stripe.rgb, u.stripe.a);
        if ((in.marks & 1) != 0) rgb = mix(rgb, float3(1.0), 0.35);
        float e = d - u.inset;
        if ((in.marks & 2) != 0 && e < 1.5) rgb = float3(1.0);
        if ((in.marks & 4) != 0) {
            if (e < 1.0) rgb = float3(0.1);
            else if (e < 3.0) rgb = float3(1.0);
        }
        float4 colour = float4(rgb, 1.0) * fill;
        if (u.contrast != 0) {
            float covered = clamp(d / px + 0.5, 0.0, 1.0);
            colour = mix(u.separator * covered, float4(rgb, 1.0), fill);
        }
        return colour * in.colour.a;
    }
    """
}

import CoreImage

/// Core Image kernels written in Metal Shading Language.
///
/// Core Image compiles this source when the app first uses it, so the project
/// needs no offline Metal compiler and no build script.
enum Kernels {
    static let source = """
    #include <CoreImage/CoreImage.h>
    using namespace metal;

    // Luminance weights for linear Display P3.
    static inline float nkLuma(float3 c) { return dot(c, float3(0.2290, 0.6917, 0.0793)); }

    static inline uint nkHash(uint x) {
        x ^= x >> 16; x *= 0x7feb352dU; x ^= x >> 15; x *= 0x846ca68bU; x ^= x >> 16;
        return x;
    }
    static inline float nkUnit(uint h) { return (float(h >> 8) + 0.5) / 16777216.0; }

    // Exposure gain. `expand` restores some highlight headroom to sources that
    // were already tone mapped (JPEG and HEIC), and leaves mid grey where it was.
    [[stitchable]] float4 nkExposure(coreimage::sample_t s, float gain, float expand) {
        float3 v = max(s.rgb, float3(0.0));
        float3 c = min(v, float3(1.0));
        v = v * (1.0 - expand * 0.18) / max(1.0 - expand * c, float3(0.05));
        return float4(v * gain, 1.0);
    }

    // Highlight roll-off. Light below the knee passes unchanged. Light above it
    // is compressed along a log curve that leaves the knee at the same slope.
    // The whole pixel is scaled by its brightest channel, so colour is kept.
    [[stitchable]] float4 nkRolloff(coreimage::sample_t s, float knee, float softness) {
        float3 v = max(s.rgb, float3(0.0));
        float m = max(v.r, max(v.g, v.b));
        float over = max(m - knee, 0.0);
        float y = min(m, knee) + softness * log(1.0 + over / softness);
        return float4(v * (y / max(m, 1e-6)), s.a);
    }

    // Lens vignette, applied to scene light. Radius 1 is the frame corner.
    [[stitchable]] float4 nkVignette(coreimage::sample_t s, float2 center, float invRadius, float amount, coreimage::destination dest) {
        float2 d = (dest.coord() - center) * invRadius;
        float f = 1.0 + amount * dot(d, d);
        return float4(s.rgb / (f * f), s.a);
    }

    // Light bright enough to pass through the emulsion and bounce off the film base.
    [[stitchable]] float4 nkHighlights(coreimage::sample_t s, float threshold) {
        float3 v = max(s.rgb - threshold, float3(0.0));
        float e = dot(v, float3(0.45, 0.45, 0.10));
        return float4(e, e, e, 1.0);
    }

    // Adds the scattered light back, mostly into the red-sensitive layer.
    [[stitchable]] float4 nkHalation(coreimage::sample_t s, coreimage::sample_t core, coreimage::sample_t tail, float3 tint, float strength) {
        float e = 0.6 * core.r + 0.4 * tail.r;
        return float4(s.rgb + tint * (strength * e), s.a);
    }

    // Diffusion: mixes the image with a soft copy of itself.
    [[stitchable]] float4 nkBloom(coreimage::sample_t s, coreimage::sample_t soft, float amount) {
        return float4(mix(s.rgb, max(s.rgb, soft.rgb), amount), s.a);
    }

    // Scene-linear light to a 0 to 1 log scale, measured in stops around mid grey.
    // The film lookup table is indexed on this scale.
    [[stitchable]] float4 nkShaper(coreimage::sample_t s, float lo, float hi) {
        float3 v = log2(max(s.rgb, float3(1e-6)) / 0.18);
        return float4(clamp((v - lo) / (hi - lo), 0.0, 1.0), 1.0);
    }

    // White Gaussian noise, 3 independent channels, mean 0 and deviation 1.
    [[stitchable]] float4 nkNoise(float seed, coreimage::destination dest) {
        float2 p = floor(dest.coord()) + 8192.0;
        uint h0 = nkHash(uint(p.x) ^ nkHash(uint(p.y) + nkHash(uint(seed))));
        uint h1 = nkHash(h0 + 0x9e3779b9U);
        uint h2 = nkHash(h1 + 0x9e3779b9U);
        uint h3 = nkHash(h2 + 0x9e3779b9U);
        float r1 = sqrt(-2.0 * log(nkUnit(h0)));
        float r2 = sqrt(-2.0 * log(nkUnit(h2)));
        float a1 = 6.2831853 * nkUnit(h1);
        float a2 = 6.2831853 * nkUnit(h3);
        return float4(r1 * cos(a1), r1 * sin(a1), r2 * cos(a2), 1.0);
    }

    // Film grain. Works on a perceptual scale so grain reads evenly, and follows
    // tone the way a print does: strongest in the lower mid-tones.
    [[stitchable]] float4 nkGrain(coreimage::sample_t s, coreimage::sample_t fine, coreimage::sample_t coarse, float amount, float chroma, float fineGain, float coarseGain) {
        float3 p = pow(clamp(s.rgb, 0.0, 1.0), float3(1.0 / 2.2));
        float L = nkLuma(p);
        float w = pow(max(L, 1e-4), 0.4) * pow(max(1.0 - L, 0.0), 0.8) / 0.4665;
        w = 0.15 + 0.85 * w;
        float3 n = fine.rgb * (fineGain * 0.9) + coarse.rgb * (coarseGain * 0.436);
        float3 g = mix(float3(n.r), n, chroma);
        p += amount * w * g;
        return float4(pow(max(p, float3(0.0)), float3(2.2)), s.a);
    }
    """

    private static let compiled: [String: CIColorKernel] = {
        do {
            let kernels = try CIKernel.kernels(withMetalString: source)
            var table: [String: CIColorKernel] = [:]
            for kernel in kernels {
                if let colour = kernel as? CIColorKernel { table[kernel.name] = colour }
            }
            return table
        } catch {
            fatalError("FilmKit kernels failed to compile: \(error)")
        }
    }()

    static func apply(_ name: String, extent: CGRect, _ arguments: [Any]) -> CIImage {
        guard let kernel = compiled[name] else { fatalError("FilmKit kernel \(name) is missing") }
        guard let image = kernel.apply(extent: extent, arguments: arguments) else {
            fatalError("FilmKit kernel \(name) rejected its arguments")
        }
        return image
    }
}

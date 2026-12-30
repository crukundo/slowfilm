import Foundation
import simd

public typealias RGB = SIMD3<Double>

/// A film stock recipe: every number that shapes how the stock responds to light.
///
/// Recipes are plain data. They can be saved as JSON, shared and edited without
/// touching the pipeline code.
public struct FilmStock: Codable, Hashable, Identifiable {
    public enum Kind: String, Codable, CaseIterable {
        case colourNegative
        case colourSlide
        case cinema
        case blackAndWhite
    }

    public struct Tone: Codable, Hashable {
        /// Exposure shift in stops, applied before the film curve.
        public var exposure: Double = 0
        /// Mid-tone contrast. 1.0 is flat, 1.3 is a normal print, 1.7 is slide film.
        public var contrast: Double = 1.3
        /// Highlight shape. Below 1 rolls highlights off slowly, as negative film
        /// does. Above 1 clips them sooner, as slide film does.
        public var shoulder: Double = 1.0
        /// Density of the deepest black. 2.2 is a paper print, 3.0 is a projected slide.
        public var blackDensity: Double = 2.3
        /// Brightest value the stock can reach, from 0 to 1.
        public var white: Double = 1.0
        /// Black lift, as linear light. 0.01 is a visible fade.
        public var fade: Double = 0
        /// Contrast multiplier for each layer. Unequal values make shadows and
        /// highlights drift to different colours while mid grey stays neutral.
        public var channelContrast: RGB = RGB(1, 1, 1)

        public init() {}
    }

    public struct Colour: Codable, Hashable {
        /// Warmth in stops. Positive values are warmer.
        public var warmth: Double = 0
        /// How each layer sees scene red, green and blue. The pipeline scales
        /// each row to sum to 1, so greys stay grey.
        public var red: RGB = RGB(1, 0, 0)
        public var green: RGB = RGB(0, 1, 0)
        public var blue: RGB = RGB(0, 0, 1)
        /// Black and white only: sensitivity to scene red, green and blue.
        public var monoMix: RGB = RGB(0.30, 0.55, 0.15)
        /// Saturation of the scene before the film curve.
        public var sceneSaturation: Double = 1
        /// Saturation of the finished image.
        public var saturation: Double = 1
        /// Colour added to shadows and to highlights, as small RGB offsets.
        public var shadowTint: RGB = RGB(0, 0, 0)
        public var highlightTint: RGB = RGB(0, 0, 0)
        /// Colour of lifted blacks when `Tone.fade` is above 0.
        public var fadeTint: RGB = RGB(1, 1, 1)

        public init() {}
    }

    public struct Grain: Codable, Hashable {
        /// Strength on a perceptual scale. 0.02 is fine, 0.10 is heavy.
        public var amount: Double = 0.04
        /// Grain size in microns on a 36 mm wide frame.
        public var size: Double = 11
        /// 0 is single-colour grain, 1 gives each layer its own grain.
        public var chroma: Double = 0.3

        public init() {}
        public init(amount: Double, size: Double, chroma: Double) {
            self.amount = amount
            self.size = size
            self.chroma = chroma
        }
    }

    public struct Halation: Codable, Hashable {
        /// Strength of the glow around bright light. 0 turns it off.
        public var strength: Double = 0.15
        /// Glow radius in microns on a 36 mm wide frame.
        public var radius: Double = 90
        /// Scene brightness where the glow starts. Mid grey is 0.18.
        public var threshold: Double = 0.6
        public var tint: RGB = RGB(1.0, 0.28, 0.06)

        public init() {}
        public init(strength: Double, radius: Double = 90, threshold: Double = 0.6, tint: RGB = RGB(1.0, 0.28, 0.06)) {
            self.strength = strength
            self.radius = radius
            self.threshold = threshold
            self.tint = tint
        }
    }

    public var id: String
    public var name: String
    public var iso: Int
    public var kind: Kind
    /// 1 short line: the look, then when to pick it. The app does not show it.
    /// VoiceOver reads it for the film's label, where the look cannot be seen.
    public var summary: String
    /// The full description, for the command line tool's list of films. The app does not show it.
    /// Each claim about the look is checked against a developed test chart.
    public var note: String
    public var tone = Tone()
    public var colour = Colour()
    public var grain = Grain()
    public var halation = Halation()
    /// Diffusion, from 0 to about 0.3.
    public var bloom: Double = 0
    /// Lens vignette, from 0 to about 1.
    public var vignette: Double = 0

    public init(id: String, name: String, iso: Int, kind: Kind, summary: String = "", note: String) {
        self.id = id
        self.name = name
        self.iso = iso
        self.kind = kind
        self.summary = summary
        self.note = note
    }

    /// Builds a stock from a base and a closure that adjusts it.
    public static func make(
        _ id: String, _ name: String, iso: Int, _ kind: Kind, _ summary: String, _ note: String,
        _ configure: (inout FilmStock) -> Void
    ) -> FilmStock {
        var stock = FilmStock(id: id, name: name, iso: iso, kind: kind, summary: summary, note: note)
        configure(&stock)
        return stock
    }
}

// MARK: - Film response

/// The response of one stock to light, with constants worked out once.
///
/// `render` maps scene-linear Display P3 to display-linear Display P3. The
/// lookup table builder calls it for every table entry.
public struct FilmResponse {
    static let lumaWeights = RGB(0.2290, 0.6917, 0.0793)
    static let midGrey = 0.18

    let stock: FilmStock
    private let gain: RGB
    private let rowR: RGB, rowG: RGB, rowB: RGB
    private let mono: RGB
    private let curveK: RGB
    private let curveU0: RGB
    private let minDensity: Double
    private let densityRange: Double
    private let shoulder: Double
    private let shadowTint: RGB
    private let highlightTint: RGB

    public init(_ stock: FilmStock) {
        self.stock = stock
        let tone = stock.tone
        let colour = stock.colour

        let exposure = pow(2.0, tone.exposure)
        gain = RGB(pow(2.0, colour.warmth / 2), 1, pow(2.0, -colour.warmth / 2)) * exposure

        func normalised(_ row: RGB) -> RGB {
            let sum = row.sum()
            return abs(sum) < 1e-6 ? row : row / sum
        }
        rowR = normalised(colour.red)
        rowG = normalised(colour.green)
        rowB = normalised(colour.blue)
        mono = normalised(colour.monoMix)

        // Characteristic curve, as density against log exposure:
        //   D(u) = Dmin + range * (1 + exp(k * (u - u0)))^-q,  u = log10(x / mid grey)
        // k and u0 are solved so mid grey stays mid grey with the asked slope.
        // The curve flattens at both ends, so blacks settle at a floor and
        // highlights roll off, as they do on a print.
        let q = min(max(tone.shoulder, 0.3), 3.0)
        let dMin = -log10(min(max(tone.white, 0.3), 1.0))
        let range = max(tone.blackDensity, 1.2) - dMin
        let m = (-log10(FilmResponse.midGrey) - dMin) / range
        var k = RGB(repeating: 0)
        var u0 = RGB(repeating: 0)
        for i in 0..<3 {
            let slope = max(tone.contrast * tone.channelContrast[i], 0.2)
            k[i] = slope / (range * q * m * (1 - pow(m, 1 / q)))
            u0[i] = -log(pow(m, -1 / q) - 1) / k[i]
        }
        curveK = k
        curveU0 = u0
        minDensity = dMin
        densityRange = range
        shoulder = q

        // Tints add colour only, so remove any brightness change they carry.
        func neutral(_ tint: RGB) -> RGB { tint - (tint * FilmResponse.lumaWeights).sum() }
        shadowTint = neutral(colour.shadowTint)
        highlightTint = neutral(colour.highlightTint)
    }

    @inline(__always)
    private func luma(_ v: RGB) -> Double { (v * FilmResponse.lumaWeights).sum() }

    public func render(_ scene: RGB) -> RGB {
        let tone = stock.tone
        let colour = stock.colour
        let zero = RGB(repeating: 0)

        // 1. Exposure and colour balance.
        var v = simd_max(scene, zero) * gain

        // 2. Layer sensitivity.
        v = RGB((v * rowR).sum(), (v * rowG).sum(), (v * rowB).sum())
        v = simd_max(v, zero)
        if stock.kind == .blackAndWhite {
            v = RGB(repeating: (v * mono).sum())
        } else if colour.sceneSaturation != 1 {
            let y = luma(v)
            v = simd_max(RGB(repeating: y) + (v - y) * colour.sceneSaturation, zero)
        }

        // 3. Characteristic curve, one per layer.
        var out = zero
        for i in 0..<3 {
            var level = 1.0
            if v[i] > 1e-9 {
                let u = log10(v[i] / FilmResponse.midGrey)
                level = pow(1 + exp(curveK[i] * (u - curveU0[i])), -shoulder)
            }
            out[i] = pow(10, -(minDensity + densityRange * level))
        }

        // 4. Print colour, on a perceptual scale.
        var p = RGB(pow(out.x, 1 / 2.2), pow(out.y, 1 / 2.2), pow(out.z, 1 / 2.2))
        var lp = luma(p)
        if stock.kind != .blackAndWhite, colour.saturation != 1 {
            p = RGB(repeating: lp) + (p - lp) * colour.saturation
        }
        lp = min(max(lp, 0), 1)
        let shadowWeight = (1 - lp) * (1 - lp) * min(lp * 12, 1)
        let highlightWeight = lp * lp
        p += shadowTint * shadowWeight + highlightTint * highlightWeight
        p = simd_clamp(p, zero, RGB(repeating: 1))
        out = RGB(pow(p.x, 2.2), pow(p.y, 2.2), pow(p.z, 2.2))

        // 5. Fade: lifted blacks.
        if tone.fade > 0 {
            out = colour.fadeTint * tone.fade + out * (1 - tone.fade)
        }
        return simd_clamp(out, zero, RGB(repeating: 1))
    }
}

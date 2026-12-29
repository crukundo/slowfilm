import Foundation

/// The built-in film library.
///
/// These are original recipes. Each one is written to behave like a family of
/// film, not to copy a product, and the names are our own.
public enum Stocks {
    public static let all: [FilmStock] = [
        lantern400, marigold200, fern400, attic200,
        carmine64, prism50, glacier100, crossfire100,
        matinee50, sodium800,
        newsprint400, pewter400, porcelain100, soot3200,
    ]

    public static func find(_ id: String) -> FilmStock? {
        let key = id.lowercased()
        return all.first { $0.id == key || $0.name.lowercased() == key }
    }

    // MARK: Colour negative

    public static let lantern400 = FilmStock.make(
        "lantern-400", "Lantern 400", iso: 400, .colourNegative,
        "Soft and warm. Pick it for people.",
        "A soft, warm film for people. Colours are gentle, and dark areas stay light enough to see into. Bright areas keep their detail."
    ) { s in
        s.tone.contrast = 1.26
        s.tone.shoulder = 0.70
        s.tone.blackDensity = 2.2
        s.tone.white = 0.97
        s.tone.fade = 0.003
        s.tone.channelContrast = RGB(1.03, 1.0, 0.95)
        s.colour.warmth = 0.10
        s.colour.red = RGB(0.94, 0.08, -0.02)
        s.colour.green = RGB(0.03, 0.94, 0.03)
        s.colour.blue = RGB(0.00, 0.10, 0.90)
        s.colour.saturation = 0.94
        s.colour.shadowTint = RGB(-0.010, 0.012, 0.006)
        s.colour.highlightTint = RGB(0.020, 0.008, -0.020)
        s.grain = .init(amount: 0.040, size: 6.5, chroma: 0.35)
        s.halation = .init(strength: 0.12)
    }

    public static let marigold200 = FilmStock.make(
        "marigold-200", "Marigold 200", iso: 200, .colourNegative,
        "Golden and vivid. Pick it for a sunlit look.",
        "A golden film for everyday photos. Colours are strong, and bright areas turn yellow. It warms the whole picture."
    ) { s in
        s.tone.contrast = 1.38
        s.tone.shoulder = 0.80
        s.tone.blackDensity = 2.2
        s.tone.white = 0.98
        s.tone.fade = 0.002
        s.tone.channelContrast = RGB(1.05, 1.0, 0.92)
        s.colour.warmth = 0.22
        s.colour.red = RGB(1.02, 0.02, -0.04)
        s.colour.green = RGB(0.08, 0.92, 0.00)
        s.colour.blue = RGB(-0.02, 0.10, 0.92)
        s.colour.sceneSaturation = 1.06
        s.colour.saturation = 1.04
        s.colour.shadowTint = RGB(0.006, 0.004, -0.014)
        s.colour.highlightTint = RGB(0.026, 0.014, -0.030)
        s.grain = .init(amount: 0.034, size: 5.5, chroma: 0.4)
        s.halation = .init(strength: 0.14)
    }

    public static let fern400 = FilmStock.make(
        "fern-400", "Fern 400", iso: 400, .colourNegative,
        "Cool, green tint. Pick it for foliage.",
        "A cool film with a touch of green. Dark areas lean green, and whites pick up a faint green tint. Good for leaves and grey days."
    ) { s in
        s.tone.contrast = 1.36
        s.tone.shoulder = 0.80
        s.tone.blackDensity = 2.25
        s.tone.white = 0.98
        s.tone.channelContrast = RGB(0.97, 1.02, 1.0)
        s.colour.warmth = -0.06
        s.colour.red = RGB(0.96, 0.02, 0.02)
        s.colour.green = RGB(0.00, 1.02, -0.02)
        s.colour.blue = RGB(0.02, 0.06, 0.92)
        s.colour.saturation = 1.0
        s.colour.shadowTint = RGB(-0.016, 0.016, 0.004)
        s.colour.highlightTint = RGB(-0.004, 0.006, 0.004)
        s.grain = .init(amount: 0.044, size: 6.8, chroma: 0.4)
        s.halation = .init(strength: 0.12)
    }

    public static let attic200 = FilmStock.make(
        "attic-200", "Attic 200", iso: 200, .colourNegative,
        "Faded and warm, like an old print.",
        "Like an old print found in a drawer. Blacks are faded, contrast is soft and colour is weak, with a warm pink tint. The corners darken."
    ) { s in
        s.tone.contrast = 1.14
        s.tone.shoulder = 0.75
        s.tone.blackDensity = 1.6
        s.tone.white = 0.93
        s.tone.fade = 0.014
        s.tone.channelContrast = RGB(1.04, 0.96, 0.94)
        s.colour.warmth = 0.16
        s.colour.red = RGB(0.92, 0.08, 0.00)
        s.colour.green = RGB(0.06, 0.90, 0.04)
        s.colour.blue = RGB(0.02, 0.12, 0.86)
        s.colour.saturation = 0.84
        s.colour.shadowTint = RGB(0.014, -0.010, 0.010)
        s.colour.highlightTint = RGB(0.024, 0.010, -0.024)
        s.colour.fadeTint = RGB(1.1, 0.85, 0.9)
        s.grain = .init(amount: 0.050, size: 7.0, chroma: 0.5)
        s.halation = .init(strength: 0.18)
        s.bloom = 0.08
        s.vignette = 0.25
    }

    // MARK: Colour slide

    public static let carmine64 = FilmStock.make(
        "carmine-64", "Carmine 64", iso: 64, .colourSlide,
        "Deep blacks, strong colour. Expose with care.",
        "A bold film with deep blacks, high contrast and strong, slightly warm colour. Bright areas lose detail quickly, so take care in strong light."
    ) { s in
        s.tone.contrast = 1.58
        s.tone.shoulder = 1.25
        s.tone.blackDensity = 3.0
        s.tone.channelContrast = RGB(1.04, 1.0, 1.02)
        s.colour.warmth = 0.06
        s.colour.red = RGB(1.10, -0.06, -0.04)
        s.colour.green = RGB(-0.02, 1.04, -0.02)
        s.colour.blue = RGB(-0.04, -0.02, 1.06)
        s.colour.sceneSaturation = 0.96
        s.colour.saturation = 0.98
        s.colour.shadowTint = RGB(0.004, -0.004, 0.010)
        s.colour.highlightTint = RGB(0.012, 0.004, -0.010)
        s.grain = .init(amount: 0.022, size: 4.2, chroma: 0.25)
        s.halation = .init(strength: 0.05)
    }

    public static let prism50 = FilmStock.make(
        "prism-50", "Prism 50", iso: 50, .colourSlide,
        "The most vivid. Pick it for landscapes.",
        "The most vivid film here. Its reds, greens and blues are the strongest of any film, with high contrast and deep blacks. Made for landscapes, hard on skin."
    ) { s in
        s.tone.contrast = 1.64
        s.tone.shoulder = 1.30
        s.tone.blackDensity = 3.0
        s.tone.channelContrast = RGB(1.0, 1.02, 1.03)
        s.colour.warmth = -0.02
        s.colour.red = RGB(1.10, -0.08, -0.02)
        s.colour.green = RGB(-0.08, 1.14, -0.06)
        s.colour.blue = RGB(-0.02, -0.08, 1.10)
        s.colour.saturation = 1.06
        s.colour.shadowTint = RGB(0.006, -0.008, 0.012)
        s.grain = .init(amount: 0.018, size: 4.0, chroma: 0.25)
        s.halation = .init(strength: 0.04)
    }

    public static let glacier100 = FilmStock.make(
        "glacier-100", "Glacier 100", iso: 100, .colourSlide,
        "Clean and cool. Pick it for architecture.",
        "A clean, cool film. Contrast is high and blacks are deep, with a blue tint across the whole picture. Good for travel and buildings."
    ) { s in
        s.tone.contrast = 1.50
        s.tone.shoulder = 1.15
        s.tone.blackDensity = 2.9
        s.tone.channelContrast = RGB(0.98, 1.0, 1.03)
        s.colour.warmth = -0.10
        s.colour.red = RGB(1.04, -0.02, -0.02)
        s.colour.green = RGB(-0.02, 1.05, -0.03)
        s.colour.blue = RGB(0.00, -0.03, 1.03)
        s.colour.shadowTint = RGB(-0.008, 0.000, 0.016)
        s.colour.highlightTint = RGB(-0.004, 0.000, 0.006)
        s.grain = .init(amount: 0.022, size: 4.5, chroma: 0.25)
        s.halation = .init(strength: 0.05)
    }

    public static let crossfire100 = FilmStock.make(
        "crossfire-100", "Crossfire 100", iso: 100, .colourSlide,
        "Harsh, with odd colour. Pick it for effect.",
        "The look of film developed in the wrong chemicals on purpose. It has the harshest contrast of any film, with yellow-green bright areas and blue dark areas. The corners darken."
    ) { s in
        s.tone.contrast = 1.62
        s.tone.shoulder = 1.20
        s.tone.blackDensity = 2.6
        s.tone.channelContrast = RGB(1.06, 1.12, 0.80)
        s.colour.warmth = 0.04
        s.colour.red = RGB(1.06, -0.04, -0.02)
        s.colour.green = RGB(-0.04, 1.08, -0.04)
        s.colour.blue = RGB(0.00, -0.04, 1.04)
        s.colour.saturation = 1.08
        s.colour.shadowTint = RGB(-0.016, -0.004, 0.034)
        s.colour.highlightTint = RGB(0.012, 0.026, -0.036)
        s.grain = .init(amount: 0.040, size: 5.0, chroma: 0.5)
        s.halation = .init(strength: 0.10)
        s.vignette = 0.35
    }

    // MARK: Cinema

    public static let matinee50 = FilmStock.make(
        "matinee-50d", "Matinee 50D", iso: 50, .cinema,
        "Natural and soft. Pick it for daylight.",
        "A natural film, like a movie shot in daylight. The grain is very fine, and bright areas stay soft and keep their detail. Dark areas lean slightly green."
    ) { s in
        s.tone.contrast = 1.32
        s.tone.shoulder = 0.70
        s.tone.blackDensity = 2.6
        s.tone.white = 0.96
        s.tone.fade = 0.002
        s.tone.channelContrast = RGB(1.02, 1.0, 0.97)
        s.colour.warmth = 0.04
        s.colour.red = RGB(0.98, 0.04, -0.02)
        s.colour.green = RGB(0.02, 0.98, 0.00)
        s.colour.blue = RGB(0.00, 0.08, 0.92)
        s.colour.saturation = 0.96
        s.colour.shadowTint = RGB(-0.008, 0.004, 0.012)
        s.colour.highlightTint = RGB(0.014, 0.006, -0.014)
        s.grain = .init(amount: 0.020, size: 4.0, chroma: 0.3)
        s.halation = .init(strength: 0.10)
        s.bloom = 0.04
    }

    public static let sodium800 = FilmStock.make(
        "sodium-800t", "Sodium 800T", iso: 800, .cinema,
        "Teal with red glows. Pick it for city nights.",
        "A film like a movie shot at night. It cools warm street light, tints daylight teal and puts red glows around bright lights. Made for streets after dark."
    ) { s in
        s.tone.contrast = 1.34
        s.tone.shoulder = 0.70
        s.tone.blackDensity = 2.4
        s.tone.white = 0.97
        s.tone.fade = 0.004
        s.tone.channelContrast = RGB(1.03, 1.0, 0.96)
        s.colour.warmth = -0.28
        s.colour.red = RGB(1.00, 0.02, -0.02)
        s.colour.green = RGB(0.02, 0.96, 0.02)
        s.colour.blue = RGB(0.00, 0.08, 0.92)
        s.colour.saturation = 1.0
        s.colour.shadowTint = RGB(-0.022, 0.008, 0.020)
        s.colour.highlightTint = RGB(0.016, 0.004, -0.012)
        s.colour.fadeTint = RGB(0.7, 1.0, 1.1)
        s.grain = .init(amount: 0.062, size: 8.0, chroma: 0.45)
        s.halation = .init(strength: 0.55, radius: 130, threshold: 0.5, tint: RGB(1.0, 0.22, 0.05))
        s.bloom = 0.06
    }

    // MARK: Black and white

    public static let newsprint400 = FilmStock.make(
        "newsprint-400", "Newsprint 400", iso: 400, .blackAndWhite,
        "Punchy and grainy. Pick it for street work.",
        "Black and white, like an old newspaper photo. It is the punchiest of the black and white films, with grain you can see. Good for streets and real life."
    ) { s in
        s.tone.contrast = 1.50
        s.tone.shoulder = 0.90
        s.tone.blackDensity = 2.15
        s.tone.white = 0.98
        s.colour.monoMix = RGB(0.34, 0.50, 0.16)
        s.grain = .init(amount: 0.070, size: 7.0, chroma: 0)
        s.halation = .init(strength: 0.10, tint: RGB(1, 1, 1))
    }

    public static let pewter400 = FilmStock.make(
        "pewter-400", "Pewter 400", iso: 400, .blackAndWhite,
        "Soft greys. Pick it for portraits.",
        "Soft black and white. Contrast is gentle, dark areas stay light enough to see into and bright areas keep their detail. Good for portraits and dull days."
    ) { s in
        s.tone.contrast = 1.26
        s.tone.shoulder = 0.72
        s.tone.blackDensity = 2.0
        s.tone.white = 0.96
        s.tone.fade = 0.003
        s.colour.monoMix = RGB(0.28, 0.54, 0.18)
        s.grain = .init(amount: 0.056, size: 6.8, chroma: 0)
        s.halation = .init(strength: 0.10, tint: RGB(1, 1, 1))
    }

    public static let porcelain100 = FilmStock.make(
        "porcelain-100", "Porcelain 100", iso: 100, .blackAndWhite,
        "Smooth and fine. Pick it for detail.",
        "Smooth black and white. Contrast is firm, and it has the least grain of the black and white films. Good for landscapes and still objects."
    ) { s in
        s.tone.contrast = 1.40
        s.tone.shoulder = 1.00
        s.tone.blackDensity = 2.25
        s.colour.monoMix = RGB(0.26, 0.58, 0.16)
        s.grain = .init(amount: 0.024, size: 4.5, chroma: 0)
        s.halation = .init(strength: 0.05, tint: RGB(1, 1, 1))
    }

    public static let soot3200 = FilmStock.make(
        "soot-3200", "Soot 3200", iso: 3200, .blackAndWhite,
        "Heavy grain and glow. Pick it for mood.",
        "Rough, moody black and white. The grain is heavy, blacks turn grey and bright areas glow. It adds mood, but it does not help the camera see in the dark."
    ) { s in
        s.tone.contrast = 1.42
        s.tone.shoulder = 0.70
        s.tone.blackDensity = 1.9
        s.tone.white = 0.95
        s.tone.fade = 0.006
        s.colour.monoMix = RGB(0.36, 0.48, 0.16)
        s.grain = .init(amount: 0.100, size: 11.0, chroma: 0)
        s.halation = .init(strength: 0.30, radius: 120, threshold: 0.5, tint: RGB(1, 1, 1))
        s.bloom = 0.08
    }
}

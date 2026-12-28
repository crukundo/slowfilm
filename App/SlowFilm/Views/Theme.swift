import CoreText
import FilmKit
import SwiftUI

/// The Slow Film brand: colours, the monospaced typeface and the wordmark.
enum Theme {
    /// Amber, the single accent. It is the colour of the print along a film edge.
    static let accent = Color(red: 0.961, green: 0.651, blue: 0.227)
    /// Soft black, the ground of every screen.
    static let ink = Color(red: 0.075, green: 0.067, blue: 0.063)
    /// Paper white, for light surfaces.
    static let paper = Color(red: 0.957, green: 0.937, blue: 0.902)
    static let panel = Color(red: 0.122, green: 0.110, blue: 0.098)
    static let dim = Color(red: 0.62, green: 0.59, blue: 0.55)

    /// The weights of IBM Plex Mono that ship with the app.
    enum Weight: String, CaseIterable {
        case medium = "IBMPlexMono-Medium"
        case semibold = "IBMPlexMono-SemiBold"
        case bold = "IBMPlexMono-Bold"
    }

    /// The monospaced typeface for the wordmark, readouts and edge print.
    static func mono(_ size: CGFloat, _ weight: Weight = .medium) -> Font {
        .custom(weight.rawValue, fixedSize: size)
    }

    static func readout(_ size: CGFloat = 13) -> Font {
        mono(size, .medium)
    }

    /// Loads the bundled fonts. Call once, before the first screen appears.
    static func registerFonts() {
        for weight in Weight.allCases {
            guard let url = Bundle.main.url(forResource: weight.rawValue, withExtension: "ttf") else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }

    /// A colour that hints at the family of film.
    static func colour(for kind: FilmStock.Kind) -> Color {
        switch kind {
        case .colourNegative: return accent
        case .colourSlide: return Color(red: 0.435, green: 0.659, blue: 0.961)
        case .cinema: return Color(red: 0.910, green: 0.376, blue: 0.310)
        case .blackAndWhite: return Color(red: 0.788, green: 0.769, blue: 0.733)
        }
    }

    static func label(for kind: FilmStock.Kind) -> String {
        switch kind {
        case .colourNegative: return "negative"
        case .colourSlide: return "slide"
        case .cinema: return "cinema"
        case .blackAndWhite: return "mono"
        }
    }
}

/// The name in spaced monospaced capitals.
struct Wordmark: View {
    var size: CGFloat = 13

    var body: some View {
        Text("SLOW FILM")
            .font(Theme.mono(size, .medium))
            .tracking(size * 0.24)
            .foregroundStyle(Theme.accent)
            .accessibilityLabel("Slow Film")
    }
}

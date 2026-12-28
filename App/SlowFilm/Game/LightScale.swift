import FilmKit
import Foundation

/// The exposure value scale, as photographers learn it: one number for each kind of light.
///
/// Each step is 1 stop, which is a doubling of light. Values are for ISO 100.
enum LightScale {
    static let values = Array(1...16)

    /// A scene that usually meters at this value.
    static func scene(_ value: Int) -> String {
        switch value {
        case 16...: return "Sun on snow or pale sand"
        case 15: return "Full sun, with hard-edged shadows"
        case 14: return "Hazy sun, with soft-edged shadows"
        case 13: return "Bright cloud, shadows barely there"
        case 12: return "Overcast, or open shade on a sunny day"
        case 11: return "Heavy cloud, or the hour before sunset"
        case 10: return "Just after sunset, or deep shade"
        case 9: return "Dusk, or a subject under a spotlight"
        case 8: return "A bright shop window, or a floodlit stadium"
        case 7: return "A bright office or supermarket"
        case 6: return "A room by day with good window light"
        case 5: return "A living room at night with the lights on"
        case 4: return "Under a street lamp, or close to candles"
        case 3: return "A dim bar or restaurant"
        case 2: return "A side street at night, away from the lamps"
        default: return "Distant city lights at night"
        }
    }

    /// Settings a film camera would use for this light.
    struct Settings {
        let aperture: String
        let shutter: Double

        var text: String { "\(aperture) at \(Format.shutter(shutter))" }
    }

    /// Picks the full-stop aperture that keeps the shutter nearest 1/125, a safe hand-held speed.
    static func settings(value: Double, iso: Int) -> Settings {
        let names = ["ƒ1.4", "ƒ2", "ƒ2.8", "ƒ4", "ƒ5.6", "ƒ8", "ƒ11", "ƒ16", "ƒ22"]
        let shutters: [Double] = [1 / 4000, 1 / 2000, 1 / 1000, 1 / 500, 1 / 250, 1 / 125, 1 / 60, 1 / 30,
                                  1 / 15, 1 / 8, 1 / 4, 0.5, 1, 2, 4, 8, 15, 30]
        let light = pow(2, value) * Double(max(iso, 1)) / 100
        // Full stops are powers of the square root of 2. The names are rounded.
        func time(_ index: Int) -> Double { pow(2, Double(index + 1)) / light }
        let index = names.indices.min { abs(log2(time($0) * 125)) < abs(log2(time($1) * 125)) } ?? 5
        let wanted = time(index)
        let shutter = shutters.min { abs(log2($0 / wanted)) < abs(log2($1 / wanted)) } ?? 1 / 125
        return Settings(aperture: names[index], shutter: shutter)
    }

    /// What a guess would have done to the frame.
    struct Verdict {
        let headline: String
        let detail: String
        /// Within 1 stop.
        let isClose: Bool
    }

    static func verdict(guess: Int, truth: Double, stock: FilmStock) -> Verdict {
        let miss = Double(guess) - truth
        let size = abs(miss)
        if size < 0.5 {
            return Verdict(headline: "Spot on",
                           detail: "You were within half a stop. Every film holds that, slide film included.",
                           isClose: true)
        }
        // Reading the light as brighter means giving the film less of it.
        let under = miss > 0
        let family: String
        let limit: Double
        switch stock.kind {
        case .colourNegative: (family, limit) = ("Colour negative film", under ? 1 : 3)
        case .cinema: (family, limit) = ("Cinema negative film", under ? 1 : 3)
        case .blackAndWhite: (family, limit) = ("Black and white film", under ? 1 : 2)
        case .colourSlide: (family, limit) = ("Slide film", 0.5)
        }
        let result = "\(stock.name) would be \(stops(size)) \(under ? "underexposed" : "overexposed")."
        let film: String
        if size <= limit {
            film = "\(family) forgives that, so the frame survives."
        } else if under {
            film = "\(family) loses its shadows past \(stops(limit)) under."
        } else {
            film = "\(family) blows its highlights past \(stops(limit)) over."
        }
        // Sentence case for the headline: "Half a stop too bright".
        let amount = stops(size)
        let headline = amount.prefix(1).uppercased() + amount.dropFirst() + (under ? " too bright" : " too dark")
        return Verdict(headline: headline, detail: "\(result) \(film)", isClose: size <= 1)
    }

    static func stops(_ size: Double) -> String {
        if abs(size - 0.5) < 0.05 { return "half a stop" }
        if abs(size - 1) < 0.05 { return "1 stop" }
        if abs(size - size.rounded()) < 0.05 { return "\(Int(size.rounded())) stops" }
        return String(format: "%.1f stops", size)
    }
}

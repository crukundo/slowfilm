import CoreGraphics
import CoreImage
import Foundation

/// Marks a camera and a print leave on a photo, apart from the film stock itself.
///
/// A light leak and a date stamp are light that reached the film, so they are
/// added before the film is developed. Each stock then renders them in its own
/// colours. A border is paper around the print, so it is added last.
public struct Finish: Codable, Hashable, Sendable {
    public enum Border: String, Codable, CaseIterable, Sendable {
        case none
        case white
        case black

        /// The border's width as a share of the picture's shorter side.
        static let share = 0.04

        /// The border's width in pixels, for a picture that has no border yet.
        public static func width(around picture: CGSize) -> CGFloat {
            (min(picture.width, picture.height) * share).rounded()
        }

        /// The border's width in pixels, for a picture that already has one.
        /// Use it to trim the border away.
        public static func width(within bordered: CGSize) -> CGFloat {
            (min(bordered.width, bordered.height) * share / (1 + 2 * share)).rounded()
        }

        /// The paper's colour, as display values.
        var colour: (red: Double, green: Double, blue: Double)? {
            switch self {
            case .none: return nil
            case .white: return (0.980, 0.976, 0.965)
            case .black: return (0.035, 0.033, 0.031)
            }
        }
    }

    public var lightLeak = false
    public var border = Border.none
    public var dateStamp = false

    public init(lightLeak: Bool = false, border: Border = .none, dateStamp: Bool = false) {
        self.lightLeak = lightLeak
        self.border = border
        self.dateStamp = dateStamp
    }

    /// True when the photo is the film stock and nothing else.
    public var isPlain: Bool { self == Finish() }
}

/// Stray light that reached the film through a gap in the camera's back.
///
/// Each leak is a soft patch of light that starts at one edge of the frame.
/// The seed decides where it falls, so a frame keeps the same leak every time it is developed.
struct LightLeak {
    /// The middle of the leak, as shares of the frame's width and height from the bottom left.
    let centre: CGPoint
    /// The direction the leak reaches into the frame, as a unit vector.
    let axis: CGVector
    /// How far the leak reaches into the frame, as a share of the frame's shorter side.
    let reach: Double
    /// How far it runs along the edge, as a share of the frame's shorter side.
    let run: Double
    /// Scene light added at the leak's middle. Mid grey is 0.18.
    let strength: Double
    /// The colour of the light.
    let tint: RGB
    /// The count and the phase of the faint streaks in the leak.
    let wave: CGVector

    /// 1 or 2 leaks for a frame.
    static func make(seed: UInt32) -> [LightLeak] {
        var random = SplitMix(seed: UInt64(seed) &* 0x9E37_79B9_7F4A_7C15 &+ 0x1F)
        // The second leak, when there is one, is fainter.
        let count = random.unit() < 0.45 ? 2 : 1
        return (0..<count).map { index in
            let edge = Int(random.unit() * 4) % 4
            let along = 0.1 + 0.8 * random.unit()
            // The middle sits on the edge or a little outside it, so the brightest part is cut off.
            let outside = -0.06 + 0.1 * random.unit()
            let tilt = (random.unit() - 0.5) * 0.6
            let centre: CGPoint
            let angle: Double
            switch edge {
            case 0: centre = CGPoint(x: outside, y: along); angle = 0
            case 1: centre = CGPoint(x: 1 - outside, y: along); angle = .pi
            case 2: centre = CGPoint(x: along, y: outside); angle = .pi / 2
            default: centre = CGPoint(x: along, y: 1 - outside); angle = -.pi / 2
            }
            let warmth = random.unit()
            return LightLeak(
                centre: centre,
                axis: CGVector(dx: cos(angle + tilt), dy: sin(angle + tilt)),
                reach: 0.09 + 0.27 * random.unit(),
                run: 0.25 + 0.9 * random.unit(),
                // Most leaks are faint. A few flood a corner of the frame.
                strength: (index == 0 ? 1.0 : 0.5) * (0.35 + 1.9 * pow(random.unit(), 1.6)),
                // From a deep red to a yellow orange.
                tint: RGB(1, 0.22 + 0.3 * warmth, 0.03 + 0.09 * warmth),
                wave: CGVector(dx: 5 + 9 * random.unit(), dy: 6.28 * random.unit()))
        }
    }
}

/// A small, fast random number generator with a fixed sequence for each seed.
struct SplitMix {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// A number from 0 up to, but not including, 1.
    mutating func unit() -> Double {
        Double(next() >> 11) / Double(1 << 53)
    }
}

/// The date a compact camera prints in the corner of a photo, in lit segments.
public enum DateStamp {
    /// The digits for a date, such as `28 12 '26`.
    ///
    /// Day, month and year follow the order the locale uses. The year has 2 digits and an apostrophe.
    public static func text(for date: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let day = String(format: "%02d", parts.day ?? 1)
        let month = String(format: "%02d", parts.month ?? 1)
        let year = String(format: "'%02d", (parts.year ?? 2000) % 100)

        // The locale's own short date tells us the order, such as "d/M/y" or "M/d/y".
        let template = DateFormatter.dateFormat(fromTemplate: "yMd", options: 0, locale: locale) ?? "dMy"
        var order: [Character] = []
        for letter in template.lowercased() where "dmy".contains(letter) && !order.contains(letter) {
            order.append(letter)
        }
        if order.count != 3 { order = ["d", "m", "y"] }
        return order.map { $0 == "d" ? day : $0 == "m" ? month : year }.joined(separator: " ")
    }

    /// Which of the 7 segments each digit lights: top, top right, bottom right, bottom, bottom left, top left, middle.
    private static let segments: [Character: [Bool]] = [
        "0": [true, true, true, true, true, true, false],
        "1": [false, true, true, false, false, false, false],
        "2": [true, true, false, true, true, false, true],
        "3": [true, true, true, true, false, false, true],
        "4": [false, true, true, false, false, true, true],
        "5": [true, false, true, true, false, true, true],
        "6": [true, false, true, true, true, true, true],
        "7": [true, true, true, false, false, false, false],
        "8": [true, true, true, true, true, true, true],
        "9": [true, true, true, true, false, true, true],
    ]

    /// The stamp as a picture: lit segments in white on black, leaning a little to the right.
    ///
    /// - Parameter height: the height of a digit in pixels.
    static func mask(_ text: String, height: Double) -> CGImage? {
        let h = max(height, 8)
        let width = h * 0.52
        let thick = h * 0.13
        let lean = 0.14
        let pad = ceil(thick)

        var advance = 0.0
        for letter in text { advance += step(letter, digit: width, height: h) }
        let pixelsWide = Int(ceil(advance + lean * h + pad * 2))
        let pixelsHigh = Int(ceil(h + pad * 2))
        guard pixelsWide > 0, pixelsHigh > 0,
              let context = CGContext(data: nil, width: pixelsWide, height: pixelsHigh, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: pixelsWide, height: pixelsHigh))
        context.setFillColor(gray: 1, alpha: 1)
        // Lean the digits to the right, as a segment display does.
        context.translateBy(x: pad, y: pad)
        context.concatenate(CGAffineTransform(a: 1, b: 0, c: lean, d: 1, tx: 0, ty: 0))

        var x = 0.0
        for letter in text {
            if let lit = segments[letter] {
                draw(lit, in: context, x: x, width: width, height: h, thick: thick)
            } else if letter == "'" {
                // A short tick at the top of the line.
                context.fill(CGRect(x: x + width * 0.1, y: h * 0.7, width: thick, height: h * 0.3))
            }
            x += step(letter, digit: width, height: h)
        }
        return context.makeImage()
    }

    private static func step(_ letter: Character, digit: Double, height: Double) -> Double {
        switch letter {
        case " ": return height * 0.42
        case "'": return digit * 0.55
        default: return digit + height * 0.2
        }
    }

    /// Draws 1 digit. Each segment is a bar with pointed ends, and a small gap separates it from the next.
    private static func draw(_ lit: [Bool], in context: CGContext, x: Double, width: Double, height: Double, thick: Double) {
        let half = thick / 2
        let gap = thick * 0.14
        let middle = height / 2

        func horizontal(_ y: Double) {
            let left = x + half + gap, right = x + width - half - gap
            context.beginPath()
            context.move(to: CGPoint(x: left, y: y))
            context.addLine(to: CGPoint(x: left + half, y: y + half))
            context.addLine(to: CGPoint(x: right - half, y: y + half))
            context.addLine(to: CGPoint(x: right, y: y))
            context.addLine(to: CGPoint(x: right - half, y: y - half))
            context.addLine(to: CGPoint(x: left + half, y: y - half))
            context.closePath()
            context.fillPath()
        }
        func vertical(_ column: Double, from low: Double, to high: Double) {
            let bottom = low + gap, top = high - gap
            context.beginPath()
            context.move(to: CGPoint(x: column, y: bottom))
            context.addLine(to: CGPoint(x: column + half, y: bottom + half))
            context.addLine(to: CGPoint(x: column + half, y: top - half))
            context.addLine(to: CGPoint(x: column, y: top))
            context.addLine(to: CGPoint(x: column - half, y: top - half))
            context.addLine(to: CGPoint(x: column - half, y: bottom + half))
            context.closePath()
            context.fillPath()
        }

        let leftColumn = x + half, rightColumn = x + width - half
        if lit[0] { horizontal(height - half) }
        if lit[1] { vertical(rightColumn, from: middle, to: height - half) }
        if lit[2] { vertical(rightColumn, from: half, to: middle) }
        if lit[3] { horizontal(half) }
        if lit[4] { vertical(leftColumn, from: half, to: middle) }
        if lit[5] { vertical(leftColumn, from: middle, to: height - half) }
        if lit[6] { horizontal(middle) }
    }
}

import FilmKit
import SwiftUI

/// The colours of one stock's label.
///
/// These are product colours, like boxes on a shelf. They sit outside the
/// brand palette on purpose, and nothing else in the app uses them.
struct FilmLabelStyle {
    let ground: Color
    let text: Color
    /// A thin line around a label that is close to the screen's own colour.
    var outlined = false
    /// The colour of the perforations. Soft black, unless the ground is too dark to show it.
    var holes = Theme.ink

    static func of(_ stock: FilmStock) -> FilmLabelStyle {
        styles[stock.id] ?? FilmLabelStyle(ground: Theme.raised, text: Theme.text)
    }

    /// Every pair of text and ground has a contrast of at least 4.5 to 1.
    private static let styles: [String: FilmLabelStyle] = [
        "lantern-400": .init(ground: Color(hex: 0xE8923A), text: Theme.ink),
        "marigold-200": .init(ground: Color(hex: 0xF4C430), text: Theme.ink),
        "fern-400": .init(ground: Color(hex: 0x356B47), text: Theme.paper),
        "attic-200": .init(ground: Color(hex: 0xC49A7C), text: Theme.ink),
        "carmine-64": .init(ground: Color(hex: 0xB8243C), text: Theme.paper),
        "prism-50": .init(ground: Color(hex: 0x6C4CD9), text: Theme.paper),
        "glacier-100": .init(ground: Color(hex: 0x9BD3EE), text: Theme.ink),
        "crossfire-100": .init(ground: Color(hex: 0xC8E03A), text: Theme.ink),
        "matinee-50d": .init(ground: Color(hex: 0xE9D9B0), text: Theme.ink),
        "sodium-800t": .init(ground: Color(hex: 0x1F2B3D), text: Color(hex: 0xFFA033), holes: Color(hex: 0xFFA033)),
        "newsprint-400": .init(ground: Color(hex: 0xD8D4CA), text: Theme.ink),
        "pewter-400": .init(ground: Color(hex: 0x5C6369), text: Theme.paper),
        "porcelain-100": .init(ground: Color(hex: 0xF1EFEA), text: Theme.ink),
        "soot-3200": .init(ground: Color(hex: 0x262321), text: Theme.paper, outlined: true),
    ]
}

/// A film stock as a small label: its name, its speed and a mark for its family.
///
/// The mark shows the family without relying on colour:
/// - negative: a cut corner, like the start of a roll
/// - slide: a frame, like a slide mount
/// - cinema: perforations down one edge
/// - mono: a scale of greys
struct FilmLabel: View {
    let stock: FilmStock

    /// The label's printed face, at the standard text size.
    private static let face = CGSize(width: 88, height: 48)
    /// Room around the face for the ring that marks the chosen film. It also widens the tap area.
    private static let margin: CGFloat = 4
    /// The space a label takes, at the standard text size.
    static let footprint = CGSize(width: face.width + 2 * margin, height: face.height + 2 * margin)

    /// 1 at the standard text size. The whole label grows with the phone's text size setting.
    @ScaledMetric(relativeTo: .caption2) private var unit: CGFloat = 1

    var body: some View {
        let style = FilmLabelStyle.of(stock)
        let shape = LabelShape(radius: 8 * unit, cut: stock.kind == .colourNegative ? 14 * unit : 0)

        ZStack(alignment: .topLeading) {
            style.ground
            mark(style)
            VStack(alignment: .leading, spacing: 0) {
                Text(title.uppercased())
                    .font(Theme.mono(11 * unit, .bold))
                    .tracking(0.4 * unit)
                Spacer(minLength: 0)
                Text(figure)
                    .font(Theme.mono(18 * unit, .bold))
            }
            .foregroundStyle(style.text)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.leading, textInset * unit)
            .padding(.top, 5 * unit)
            .padding(.bottom, 3 * unit)
        }
        .frame(width: Self.face.width * unit, height: Self.face.height * unit)
        .clipShape(shape)
        .overlay { if style.outlined { shape.stroke(Theme.hairline, lineWidth: 1) } }
        .padding(Self.margin * unit)
    }

    /// The first word of the stock's name.
    private var title: String {
        stock.name.split(separator: " ").first.map(String.init) ?? stock.name
    }

    /// The stock's speed as its name gives it, such as 400 or 800T.
    private var figure: String {
        let words = stock.name.split(separator: " ")
        return words.count > 1 ? String(words[words.count - 1]) : "\(stock.iso)"
    }

    /// How far the text sits from the left edge, clear of the family's mark.
    private var textInset: CGFloat {
        switch stock.kind {
        case .colourNegative, .blackAndWhite: return 8
        case .colourSlide: return 9
        case .cinema: return 15
        }
    }

    @ViewBuilder
    private func mark(_ style: FilmLabelStyle) -> some View {
        switch stock.kind {
        case .colourNegative:
            // The cut corner is the label's own shape.
            EmptyView()
        case .colourSlide:
            RoundedRectangle(cornerRadius: 5 * unit, style: .continuous)
                .strokeBorder(style.text.opacity(0.55), lineWidth: 1.5 * unit)
                .padding(3 * unit)
        case .cinema:
            VStack(spacing: 3.5 * unit) {
                ForEach(0..<4, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 1.5 * unit, style: .continuous)
                        .fill(style.holes)
                        .frame(width: 5 * unit, height: 7 * unit)
                }
            }
            .padding(.leading, 4 * unit)
            .padding(.top, 5 * unit)
        case .blackAndWhite:
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                VStack(spacing: 0) {
                    ForEach(Self.greys.indices, id: \.self) { Self.greys[$0] }
                }
                .frame(width: 8 * unit)
            }
        }
    }

    /// 5 steps from paper white to soft black.
    private static let greys = [
        Theme.paper, Color(hex: 0xBDB8AF), Color(hex: 0x85817A), Color(hex: 0x4A4744), Theme.ink,
    ]
}

/// The ring around the chosen film. It stays in the middle of the dial while the labels turn under it.
struct FilmLabelRing: View {
    @ScaledMetric(relativeTo: .caption2) private var unit: CGFloat = 1

    var body: some View {
        Theme.shape(12 * unit)
            .strokeBorder(Theme.text, lineWidth: 2 * unit)
            .frame(width: FilmLabel.footprint.width * unit, height: FilmLabel.footprint.height * unit)
            .allowsHitTesting(false)
    }
}

/// A rounded rectangle. A negative stock's label has its top right corner cut off.
private struct LabelShape: Shape {
    var radius: CGFloat
    var cut: CGFloat

    func path(in rect: CGRect) -> Path {
        guard cut > 0 else {
            return Path(roundedRect: rect, cornerRadius: radius, style: .continuous)
        }
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + radius, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - cut, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + cut))
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY),
                    tangent2End: CGPoint(x: rect.minX, y: rect.maxY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY),
                    tangent2End: CGPoint(x: rect.minX, y: rect.minY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY),
                    tangent2End: CGPoint(x: rect.maxX, y: rect.minY), radius: radius)
        path.closeSubpath()
        return path
    }
}

private extension Color {
    /// A colour from a hex value such as 0xF5A63A.
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

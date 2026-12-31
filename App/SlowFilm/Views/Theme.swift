import CoreText
import FilmKit
import SwiftUI

/// The Slow Film brand: colours, type, spacing, corners and the wordmark.
///
/// Screens take every colour, font, gap and corner from here, so a change to
/// the brand is made once.
enum Theme {
    // MARK: Colour

    /// Amber, the single accent. It is the colour of the print along a film edge.
    static let accent = Color(red: 0.961, green: 0.651, blue: 0.227)
    /// Soft black, the ground of every screen.
    static let ink = Color(red: 0.075, green: 0.067, blue: 0.063)
    /// Paper white.
    static let paper = Color(red: 0.957, green: 0.937, blue: 0.902)
    /// A surface one step above the ground, for controls and tables.
    static let panel = Color(red: 0.122, green: 0.110, blue: 0.098)
    /// A surface one step above a panel, for a chosen or disabled control.
    static let raised = Color(red: 0.200, green: 0.184, blue: 0.165)

    /// Main text and symbols.
    static let text = paper
    /// Supporting text.
    static let dim = Color(red: 0.62, green: 0.59, blue: 0.55)
    /// Text and symbols on an amber surface.
    static let onAccent = ink
    /// A thin line around a picture or a control.
    static let hairline = paper.opacity(0.18)
    /// A guide line drawn over a picture, such as the grid.
    static let guide = paper.opacity(0.6)
    /// A dark wash over a picture, so a symbol on top stays readable.
    static let scrim = Color.black.opacity(0.45)
    /// Behind a photo that fills the screen. It is pure black, so the screen's own edge and cut-out disappear.
    static let stage = Color.black
    /// The ground behind a readout that sits on a picture. It is nearly solid, so the numbers read on any scene.
    static let plate = ink.opacity(0.82)

    /// How a negative looks: dark where the scene was bright, low in contrast,
    /// and seen through the colour of the film's base.
    enum Negative {
        static let contrast = 0.8

        /// Colour film has an orange base. Black and white film has a faint blue one.
        static func base(colour: Bool) -> (red: Double, green: Double, blue: Double) {
            colour ? (1, 0.60, 0.36) : (0.95, 0.96, 1)
        }
    }

    /// The family's name, as VoiceOver reads it for a film label.
    static func family(_ kind: FilmStock.Kind) -> String {
        switch kind {
        case .colourNegative: return "negative"
        case .colourSlide: return "slide"
        case .cinema: return "cinema"
        case .blackAndWhite: return "mono"
        }
    }

    // MARK: Type

    // Body text uses the system font. Each style follows the phone's text size setting.

    /// A section heading or a button: 17 points, semibold.
    static let heading = Font.system(.headline)
    /// Running text and table rows: 15 points.
    static let body = Font.system(.subheadline)
    /// Notes and captions: 12 points.
    static let caption = Font.system(.caption)
    /// Symbols inside buttons.
    static let icon = Font.system(.body, weight: .medium)

    // Readouts and labels use IBM Plex Mono. These also follow the text size setting.

    /// A capital label, such as a roll's name: 15 points, bold. Pair it with `capsLabel()`.
    static let label = mono(15, .bold, relativeTo: .subheadline)
    /// Meter readings and other numbers: 13 points.
    static let readout = mono(13, .medium, relativeTo: .footnote)
    /// The lens in use, which carries an × sign: 14 points.
    static let selectedLens = mono(14, .bold, relativeTo: .footnote)
    /// Small readouts, such as a unit or an axis: 11 points. Nothing on screen is smaller.
    static let fine = mono(11, .medium, relativeTo: .caption2)
    /// The print under a frame on a contact sheet: 11 points, semibold.
    static let edgePrint = mono(11, .semibold, relativeTo: .caption2)

    /// The weights of IBM Plex Mono that ship with the app.
    enum Weight: String, CaseIterable {
        case medium = "IBMPlexMono-Medium"
        case semibold = "IBMPlexMono-SemiBold"
        case bold = "IBMPlexMono-Bold"
    }

    /// IBM Plex Mono at a fixed size. Use it only for the wordmark and for pictures the app draws.
    static func mono(_ size: CGFloat, _ weight: Weight = .medium) -> Font {
        .custom(weight.rawValue, fixedSize: size)
    }

    /// IBM Plex Mono that grows with the phone's text size setting.
    static func mono(_ size: CGFloat, _ weight: Weight, relativeTo style: Font.TextStyle) -> Font {
        .custom(weight.rawValue, size: size, relativeTo: style)
    }

    /// Loads the bundled fonts. Call once, before the first screen appears.
    static func registerFonts() {
        for weight in Weight.allCases {
            guard let url = Bundle.main.url(forResource: weight.rawValue, withExtension: "ttf") else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }

    // MARK: Layout

    /// Gaps, on a 4 point grid.
    enum Space {
        /// 2 points: between parts of one control.
        static let hair: CGFloat = 2
        /// 4 points.
        static let tight: CGFloat = 4
        /// 8 points.
        static let small: CGFloat = 8
        /// 12 points.
        static let medium: CGFloat = 12
        /// 16 points: the margin at the edge of a screen.
        static let large: CGFloat = 16
        /// 24 points.
        static let wide: CGFloat = 24
        /// 32 points: between sections.
        static let section: CGFloat = 32
    }

    /// Corner radii.
    enum Radius {
        /// 2 points: the smallest marks.
        static let hair: CGFloat = 2
        /// 4 points: marks and bars.
        static let small: CGFloat = 4
        /// 10 points: buttons, chips and thumbnails.
        static let control: CGFloat = 10
        /// 14 points: the viewfinder, tables and other large surfaces.
        static let surface: CGFloat = 14
    }

    /// The smallest size for anything you tap: 44 points each way.
    static let touch: CGFloat = 44
    /// The width the camera's settings ask for: 308 points.
    static let settingsWidth: CGFloat = 308
    /// The height of a small control's mark: 32 points. Its tap area is still 44 points.
    static let compact: CGFloat = 32
    /// The viewfinder has the shape of a photo taken with the phone upright.
    static let frameShape: CGFloat = 3.0 / 4.0

    /// The camera's controls sit in a fixed space, so their text grows only this far.
    static let cameraTextSizes = DynamicTypeSize.xSmall...DynamicTypeSize.xLarge
    /// Other screens scroll, so their text can grow further.
    static let sheetTextSizes = DynamicTypeSize.xSmall...DynamicTypeSize.accessibility1

    /// A rounded rectangle with one of the brand's corner radii.
    static func shape(_ radius: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }

    // MARK: Motion

    /// How long a change takes. Pass nil instead when the phone is set to reduce motion.
    enum Motion {
        /// 0.12 seconds: a control answers a press.
        static let press = Animation.snappy(duration: 0.12)
        /// 0.2 seconds: a change in place, such as a digit or a button that appears.
        static let quick = Animation.snappy(duration: 0.2)
        /// 0.25 seconds: a mark slides to a new choice.
        static let slideTime = 0.25
        static let slide = Animation.snappy(duration: slideTime)
        /// 0.3 seconds, with a little bounce: a pressed control springs back.
        static let spring = Animation.spring(duration: 0.3, bounce: 0.45)
        /// 0.3 seconds: a larger change, such as the next photo or a new size of frame.
        static let move = Animation.snappy(duration: 0.3)
        /// 0.35 seconds: one picture fades into another.
        static let fade = Animation.easeInOut(duration: 0.35)
        /// 0.7 seconds: a negative gives way to the photo, as a print comes up in a tray.
        static let develop = Animation.easeInOut(duration: 0.7)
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

/// The main action on a screen: amber when it can be used, quiet when it cannot.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.heading)
            .foregroundStyle(isEnabled ? Theme.onAccent : Theme.dim)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, Theme.Space.large)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(isEnabled ? Theme.accent : Theme.raised, in: Theme.shape(Theme.Radius.control))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// A small heading in spaced capitals, above a group of facts.
struct SectionLabel: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        // The capitals are a style. VoiceOver is given the words as written, so it never spells them out.
        Text(text)
            .textCase(.uppercase)
            .font(Theme.fine)
            .capsLabel()
            .foregroundStyle(Theme.dim)
            .accessibilityLabel(text)
            .accessibilityAddTraits(.isHeader)
    }
}

/// One fact for a `ReadoutRow`: a small label and a value.
struct Readout: Identifiable {
    let label: String
    let value: String
    /// What VoiceOver says for the value, when the printed form is an abbreviation.
    var spoken: String?

    var id: String { label }
}

/// A row of facts, each a small label over a value, as a camera's data panel shows them.
///
/// When the text is too large for 1 row, each fact takes a line of its own.
struct ReadoutRow: View {
    let facts: [Readout]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: Theme.Space.small) {
                ForEach(facts) { fact in
                    VStack(spacing: Theme.Space.tight) {
                        label(fact)
                        value(fact)
                    }
                    .fixedSize()
                    .frame(maxWidth: .infinity)
                    .accessibilityElement()
                    .accessibilityLabel(spoken(fact))
                }
            }
            VStack(spacing: Theme.Space.small) {
                ForEach(facts) { fact in
                    HStack(alignment: .firstTextBaseline, spacing: Theme.Space.small) {
                        label(fact)
                        Spacer(minLength: Theme.Space.small)
                        value(fact)
                    }
                    .accessibilityElement()
                    .accessibilityLabel(spoken(fact))
                }
            }
            .padding(.horizontal, Theme.Space.small)
        }
        .lineLimit(1)
    }

    private func label(_ fact: Readout) -> some View {
        // The capitals are a style, so the words stay as written for anything that reads them.
        Text(fact.label)
            .textCase(.uppercase)
            .font(Theme.fine)
            .capsLabel()
            .foregroundStyle(Theme.dim)
    }

    private func value(_ fact: Readout) -> some View {
        Text(fact.value)
            .font(Theme.readout)
            .monospacedDigit()
            .foregroundStyle(Theme.text)
            .rolls(on: fact.value)
    }

    private func spoken(_ fact: Readout) -> String {
        "\(fact.label), \(fact.spoken ?? fact.value)"
    }
}

/// The main action where a row has little room, such as beside a heading.
///
/// The button can show its own work. Its amber ground then fills from the left as the work goes.
struct CompactButtonStyle: ButtonStyle {
    /// How much of the button is amber, from 0 to 1.
    var progress: Double = 1
    /// How a change of `progress` moves. Nil changes it at once.
    var fill: Animation?

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let amber = isEnabled ? progress : 0
        let label = configuration.label
            .font(Theme.body.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, Theme.Space.medium)
            .frame(minHeight: Theme.compact)
        return label
            .foregroundStyle(isEnabled ? Theme.text : Theme.dim)
            .background(Theme.raised)
            .overlay {
                // The amber part carries its own dark words, so the words stay readable on both grounds.
                label
                    .foregroundStyle(Theme.onAccent)
                    .background(Theme.accent)
                    .mask {
                        Rectangle()
                            .scaleEffect(x: amber, anchor: .leading)
                            // Set here, so nothing else that happens at the same moment changes how the fill moves.
                            .animation(fill, value: amber)
                    }
                    .accessibilityHidden(true)
            }
            .clipShape(Theme.shape(Theme.Radius.control))
            .animation(Theme.Motion.press) { button in
                button
                    .opacity(configuration.isPressed ? 0.8 : 1)
                    .scaleEffect(configuration.isPressed ? 0.96 : 1)
            }
            // The tap area is 44 points tall. It reaches a little past the row above and below.
            .frame(minHeight: Theme.touch)
            .contentShape(Rectangle())
            .padding(.vertical, (Theme.compact - Theme.touch) / 2)
    }
}

/// Rolls changed digits into place, unless the phone is set to reduce motion.
private struct Rolling<Value: Equatable>: ViewModifier {
    let value: Value
    let transition: ContentTransition
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .contentTransition(reduceMotion ? .identity : transition)
            // Shorter than the gap between 2 meter readings, so changes never queue up.
            .animation(reduceMotion ? nil : Theme.Motion.quick, value: value)
    }
}

extension View {
    /// Rolls the digits that change when `value` changes, as a counter does.
    /// The digits that stay the same do not move.
    func rolls<Value: Equatable>(on value: Value) -> some View {
        modifier(Rolling(value: value, transition: .numericText()))
    }

    /// The same, rolling up when the number rises and down when it falls.
    func rolls(value: Double) -> some View {
        modifier(Rolling(value: value, transition: .numericText(value: value)))
    }

    /// Shows a picture as its negative. See `Theme.Negative`.
    func negative(colour: Bool) -> some View {
        let base = Theme.Negative.base(colour: colour)
        return colorInvert()
            .contrast(Theme.Negative.contrast)
            .colorMultiply(Color(red: base.red, green: base.green, blue: base.blue))
    }

    /// Spaces out a capital label, as the wordmark is spaced.
    func capsLabel() -> some View {
        tracking(1.5)
    }

    /// A dark plate behind a readout that sits on the picture, so it reads on any scene.
    func plate() -> some View {
        background(Theme.plate, in: Theme.shape(Theme.Radius.control))
    }

    /// A symbol button's tap area: at least 44 points each way.
    func touchTarget() -> some View {
        frame(minWidth: Theme.touch, minHeight: Theme.touch)
            .contentShape(Rectangle())
    }

    /// An alert that shows while `message` holds text, and clears the text when it closes.
    func notice(_ title: String, message: Binding<String?>) -> some View {
        alert(title, isPresented: Binding(get: { message.wrappedValue != nil },
                                          set: { if !$0 { message.wrappedValue = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message.wrappedValue ?? "")
        }
    }

    /// An inline title in the brand's text colour.
    func brandTitle(_ title: String) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(title)
                        .font(Theme.heading)
                        .monospacedDigit()
                        .foregroundStyle(Theme.text)
                        // A title with a number in it, such as "Frame 4", rolls to the next number.
                        .rolls(on: title)
                        .accessibilityAddTraits(.isHeader)
                }
            }
    }
}

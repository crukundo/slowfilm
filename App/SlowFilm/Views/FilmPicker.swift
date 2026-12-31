import FilmKit
import SwiftUI

/// The film stocks as a dial that loops. The film in the middle is the chosen one,
/// with 2 smaller films on either side of it.
///
/// On the camera the middle is the shutter. The chosen film fills it as a disc of its own colour,
/// inside a ring of marks that counts the roll's frames. A tap on it takes the photo.
struct FilmPicker: View {
    /// The shutter that the film in the middle becomes.
    struct Shutter {
        /// The dial's scale. It is the one that fits all 5 films between the screen's edges.
        let unit: CGFloat
        /// Frames taken on this roll. Nil where the roll is not known.
        let shots: Int?
        let isBusy: Bool
        let shoot: () -> Void
    }

    let selection: FilmStock
    /// How far the films turn to stay upright, in degrees. Only the camera turns them.
    let turn: Double
    /// Whether each film is chosen as it passes the middle. Turn this off where a choice
    /// is slow to show, and the film the dial comes to rest on is chosen instead.
    let choosesInPassing: Bool
    let shutter: Shutter?
    let onSelect: (FilmStock) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 1 at the standard text size. The dial grows with its labels.
    @ScaledMetric(relativeTo: .caption2) private var textScale: CGFloat = 1
    private var unit: CGFloat { shutter?.unit ?? textScale }
    /// Where the dial stands, counted in films. It runs on past either end of the list.
    @State private var position: Double
    /// The film nearest the middle as the dial is drawn, which lags `position` while the dial turns.
    @State private var shown: Int
    /// Where the dial stood when a finger began to slide it.
    @State private var dragFrom: Double?
    /// A finger is down on the shutter and has not moved away.
    @State private var isPressed = false

    init(selection: FilmStock, turn: Double = 0, choosesInPassing: Bool = true, shutter: Shutter? = nil,
         onSelect: @escaping (FilmStock) -> Void) {
        self.selection = selection
        self.turn = turn
        self.choosesInPassing = choosesInPassing
        self.shutter = shutter
        self.onSelect = onSelect
        let index = Stocks.all.firstIndex { $0.id == selection.id } ?? 0
        _position = State(initialValue: Double(index))
        _shown = State(initialValue: index)
    }

    var body: some View {
        let layout = DialLayout(isShutter: shutter != nil)
        GeometryReader { room in
            ZStack {
                FilmDial(position: position, layout: layout, unit: unit, turn: turn, isPressed: isPressed,
                         spring: spring) { index in
                    shown = Self.wrap(index)
                    if choosesInPassing { choose() }
                }
                ring(layout)
            }
            .frame(width: room.size.width, height: room.size.height)
            .clipped()
            .contentShape(Rectangle())
            .gesture(SidewaysPan(onChange: slide, onEnd: release))
            .gesture(Touch(
                onDown: { point in
                    let x = (point.x - room.size.width / 2) / unit
                    isPressed = shutter?.isBusy == false && abs(x) <= layout.full / 2
                },
                onTap: { point in
                    isPressed = false
                    tap((point.x - room.size.width / 2) / unit)
                },
                onLeave: { isPressed = false }))
            // The first of 3 beats: the finger meets the shutter. The photo and the roll's mark follow.
            .sensoryFeedback(.impact(flexibility: .rigid, intensity: 0.5), trigger: isPressed) { _, pressed in pressed }
        }
        .frame(height: layout.full * unit)
        .onChange(of: selection.id) {
            // The film changed somewhere else. Go to it the short way round.
            guard let index = Stocks.all.firstIndex(where: { $0.id == selection.id }), index != shown else { return }
            let count = Stocks.all.count
            let step = Self.wrap(index - shown)
            go(to: position.rounded() + Double(step > count / 2 ? step - count : step))
        }
        .accessibilityRepresentation { buttons }
    }

    @ViewBuilder
    private func ring(_ layout: DialLayout) -> some View {
        let size = layout.full * unit
        if let shutter {
            RollRing(shots: shutter.shots, width: DialLayout.shutterRing * unit)
                .frame(width: size, height: size)
                .modifier(Turned(degrees: turn))
                // The ring gives a little under the finger. The disc inside it sinks further.
                .scaleEffect(isPressed ? DialLayout.ringDip : 1)
                .animation(spring, value: isPressed)
                .opacity(shutter.isBusy ? 0.5 : 1)
        } else {
            Theme.shape((FilmLabel.corner + DialLayout.ringRoom) * unit)
                .strokeBorder(Theme.text, lineWidth: DialLayout.ring * unit)
                .frame(width: size, height: size)
        }
    }

    /// Down is quick, like a button taking the finger's weight. Up springs back a little past its place.
    private var spring: Animation? {
        reduceMotion ? nil : (isPressed ? Theme.Motion.press : Theme.Motion.spring)
    }

    /// What VoiceOver and Switch Control get: 5 buttons, in the order the films are drawn.
    private var buttons: some View {
        HStack(spacing: 0) {
            ForEach(-DialLayout.shownEachSide...DialLayout.shownEachSide, id: \.self) { offset in
                let stock = Self.stock(at: shown + offset)
                let shoots = offset == 0 && shutter != nil
                Button { offset == 0 ? press() : go(to: position.rounded() + Double(offset)) } label: {
                    Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .disabled(shoots && shutter?.isBusy == true)
                // Short, because VoiceOver reads it for every film. No screen shows it.
                .accessibilityLabel(shoots ? "Take photo" : "\(stock.name), \(Theme.family(stock.kind))")
                .accessibilityValue(shoots ? "On \(stock.name)" : stock.summary)
                .accessibilityAddTraits(offset == 0 ? .isSelected : [])
            }
        }
        .frame(height: DialLayout(isShutter: shutter != nil).full * unit)
    }

    // MARK: Moving

    private func slide(by x: CGFloat) {
        isPressed = false
        let from = dragFrom ?? position
        dragFrom = from
        position = from - x / (DialLayout.travel * unit)
    }

    /// The finger has lifted. `x` is where the slide would end if it carried on.
    private func release(at x: CGFloat) {
        guard let from = dragFrom else { return }
        dragFrom = nil
        // A flick carries the dial on, as far as halfway round.
        let thrown = from - x / (DialLayout.travel * unit)
        let reach = Double(Stocks.all.count / 2)
        go(to: min(max(thrown, position - reach), position + reach).rounded())
    }

    /// A tap, measured from the middle of the dial.
    private func tap(_ x: CGFloat) {
        let layout = DialLayout(isShutter: shutter != nil)
        if abs(x) <= layout.full / 2 {
            press()
        } else if let offset = (1...DialLayout.shownEachSide).first(where: {
            abs(abs(x) - layout.rest($0)) <= DialLayout.near / 2 + DialLayout.tapMargin
        }) {
            go(to: position.rounded() + Double(x < 0 ? -offset : offset))
        }
    }

    private func press() {
        guard let shutter, !shutter.isBusy else { return }
        shutter.shoot()
    }

    private func go(to target: Double) {
        let far = abs(target - position)
        // A longer way takes a little longer, up to twice the time.
        let time = Theme.Motion.slideTime * (1 + min(far / Double(Stocks.all.count / 2), 1))
        withAnimation(reduceMotion ? nil : .snappy(duration: time)) {
            position = target
        } completion: {
            if !choosesInPassing { choose() }
        }
    }

    private func choose() {
        let stock = Stocks.all[shown]
        if stock.id != selection.id { onSelect(stock) }
    }

    private static func wrap(_ index: Int) -> Int {
        let count = Stocks.all.count
        return (index % count + count) % count
    }

    fileprivate static func stock(at index: Int) -> FilmStock { Stocks.all[wrap(index)] }
}

/// A slide to the left or right. One that starts up or down is left to the page under the dial.
private struct SidewaysPan: UIGestureRecognizerRepresentable {
    /// How far the finger has moved.
    let onChange: (CGFloat) -> Void
    /// Where the slide would end, given its speed as the finger lifted.
    let onEnd: (CGFloat) -> Void

    /// How long a flick carries on, in seconds of its speed at the end.
    private static let carry = 0.2

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let x = pan.translation(in: pan.view).x
        switch pan.state {
        case .changed: onChange(x)
        case .ended: onEnd(x + pan.velocity(in: pan.view).x * Self.carry)
        case .cancelled, .failed: onEnd(x)
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let speed = pan.velocity(in: pan.view)
            return abs(speed.x) > abs(speed.y)
        }
    }
}

/// A finger on the dial: down, up where it went down, or away. It shares the touch with a slide
/// and with the page under the dial, so neither waits for it.
private struct Touch: UIGestureRecognizerRepresentable {
    let onDown: (CGPoint) -> Void
    let onTap: (CGPoint) -> Void
    let onLeave: () -> Void

    /// A finger that moves this far has left.
    private static let slop: CGFloat = 10

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let press = UILongPressGestureRecognizer()
        press.minimumPressDuration = 0
        press.delegate = context.coordinator
        return press
    }

    func handleUIGestureRecognizerAction(_ press: UILongPressGestureRecognizer, context: Context) {
        let touch = context.coordinator
        let point = context.converter.localLocation
        switch press.state {
        case .began:
            touch.start = point
            touch.hasLeft = false
            onDown(point)
        case .changed:
            if !touch.hasLeft, hypot(point.x - touch.start.x, point.y - touch.start.y) > Self.slop {
                touch.hasLeft = true
                onLeave()
            }
        case .ended:
            if !touch.hasLeft { onTap(point) }
        case .cancelled, .failed:
            if !touch.hasLeft { onLeave() }
        default:
            break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var start = CGPoint.zero
        var hasLeft = false

        func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}

/// The width of the rows above and below the picture. Their end buttons line up with the dial's 2 outer films.
struct CameraBar: ViewModifier {
    private static let span = DialLayout(isShutter: true).rest(DialLayout.shownEachSide) * 2
    let unit: CGFloat

    init(width: CGFloat, scale: CGFloat) {
        // Larger text grows the dial only until its outer films near the screen's edges.
        let available = width - 2 * Theme.Space.medium - Theme.touch
        unit = min(scale, max(0, available) / Self.span)
    }

    func body(content: Content) -> some View {
        content.frame(width: Self.span * unit + Theme.touch, height: Theme.touch)
    }
}

/// The dial's sizes, in points at the standard text size.
private struct DialLayout {
    let isShutter: Bool

    /// The width of a film beside the middle, and of the films beyond it.
    static let near: CGFloat = 52
    static let far: CGFloat = 48
    /// The space between the middle's ring and the film beside it.
    static let gap: CGFloat = 19
    /// From a film beside the middle to the next one out.
    static let step: CGFloat = 66
    /// How far a finger slides to pass 1 film.
    static let travel: CGFloat = 74
    /// How far outside a side film a tap still counts.
    static let tapMargin: CGFloat = 4
    static let shownEachSide = 2
    /// The films beyond the last one shown are faint. This is how faint, and how soon they are gone.
    static let farFade = 0.24
    static let lastFade = 1.4
    /// A film is a full disc in the middle and its square label again this far out, in films.
    static let discReach = 0.85

    /// The ring around the chosen label, and the room from the label to the ring's outside.
    static let ring: CGFloat = 2
    static let ringRoom: CGFloat = 4
    /// The shutter's ring, the room from the disc to its outside, and how far it dips when pressed.
    static let shutterRing: CGFloat = 6
    static let shutterRoom: CGFloat = 9
    /// How far the disc sinks under a finger, and how far its ring follows.
    static let discDip: CGFloat = 0.92
    static let ringDip: CGFloat = 0.97
    /// The disc in the shutter is larger than a label.
    static let disc: CGFloat = 74

    /// The width of the film in the middle.
    var chosen: CGFloat { isShutter ? Self.disc : FilmLabel.side }
    /// The width of the middle with its ring. It is also the dial's height.
    var full: CGFloat { chosen + (isShutter ? Self.shutterRoom : Self.ringRoom) * 2 }

    /// Where the film a whole number of places from the middle rests.
    func rest(_ places: Int) -> CGFloat {
        full / 2 + Self.gap + Self.near / 2 + Self.step * CGFloat(places - 1)
    }

    /// Where a film sits, how large and how clear, when it is `away` films from the middle.
    func place(_ away: Double) -> (x: CGFloat, scale: CGFloat, opacity: Double) {
        let distance = abs(away)
        let first = min(distance, 1)
        let second = min(max(distance - 1, 0), 1)
        let x = rest(1) * first + Self.step * max(distance - 1, 0)
        let width = chosen - (chosen - Self.near) * first - (Self.near - Self.far) * second
        var opacity = 1 - Self.farFade * second
        if distance > Double(Self.shownEachSide) {
            opacity *= max(0, 1 - (distance - Double(Self.shownEachSide)) * Self.lastFade)
        }
        return (away < 0 ? -x : x, width / FilmLabel.side, opacity)
    }
}

/// The films, drawn for one place on the dial. SwiftUI animates `position`, so every frame of a turn is drawn.
private struct FilmDial: View, Animatable {
    var position: Double
    let layout: DialLayout
    let unit: CGFloat
    let turn: Double
    /// A finger is down on the film in the middle.
    let isPressed: Bool
    let spring: Animation?
    /// Called when another film becomes the nearest to the middle. Its number may run past the list.
    let onPass: (Int) -> Void

    var animatableData: Double {
        get { position }
        set { position = newValue }
    }

    var body: some View {
        let nearest = Int(position.rounded())
        // 1 more film than is shown on either side, so a film is there before it fades in.
        let reach = DialLayout.shownEachSide + 1
        ZStack {
            ForEach(Array(nearest - reach...nearest + reach), id: \.self) { index in
                let away = Double(index) - position
                let place = layout.place(away)
                DialFilm(stock: FilmPicker.stock(at: index),
                         squareness: layout.isShutter ? min(abs(away) / DialLayout.discReach, 1) : 1, unit: unit)
                    .scaleEffect(isPressed && index == nearest ? DialLayout.discDip : 1)
                    .animation(spring, value: isPressed)
                    .modifier(Turned(degrees: turn))
                    .scaleEffect(place.scale)
                    .opacity(place.opacity)
                    .offset(x: place.x * unit)
            }
        }
        .onChange(of: nearest) { _, index in onPass(index) }
    }
}

/// 1 film on the dial. In the shutter it is a disc of its colour. On its way out it becomes its label again.
private struct DialFilm: View {
    let stock: FilmStock
    /// 0 as a disc, 1 as a label.
    let squareness: Double
    let unit: CGFloat

    /// The disc's words, sized for the label's box. The dial enlarges the box to the disc's size.
    private static let nameSize: CGFloat = 12
    private static let speedSize: CGFloat = 11
    /// The widest a name may be, as a share of the disc.
    private static let nameWidth: CGFloat = 0.8

    var body: some View {
        let side = FilmLabel.side * unit
        ZStack {
            if squareness < 1 {
                let style = FilmLabelStyle.of(stock)
                let corner = FilmLabel.corner * unit
                let shape = RoundedRectangle(cornerRadius: side / 2 - (side / 2 - corner) * squareness)
                shape.fill(style.ground)
                    .overlay { if style.outlined { shape.strokeBorder(Theme.hairline, lineWidth: 1) } }
                VStack(spacing: Theme.Space.hair * unit) {
                    Text(stock.shortName.uppercased())
                        .font(Theme.mono(Self.nameSize * unit, .bold))
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: side * Self.nameWidth)
                    Text(stock.speedMark)
                        .font(Theme.mono(Self.speedSize * unit, .medium))
                }
                .lineLimit(1)
                .foregroundStyle(style.text)
                // The words change over halfway out.
                .opacity(max(0, 1 - squareness * 2))
            }
            FilmLabel(stock: stock, scale: unit)
                .opacity(max(0, squareness * 2 - 1))
        }
        .frame(width: side, height: side)
    }
}

/// The shutter's ring: 1 mark for each frame of a roll, starting at the top.
/// When a frame joins the roll its mark winds round to amber, like film advancing.
private struct RollRing: View {
    /// Frames taken. Nil shows a plain ring of marks.
    let shots: Int?
    let width: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The space between 2 marks, as a share of a mark's place.
    private static let space = 0.11

    var body: some View {
        let ring = Circle().inset(by: width / 2)
        ZStack {
            ForEach(0..<Roll.length, id: \.self) { mark in
                let start = (Double(mark) + Self.space / 2) / Double(Roll.length)
                let end = (Double(mark) + 1 - Self.space / 2) / Double(Roll.length)
                // The marks still to come are dim, so the count reads in bright light.
                ring.trim(from: start, to: end)
                    .stroke(Theme.text.opacity(shots == nil ? 1 : 0.4), lineWidth: width)
                ring.trim(from: start, to: mark < shots ?? 0 ? end : start)
                    .stroke(Theme.accent, lineWidth: width)
            }
        }
        .rotationEffect(.degrees(-90))
        .animation(reduceMotion ? nil : Theme.Motion.move, value: shots)
        // The last beat: the frame lands on the roll. The frame that ends a roll lands harder.
        .sensoryFeedback(trigger: shots) { before, now in
            guard let before, let now, now > before || now == 1 else { return nil }
            return now == Roll.length ? .success : .impact(flexibility: .solid, intensity: 0.7)
        }
    }
}

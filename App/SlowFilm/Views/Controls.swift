import FilmKit
import SwiftUI

enum Format {
    static func shutter(_ seconds: Double) -> String {
        guard seconds > 0 else { return "--" }
        if seconds >= 0.4 { return String(format: "%.1f s", seconds) }
        return "1/\(Int((1 / seconds).rounded()))"
    }

    static func aperture(_ value: Double) -> String {
        value > 0 ? String(format: "ƒ%.1f", value) : "ƒ--"
    }

    static func bias(_ stops: Double) -> String {
        abs(stops) < 0.01 ? "0.0" : String(format: "%+.1f", stops)
    }

    /// Zoom as the phone's own camera writes it: 0.5×, 1.2×, 2×.
    /// From 2 up it is a whole number, so a 100 mm lens beside a 24 mm one reads 4×.
    static func zoom(_ times: Double) -> String {
        zoomNumber(times) + "×"
    }

    private static func zoomNumber(_ times: Double) -> String {
        let rounded = times < 2 ? (times * 10).rounded() / 10 : times.rounded()
        return rounded == rounded.rounded() ? "\(Int(rounded))" : String(format: "%.1f", rounded)
    }

    // What VoiceOver says. The printed forms are abbreviations: it reads "1/250" as a sum, and stumbles on "ƒ".

    static func spokenShutter(_ seconds: Double) -> String {
        guard seconds > 0 else { return "no reading" }
        if seconds >= 0.4 { return String(format: "%.1f seconds", seconds) }
        let part = Int((1 / seconds).rounded())
        let ordinal = ordinals.string(from: NSNumber(value: part)) ?? "\(part)th"
        return "a \(ordinal) of a second"
    }

    static func spokenAperture(_ value: Double) -> String {
        value > 0 ? String(format: "f %.1f", value) : "no reading"
    }

    static func spokenZoom(_ times: Double) -> String {
        zoomNumber(times) + " times"
    }

    static func spokenLight(_ ev: Double) -> String {
        String(format: "exposure value %.1f", ev)
    }

    private static let ordinals: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .ordinal
        return formatter
    }()
}

/// The meter's reading, for the photographer who asks for it.
struct MeterReadout: View {
    @Environment(CameraModel.self) private var camera

    var body: some View {
        Group {
            if let reading = camera.reading {
                HStack(spacing: Theme.Space.medium) {
                    Text("ISO \(Int(reading.iso.rounded()))")
                    Text(Format.shutter(reading.shutter))
                    Text(Format.aperture(reading.aperture))
                    Text(String(format: "EV %.1f", reading.ev100)).foregroundStyle(Theme.dim)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Meter")
                .accessibilityValue("ISO \(Int(reading.iso.rounded())), \(Format.spokenShutter(reading.shutter)), "
                    + "\(Format.spokenAperture(reading.aperture)), \(Format.spokenLight(reading.ev100))")
                // The reading changes 4 times a second. This stops VoiceOver from repeating it.
                .accessibilityAddTraits(.updatesFrequently)
            } else {
                Text("Metering").foregroundStyle(Theme.dim)
            }
        }
        .font(Theme.readout)
        .monospacedDigit()
        .foregroundStyle(Theme.text)
        .lineLimit(1)
        // Only the digits that change move, so a steady reading stays still.
        .rolls(on: camera.reading)
        .frame(height: Theme.compact)
    }
}

/// Exposure compensation as a ruler of thirds of a stop. Drag along it, or tap a mark, to set a value.
/// The number beside it resets to 0.
struct ExposureRuler: View {
    @Environment(CameraModel.self) private var camera

    private let steps = CameraModel.exposureThirds
    /// Mark heights: a third of a stop, a whole stop, and the chosen value.
    private let third: CGFloat = 6
    private let stop: CGFloat = 12
    private let chosen: CGFloat = 20

    var body: some View {
        let current = Int((camera.exposureBias * 3).rounded())
        HStack(spacing: Theme.Space.tight) {
            Button { camera.resetExposure() } label: {
                Text(Format.bias(camera.exposureBias))
                    .font(Theme.readout)
                    .monospacedDigit()
                    .foregroundStyle(current == 0 ? Theme.text : Theme.accent)
                    .rolls(value: camera.exposureBias)
                    .upright()
                    .touchTarget()
            }

            GeometryReader { proxy in
                let gap = proxy.size.width / CGFloat(steps.count - 1)
                ZStack {
                    ForEach(steps, id: \.self) { step in
                        Capsule()
                            .fill(step == current ? Theme.accent : (step % 3 == 0 ? Theme.text : Theme.dim))
                            .frame(width: step == current ? 3 : 1.5,
                                   height: step == current ? chosen : (step % 3 == 0 ? stop : third))
                            .position(x: CGFloat(step - steps.lowerBound) * gap, y: proxy.size.height / 2)
                    }
                }
                .animation(Theme.Motion.press, value: current)
                .contentShape(Rectangle().inset(by: -Theme.Space.medium))
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    camera.setExposure(thirds: steps.lowerBound + Int((value.location.x / gap).rounded()))
                })
            }
            .frame(height: Theme.touch)
            .padding(.horizontal, Theme.Space.small)

            // As wide as the number, so 0 on the ruler sits in the middle of the screen.
            Color.clear.frame(width: Theme.touch)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Exposure compensation")
        .accessibilityValue("\(Format.bias(camera.exposureBias)) stops")
        .accessibilityAdjustableAction { direction in
            camera.adjustExposure(thirds: direction == .increment ? 1 : -1)
        }
        .accessibilityAction(named: "Reset to 0") { camera.resetExposure() }
    }
}

/// The lenses, named as the phone's own camera names them, or by focal length in 35 mm terms.
/// Dimmer ones are crops of a real lens.
struct LensPicker: View {
    @Environment(CameraModel.self) private var camera
    @Namespace private var highlight

    var body: some View {
        let inMillimetres = camera.lensesInMillimetres
        HStack(spacing: Theme.Space.hair) {
            // Every choice has the same width, so nothing shifts when the choice changes.
            ForEach(camera.lenses) { lens in
                let selected = lens == camera.lens
                Button { camera.select(lens) } label: {
                    Text(inMillimetres ? "\(lens.focalLength)" : Format.zoom(camera.magnification(of: lens)))
                        .font(Theme.readout)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .foregroundStyle(selected ? Theme.accent : (lens.isCrop ? Theme.dim : Theme.text))
                        .upright()
                        .frame(width: Theme.touch, height: Theme.touch)
                        .background {
                            if selected {
                                // The mark is shorter than the tap area around it.
                                Capsule()
                                    .fill(Theme.panel)
                                    .frame(height: Theme.compact)
                                    .matchedGeometryEffect(id: "selected", in: highlight)
                                    .upright()
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel((inMillimetres ? "\(lens.focalLength) millimetres" : Format.spokenZoom(camera.magnification(of: lens)))
                    + (lens.isCrop ? ", cropped" : ""))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            if inMillimetres {
                Text("mm")
                    .font(Theme.fine)
                    .foregroundStyle(Theme.dim)
                    .upright()
                    .padding(.leading, Theme.Space.tight)
                    .accessibilityHidden(true)
            }
        }
        .animation(Theme.Motion.slide, value: camera.lens)
        .frame(height: Theme.touch)
    }
}

/// A strip of film stocks, each shown as its label.
struct FilmPicker: View {
    let selection: FilmStock
    /// How far the labels turn to stay upright, in degrees. Only the camera turns them.
    var turn: Double = 0
    let onSelect: (FilmStock) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var ring

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                // Each label carries its own margin, so the gap here is small.
                HStack(spacing: Theme.Space.hair) {
                    ForEach(Stocks.all) { stock in
                        let selected = stock.id == selection.id
                        Button { onSelect(stock) } label: {
                            FilmLabel(stock: stock, isChosen: selected, ring: ring)
                                .rotationEffect(.degrees(turn))
                        }
                        .buttonStyle(PressScale())
                        .id(stock.id)
                        // Short, because VoiceOver reads it for all 14 films. No screen shows it.
                        .accessibilityLabel("\(stock.name), \(Theme.family(stock.kind))")
                        .accessibilityValue(stock.summary)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(.horizontal, Theme.Space.small)
                // The ring slides to the chosen label. With reduced motion it moves at once.
                .animation(reduceMotion ? nil : Theme.Motion.slide, value: selection.id)
                .animation(reduceMotion ? nil : Theme.Motion.move, value: turn)
            }
            .onAppear { proxy.scrollTo(selection.id, anchor: .center) }
            .onChange(of: selection.id) { _, id in
                withAnimation(reduceMotion ? nil : Theme.Motion.slide) { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }
}

/// An amber ring with a disc inside it, larger than any other control.
/// It is the only amber control at rest, so the eye finds it first.
struct ShutterButton: View {
    let isBusy: Bool
    let action: () -> Void

    private let ring: CGFloat = 84
    private let disc: CGFloat = 66

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().strokeBorder(Theme.accent, lineWidth: 4).frame(width: ring, height: ring)
                Circle().fill(Theme.text).frame(width: disc, height: disc)
            }
            .opacity(isBusy ? 0.5 : 1)
        }
        .buttonStyle(PressScale())
        .disabled(isBusy)
        .accessibilityLabel("Take photo")
    }
}

/// Keeps a control upright when the phone is turned.
private struct Upright: ViewModifier {
    @Environment(CameraModel.self) private var camera
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .rotationEffect(.degrees(camera.turn))
            .animation(reduceMotion ? nil : Theme.Motion.move, value: camera.turn)
    }
}

extension View {
    /// Turns a small control to face the photographer, whichever way the phone is held.
    func upright() -> some View { modifier(Upright()) }
}

private struct PressScale: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(Theme.Motion.press, value: configuration.isPressed)
    }
}

/// Loads a frame's picture off the main thread, caches it and hands it to the content.
struct FrameImage<Content: View>: View {
    let frame: Frame
    let size: PictureSize
    @ViewBuilder let content: (UIImage?) -> Content
    @Environment(FrameStore.self) private var store
    @State private var image: UIImage?

    var body: some View {
        content(image)
            // Runs again when the frame is developed again.
            .task(id: frame) { await load() }
    }

    private func load() async {
        if let cached = ThumbnailCache.shared.image(frame.id, size: size) {
            image = cached
            return
        }
        let url = store.thumbnailURL(frame)
        let pixels = size.rawValue
        let loaded = await Task.detached(priority: .userInitiated) {
            Darkroom.downsample(url: url, maxPixel: pixels)
        }.value
        // A cancelled load may hold the picture from before the frame was developed again.
        guard let loaded, !Task.isCancelled else { return }
        ThumbnailCache.shared.store(loaded, id: frame.id, size: size)
        image = loaded
    }
}

/// A frame's picture, filling whatever space it is given.
struct FrameThumbnail: View {
    let frame: Frame
    let size: PictureSize

    var body: some View {
        FrameImage(frame: frame, size: size) { image in
            ZStack {
                Theme.panel
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
        }
    }
}

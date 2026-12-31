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

    /// Exposure compensation in stops, with its sign: +0.3, −1.0. The minus is a true minus sign,
    /// as wide as the plus, so the number does not shift.
    static func bias(_ stops: Double) -> String {
        abs(stops) < 0.01 ? "0.0" : String(format: "%+.1f", stops).replacingOccurrences(of: "-", with: "−")
    }

    /// Zoom as the phone's own camera writes it: 0.5, 1.2, 2. From 2 up it is a whole number.
    /// Only the lens in use carries the × sign.
    static func zoom(_ times: Double, selected: Bool) -> String {
        zoomNumber(times) + (selected ? "×" : "")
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
                    Text(String(format: "EV %.1f", reading.ev100))
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Meter")
                .accessibilityValue("ISO \(Int(reading.iso.rounded())), \(Format.spokenShutter(reading.shutter)), "
                    + "\(Format.spokenAperture(reading.aperture)), \(Format.spokenLight(reading.ev100))")
                // The reading changes 4 times a second. This stops VoiceOver from repeating it.
                .accessibilityAddTraits(.updatesFrequently)
            } else {
                Text("Metering")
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
/// The arrow at its end returns it to 0.
struct ExposureRuler: View {
    @Environment(CameraModel.self) private var camera
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let steps = CameraModel.exposureRange
    /// A mark's size: a third of a stop, a whole stop, and the chosen value.
    private let third = CGSize(width: 1.5, height: 6)
    private let stop = CGSize(width: 1.5, height: 12)
    private let chosen = CGSize(width: 3, height: 17)
    /// How near 0 a finger must come, in thirds of a stop, to land on it. Other marks take half
    /// a third. 0 takes more, because it is the value people return to most.
    private let zeroCatch: CGFloat = 0.85

    var body: some View {
        let current = camera.exposureThirds
        let neutral = current == 0
        HStack(spacing: 0) {
            Text(neutral ? "−2" : Format.bias(camera.exposureBias))
                .font(Theme.readout)
                .foregroundStyle(neutral ? Theme.dim : Theme.accent)
                .rolls(value: camera.exposureBias)
                .upright()
                .frame(width: Theme.touch)

            GeometryReader { proxy in
                // The end marks have half a step to spare. The gesture stays clear of reset and focus.
                let gap = proxy.size.width / CGFloat(steps.count)
                ZStack {
                    ForEach(steps, id: \.self) { step in
                        let major = step.isMultiple(of: 3)
                        let size = step == current ? chosen : (major ? stop : third)
                        let active = neutral ? Theme.text : Theme.accent
                        Capsule()
                            .fill(step == current ? active : Theme.dim)
                            .frame(width: size.width, height: size.height)
                            .position(x: (CGFloat(step - steps.lowerBound) + 0.5) * gap, y: proxy.size.height / 2)
                    }
                }
                .animation(reduceMotion ? nil : Theme.Motion.press, value: current)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    guard gap > 0 else { return }
                    let thirds = (value.location.x - proxy.size.width / 2) / gap
                    camera.setExposure(thirds: abs(thirds) < zeroCatch ? 0 : Int(thirds.rounded()))
                })
            }
            .frame(height: Theme.touch)

            // The scale stays fixed when the range labels give way to the value and reset.
            if neutral {
                Text("+2")
                    .font(Theme.readout)
                    .foregroundStyle(Theme.dim)
                    .upright()
                    .touchTarget()
            } else {
                Button { camera.setExposure(thirds: 0) } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(Theme.icon)
                        .foregroundStyle(Theme.accent)
                        .upright()
                        .touchTarget()
                }
                .accessibilityLabel("Reset exposure to 0")
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Exposure compensation")
        .accessibilityValue("\(Format.bias(camera.exposureBias)) stops")
        .accessibilityAdjustableAction { direction in
            camera.setExposure(thirds: current + (direction == .increment ? 1 : -1))
        }
        .accessibilityAction(named: "Reset to 0") { camera.setExposure(thirds: 0) }
    }
}

/// The lenses, named as the phone's own camera names them. Every name has the same tap area,
/// so nothing shifts when the choice changes. Dots under a name show the crops it holds.
struct LensPicker: View {
    @Environment(CameraModel.self) private var camera
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // A name is known by its zoom in tenths. The back and selfie cameras share the names
        // they have in common, so those stay in place when the camera flips.
        let names = camera.lensStops.map { stop in
            LensName(id: Int((camera.magnification(of: stop[0]) * 10).rounded()), stop: stop)
        }
        HStack(spacing: 0) {
            ForEach(names) { name in
                lensButton(name.stop)
                    .transition(reduceMotion ? .identity : .asymmetric(
                        insertion: .scale(scale: 0.8).combined(with: .opacity),
                        removal: .opacity.animation(Theme.Motion.press)))
            }
        }
        .animation(reduceMotion ? nil : Theme.Motion.slide, value: camera.lens)
    }

    private func lensButton(_ stop: [Lens]) -> some View {
        let index = stop.firstIndex { $0 == camera.lens }
        let selected = index != nil
        let lens = stop[index ?? 0]
        let times = camera.magnification(of: lens)
        let label = Format.zoom(times, selected: selected)
        let spoken = Format.spokenZoom(times)
        return Button { camera.select(from: stop) } label: {
            Text(label)
                .font(selected ? Theme.selectedLens : Theme.readout)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .foregroundStyle(selected ? Theme.accent : Theme.text)
                .rolls(on: label)
                .frame(width: Theme.touch, height: Theme.touch)
                .overlay(alignment: .bottom) {
                    // A name with nothing behind it needs no dot. Its colour already says it is chosen.
                    if stop.count > 1 {
                        HStack(spacing: Theme.Space.hair) {
                            ForEach(stop.indices, id: \.self) { i in
                                Circle()
                                    .fill(i == index ? Theme.accent : Theme.dim)
                                    .frame(width: Theme.Space.tight, height: Theme.Space.tight)
                            }
                        }
                        .padding(.bottom, Theme.Space.small)
                    }
                }
                .upright()
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spoken + (lens.isCrop ? ", cropped" : ""))
        .accessibilityHint(selected && stop.count > 1 ? "Select again to cycle through \(stop.count) zoom levels." : "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct LensName: Identifiable {
    let id: Int
    let stop: [Lens]
}

/// Turns a control about its middle. The turn glides, unless the phone is set to reduce motion.
struct Turned: ViewModifier {
    let degrees: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .rotationEffect(.degrees(degrees))
            .animation(reduceMotion ? nil : Theme.Motion.move, value: degrees)
    }
}

/// Keeps a control upright when the phone is turned.
private struct Upright: ViewModifier {
    @Environment(CameraModel.self) private var camera

    func body(content: Content) -> some View {
        content.modifier(Turned(degrees: camera.turn))
    }
}

extension View {
    /// Turns a small control to face the photographer, whichever way the phone is held.
    func upright() -> some View { modifier(Upright()) }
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

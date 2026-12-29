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

    static func spokenLight(_ ev: Double) -> String {
        String(format: "exposure value %.1f", ev)
    }

    private static let ordinals: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .ordinal
        return formatter
    }()
}

/// The meter's reading. Exposure compensation shows beside it only when it is set.
struct MeterBar: View {
    @Environment(CameraModel.self) private var camera
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: Theme.Space.medium) {
            Group {
                if let reading = camera.reading {
                    HStack(spacing: Theme.Space.medium) {
                        Text("ISO \(Int(reading.iso.rounded()))")
                        Text(Format.shutter(reading.shutter))
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Meter")
                    .accessibilityValue("ISO \(Int(reading.iso.rounded())), \(Format.spokenShutter(reading.shutter))")
                    // The reading changes 4 times a second. This stops VoiceOver from repeating it.
                    .accessibilityAddTraits(.updatesFrequently)
                } else {
                    Text("Metering")
                }
            }
            .font(Theme.readout)
            .monospacedDigit()
            .foregroundStyle(Theme.dim)
            .lineLimit(1)
            // Only the digits that change move, so a steady reading stays still.
            .rolls(on: camera.reading)

            if camera.exposureBias != 0 {
                Button { camera.resetExposure() } label: {
                    Text(Format.bias(camera.exposureBias))
                        .font(Theme.readout)
                        .monospacedDigit()
                        .foregroundStyle(Theme.onAccent)
                        .rolls(value: camera.exposureBias)
                        .padding(.horizontal, Theme.Space.small)
                        .padding(.vertical, Theme.Space.tight)
                        .background(Theme.accent, in: Capsule())
                        .touchTarget()
                }
                .transition(.scale(scale: 0.8).combined(with: .opacity))
                .accessibilityLabel("Exposure compensation")
                .accessibilityValue("\(Format.bias(camera.exposureBias)) stops")
                .accessibilityHint("Resets to 0.")
            }
        }
        .animation(reduceMotion ? nil : Theme.Motion.quick, value: camera.exposureBias != 0)
    }
}

/// How many frames of the roll in the camera are taken, as the counter on a film camera shows it.
struct RollCount: View {
    @Environment(FrameStore.self) private var store

    var body: some View {
        Text("\(store.takenOnRoll)/\(Roll.length)")
            .font(Theme.readout)
            .monospacedDigit()
            .foregroundStyle(Theme.dim)
            .rolls(value: Double(store.takenOnRoll))
            .accessibilityLabel("\(store.takenOnRoll) of \(Roll.length) frames taken on this roll")
    }
}

/// Focal lengths in 35 mm terms, in a row over the foot of the viewfinder.
///
/// A real lens and its small crops share a button. Tap 24 again for 28, then 35.
struct LensPicker: View {
    @Environment(CameraModel.self) private var camera
    @Namespace private var highlight

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Lens.buttons(camera.lenses), id: \.first) { steps in
                let chosen = steps.firstIndex { $0 == camera.lens }
                // The button shows the length in use, or its real lens.
                let shown = steps[chosen ?? 0]
                Button { camera.select(steps[chosen.map { ($0 + 1) % steps.count } ?? 0]) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 1) {
                        Text("\(shown.focalLength)").font(Theme.readout).monospacedDigit()
                        if chosen != nil { Text("mm").font(Theme.fine).accessibilityHidden(true) }
                    }
                    .foregroundStyle(chosen == nil ? Theme.text : Theme.accent)
                    .padding(.horizontal, chosen == nil ? 0 : Theme.Space.small)
                    .frame(minWidth: Theme.touch, minHeight: Theme.touch)
                    .background {
                        if chosen != nil {
                            // The mark is shorter than the tap area around it.
                            Capsule()
                                .fill(Theme.raised)
                                .frame(height: Theme.compact)
                                .matchedGeometryEffect(id: "selected", in: highlight)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(shown.focalLength) millimetres" + (shown.isCrop ? ", cropped" : ""))
                .accessibilityHint(steps.count > 1 && chosen != nil ? "Steps to the next crop of this lens." : "")
                .accessibilityAddTraits(chosen == nil ? [] : .isSelected)
            }
        }
        .padding(.horizontal, Theme.Space.tight)
        .background(Theme.scrim, in: Capsule())
        .animation(Theme.Motion.slide, value: camera.lens)
    }
}

/// A dial of film stocks. The film in the middle is the chosen one, so scrolling the dial changes film.
struct FilmPicker: View {
    let selection: FilmStock
    let onSelect: (FilmStock) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .caption2) private var unit: CGFloat = 1
    /// The film in the middle of the dial.
    @State private var centred: String?
    @State private var width: CGFloat = 0
    /// False until the dial has turned to the chosen film for the first time.
    @State private var isSet = false

    /// How strongly a film shows when it is not the chosen one.
    private static let resting = 0.5
    /// How much of the dial fades out at each end.
    private static let fade = 0.16

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            // Each label carries its own margin, so the gap here is small.
            HStack(spacing: Theme.Space.hair) {
                ForEach(Stocks.all) { stock in
                    let chosen = stock.id == selection.id
                    Button { turn(to: stock.id) } label: {
                        FilmLabel(stock: stock).opacity(chosen ? 1 : Self.resting)
                    }
                    .buttonStyle(PressScale())
                    .id(stock.id)
                    // Short, because VoiceOver reads it for all 14 films. The frame screen shows the full note.
                    .accessibilityLabel("\(stock.name), \(Theme.family(stock.kind))")
                    .accessibilityValue(stock.summary)
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
            .scrollTargetLayout()
            .animation(reduceMotion ? nil : Theme.Motion.quick, value: selection.id)
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $centred, anchor: .center)
        // Room at each end, so the first and last films can reach the middle.
        .contentMargins(.horizontal, max((width - FilmLabel.footprint.width * unit) / 2, 0), for: .scrollContent)
        .frame(height: FilmLabel.footprint.height * unit)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: width) {
            // The dial can only turn to the chosen film once it knows its own width.
            guard width > 0, !isSet else { return }
            centred = selection.id
            isSet = true
        }
        .mask {
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: Self.fade),
                                   .init(color: .black, location: 1 - Self.fade), .init(color: .clear, location: 1)],
                           startPoint: .leading, endPoint: .trailing)
        }
        .overlay { FilmLabelRing() }
        .onChange(of: centred) { _, id in
            // Before the dial is set, the film in the middle is only where the dial happens to start.
            if isSet, let id, id != selection.id, let stock = Stocks.find(id) { onSelect(stock) }
        }
        .onChange(of: selection.id) { _, id in turn(to: id) }
    }

    private func turn(to id: String) {
        guard centred != id else { return }
        withAnimation(reduceMotion ? nil : Theme.Motion.slide) { centred = id }
    }
}

/// A ring with a disc inside it, larger than any other control.
struct ShutterButton: View {
    let isBusy: Bool
    let action: () -> Void

    private let ring: CGFloat = 74
    private let disc: CGFloat = 60

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().strokeBorder(Theme.text, lineWidth: 3).frame(width: ring, height: ring)
                Circle().fill(Theme.text).frame(width: disc, height: disc)
            }
            .opacity(isBusy ? 0.5 : 1)
        }
        .buttonStyle(PressScale())
        .disabled(isBusy)
        .accessibilityLabel("Take photo")
    }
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

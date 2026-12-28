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

    /// A finish in words, such as "light leak, white border". Empty when the photo has none.
    static func finish(_ finish: Finish?) -> String {
        guard let finish else { return "" }
        var parts: [String] = []
        if finish.lightLeak { parts.append("light leak") }
        if finish.border != .none { parts.append("\(border(finish.border).lowercased()) border") }
        if finish.dateStamp { parts.append("date stamp") }
        return parts.joined(separator: ", ")
    }

    static func border(_ border: Finish.Border) -> String {
        switch border {
        case .none: return "None"
        case .white: return "White"
        case .black: return "Black"
        }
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

/// The meter's reading, with exposure compensation on the right.
struct MeterBar: View {
    @Environment(CameraModel.self) private var camera

    var body: some View {
        HStack(spacing: 0) {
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
            // A long reading shrinks a little before it pushes the buttons off the screen.
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            // Only the digits that change move, so a steady reading stays still.
            .rolls(on: camera.reading)

            Spacer(minLength: Theme.Space.small)

            HStack(spacing: 0) {
                stepButton("minus", label: "Darker by a third of a stop") { camera.adjustExposure(thirds: -1) }
                Button { camera.resetExposure() } label: {
                    Text(Format.bias(camera.exposureBias))
                        .font(Theme.readout)
                        .monospacedDigit()
                        .foregroundStyle(camera.exposureBias == 0 ? Theme.text : Theme.accent)
                        .rolls(value: camera.exposureBias)
                        .touchTarget()
                }
                .accessibilityLabel("Exposure compensation")
                .accessibilityValue("\(Format.bias(camera.exposureBias)) stops")
                .accessibilityHint("Resets to 0.")
                stepButton("plus", label: "Brighter by a third of a stop") { camera.adjustExposure(thirds: 1) }
            }
            .layoutPriority(1)
        }
        .foregroundStyle(Theme.text)
        .padding(.leading, Theme.Space.large)
        .padding(.trailing, Theme.Space.tight)
        .frame(height: Theme.touch)
    }

    private func stepButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(Theme.icon)
                .imageScale(.small)
                .touchTarget()
        }
        .buttonRepeatBehavior(.enabled)
        .accessibilityLabel(label)
    }
}

/// Focal lengths in 35 mm terms. Dimmer numbers are crops of a real lens.
struct LensPicker: View {
    @Environment(CameraModel.self) private var camera
    @Namespace private var highlight

    var body: some View {
        HStack(spacing: Theme.Space.hair) {
            // Every choice has the same width, so nothing shifts when the choice changes.
            ForEach(camera.lenses) { lens in
                let selected = lens == camera.lens
                Button { camera.select(lens) } label: {
                    Text("\(lens.focalLength)")
                        .font(Theme.readout)
                        .monospacedDigit()
                        .foregroundStyle(selected ? Theme.accent : (lens.isCrop ? Theme.dim : Theme.text))
                        .frame(width: Theme.touch, height: Theme.touch)
                        .background {
                            if selected {
                                // The mark is shorter than the tap area around it.
                                Capsule()
                                    .fill(Theme.panel)
                                    .frame(height: 32)
                                    .matchedGeometryEffect(id: "selected", in: highlight)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(lens.focalLength) millimetres" + (lens.isCrop ? ", cropped" : ""))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Text("mm")
                .font(Theme.fine)
                .foregroundStyle(Theme.dim)
                .padding(.leading, Theme.Space.tight)
                .accessibilityHidden(true)
        }
        .animation(.snappy(duration: 0.28), value: camera.lens)
        .frame(height: Theme.touch)
    }
}

/// A strip of film stocks, each shown as its label.
struct FilmPicker: View {
    let selection: FilmStock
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
                        }
                        .buttonStyle(PressScale())
                        .id(stock.id)
                        // Short, because VoiceOver reads it for all 14 films. The frame screen shows the full note.
                        .accessibilityLabel("\(stock.name), \(Theme.family(stock.kind))")
                        .accessibilityValue(stock.summary)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(.horizontal, Theme.Space.small)
                // The ring slides to the chosen label. With reduced motion it moves at once.
                .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: selection.id)
            }
            .onAppear { proxy.scrollTo(selection.id, anchor: .center) }
            .onChange(of: selection.id) { _, id in
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }
}

struct ShutterButton: View {
    let isBusy: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().strokeBorder(Theme.text, lineWidth: 3).frame(width: 74, height: 74)
                Circle().fill(Theme.text).frame(width: 60, height: 60)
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
            .animation(.snappy(duration: 0.12), value: configuration.isPressed)
    }
}

/// Loads a frame's picture off the main thread, caches it and hands it to the content.
struct FrameImage<Content: View>: View {
    let frame: Frame
    let maxPixel: Int
    /// Cuts a border away. Each size is used either with its border or without, never both.
    var trimsBorder = false
    @ViewBuilder let content: (UIImage?) -> Content
    @Environment(FrameStore.self) private var store
    @State private var image: UIImage?

    var body: some View {
        content(image)
            .task(id: "\(frame.id)-\(frame.stockID)-\(Format.finish(frame.finish))") { await load() }
    }

    private func load() async {
        if let cached = ThumbnailCache.shared.image(frame.id, maxPixel: maxPixel) {
            image = cached
            return
        }
        let url = store.thumbnailURL(frame)
        let id = frame.id
        let maxPixel = maxPixel
        let border = trimsBorder ? frame.finish?.border : nil
        let loaded = await Task.detached(priority: .userInitiated) {
            Darkroom.downsample(url: url, maxPixel: maxPixel).map { Darkroom.trimmed($0, of: border) }
        }.value
        if let loaded {
            ThumbnailCache.shared.store(loaded, id: id, maxPixel: maxPixel)
            image = loaded
        }
    }
}

/// A frame's picture, filling whatever space it is given.
struct FrameThumbnail: View {
    let frame: Frame
    let maxPixel: Int

    var body: some View {
        FrameImage(frame: frame, maxPixel: maxPixel, trimsBorder: true) { image in
            ZStack {
                Theme.panel
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
        }
    }
}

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
}

/// The meter's reading, with exposure compensation on the right.
struct MeterBar: View {
    @Environment(CameraModel.self) private var camera

    var body: some View {
        HStack(spacing: 0) {
            Group {
                if let reading = camera.reading {
                    HStack(spacing: 12) {
                        Text("ISO \(Int(reading.iso.rounded()))")
                        Text(Format.shutter(reading.shutter))
                        Text(Format.aperture(reading.aperture))
                        Text(String(format: "EV %.1f", reading.ev100)).foregroundStyle(Theme.dim)
                    }
                    .accessibilityElement(children: .combine)
                } else {
                    Text("Metering").foregroundStyle(Theme.dim)
                }
            }
            .font(Theme.readout())
            .monospacedDigit()

            Spacer(minLength: 8)

            HStack(spacing: 2) {
                stepButton("minus", label: "Darker by a third of a stop") { camera.adjustExposure(thirds: -1) }
                Button { camera.resetExposure() } label: {
                    Text(Format.bias(camera.exposureBias))
                        .font(Theme.readout())
                        .monospacedDigit()
                        .foregroundStyle(camera.exposureBias == 0 ? Color.white : Theme.accent)
                        .frame(width: 44, height: 36)
                }
                .accessibilityLabel("Exposure compensation \(Format.bias(camera.exposureBias)) stops")
                .accessibilityHint("Tap to reset.")
                stepButton("plus", label: "Brighter by a third of a stop") { camera.adjustExposure(thirds: 1) }
            }
        }
        .foregroundStyle(.white)
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .frame(height: 44)
    }

    private func stepButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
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
        HStack(spacing: 2) {
            // Every choice has the same width, so nothing shifts when the choice changes.
            ForEach(camera.lenses) { lens in
                let selected = lens == camera.lens
                Button { camera.select(lens) } label: {
                    Text("\(lens.focalLength)")
                        .font(Theme.readout(13))
                        .monospacedDigit()
                        .foregroundStyle(selected ? Theme.accent : (lens.isCrop ? Theme.dim : Color.white))
                        .frame(width: 44, height: 32)
                        .background {
                            if selected {
                                Capsule()
                                    .fill(Theme.panel)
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
                .font(Theme.readout(11))
                .foregroundStyle(Theme.dim)
                .padding(.leading, 4)
                .accessibilityHidden(true)
        }
        .animation(.snappy(duration: 0.28), value: camera.lens)
        .frame(height: 40)
    }
}

/// A strip of film stocks.
struct FilmPicker: View {
    let selection: FilmStock
    let onSelect: (FilmStock) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Stocks.all) { stock in
                        let selected = stock.id == selection.id
                        Button { onSelect(stock) } label: {
                            HStack(spacing: 8) {
                                Capsule()
                                    .fill(Theme.colour(for: stock.kind))
                                    .frame(width: 3, height: 26)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(stock.name)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(.white)
                                    Text("ISO \(stock.iso) · \(Theme.label(for: stock.kind))")
                                        .font(Theme.readout(10))
                                        .foregroundStyle(Theme.dim)
                                }
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 48)
                            .background(selected ? Color(white: 0.2) : Theme.panel,
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(selected ? Theme.accent : Color.clear, lineWidth: 1.5)
                            }
                        }
                        .id(stock.id)
                        .accessibilityLabel("\(stock.name), ISO \(stock.iso). \(stock.note)")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 12)
            }
            .onAppear { proxy.scrollTo(selection.id, anchor: .center) }
            .onChange(of: selection.id) { _, id in
                withAnimation(.snappy(duration: 0.25)) { proxy.scrollTo(id, anchor: .center) }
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
                Circle().strokeBorder(Color.white, lineWidth: 3).frame(width: 74, height: 74)
                Circle().fill(Color.white).frame(width: 60, height: 60)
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
    @ViewBuilder let content: (UIImage?) -> Content
    @Environment(FrameStore.self) private var store
    @State private var image: UIImage?

    var body: some View {
        content(image)
            .task(id: "\(frame.id)-\(frame.stockID)") { await load() }
    }

    private func load() async {
        if let cached = ThumbnailCache.shared.image(frame.id, maxPixel: maxPixel) {
            image = cached
            return
        }
        let url = store.thumbnailURL(frame)
        let id = frame.id
        let maxPixel = maxPixel
        let loaded = await Task.detached(priority: .userInitiated) {
            Darkroom.downsample(url: url, maxPixel: maxPixel)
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
        FrameImage(frame: frame, maxPixel: maxPixel) { image in
            ZStack {
                Theme.panel
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
        }
    }
}

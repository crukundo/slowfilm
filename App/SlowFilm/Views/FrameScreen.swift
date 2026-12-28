import FilmKit
import SwiftUI

/// One frame: the photo, how it was taken, and a way to develop it again.
///
/// Swipe the photo to move along the roll. The film labels sit under the photo,
/// so you watch the picture change as you try another stock.
struct FrameScreen: View {
    @Environment(CameraModel.self) private var camera
    @Environment(FrameStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var frameID: UUID
    /// The page the photo strip rests on. It is nil for a moment while the strip moves.
    @State private var pageID: UUID?
    @State private var choice: FilmStock?
    /// The frame developed in the stock being tried. It sits over the saved photo.
    @State private var preview: UIImage?
    /// The stock `preview` was developed in. A new stock is a new picture, so one fades into the other.
    @State private var previewStock: String?
    /// The picture `preview` replaced. It stays underneath during a fade,
    /// so the fade goes from one stock to the next and never dips back to the saved photo.
    @State private var outgoing: UIImage?
    @State private var isWorking = false
    @State private var confirmDelete = false
    @State private var problem: String?
    @State private var savedNote = false

    /// The same upright space a frame has on a contact sheet.
    private let frameShape: CGFloat = 3.0 / 4.0

    /// Set when the screen opens from a contact sheet, so it grows out of the frame's picture there.
    private let zoom: Namespace.ID?
    /// Tells the contact sheet which frame is on show, so it can keep that frame in view.
    private let onShow: (UUID) -> Void

    init(frameID: UUID, zoom: Namespace.ID? = nil, onShow: @escaping (UUID) -> Void = { _ in }) {
        _frameID = State(initialValue: frameID)
        _pageID = State(initialValue: frameID)
        self.zoom = zoom
        self.onShow = onShow
    }

    var body: some View {
        Group {
            if let frame = store.frame(frameID) {
                content(frame)
            } else {
                Theme.ink
            }
        }
        // The screen shrinks back to whichever frame is on show, not only the one that was tapped.
        .zoomDestination(frameID, in: zoom)
    }

    private func content(_ frame: Frame) -> some View {
        let stock = choice ?? frame.stock
        let changed = stock.id != frame.stockID
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                photos(showing: frame, stock: stock)
                readout(frame)
                develop(frame, stock: stock, changed: changed)
                    .padding(.top, Theme.Space.medium)
                details(frame)
                    .padding(.horizontal, Theme.Space.large)
                    .padding(.top, Theme.Space.wide)
            }
            .padding(.bottom, Theme.Space.section)
        }
        .background(Theme.ink)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: changed)
        .brandTitle("Frame \(frame.number ?? 0)")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(role: .destructive) { confirmDelete = true } label: {
                    Image(systemName: "trash")
                }
                .accessibilityLabel("Delete frame")
            }
        }
        .onChange(of: pageID) { _, page in
            guard let page, page != frameID else { return }
            // A different frame: drop anything left from the last one.
            frameID = page
            onShow(page)
            choice = nil
            show(nil, in: nil, fading: false)
            savedNote = false
        }
        .confirmationDialog("Delete this frame's negative?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete negative", role: .destructive) {
                store.delete(frame)
                dismiss()
            }
        } message: {
            Text("Photos already saved to your library stay there.")
        }
        .alert("Something went wrong", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(problem ?? "")
        }
    }

    // MARK: Photos

    /// Every frame side by side, in shooting order. Swipe to move along the roll.
    private func photos(showing frame: Frame, stock: FilmStock) -> some View {
        let frames = store.inOrder
        let place = (frames.firstIndex { $0.id == frame.id } ?? 0) + 1
        return ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(frames) { page in
                    photo(page)
                        .containerRelativeFrame([.horizontal, .vertical])
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $pageID)
        .scrollIndicators(.hidden)
        // The strip takes its height from its width. Each photo fills the strip.
        .aspectRatio(frameShape, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel("Photo \(place) of \(frames.count)")
        .accessibilityValue("Frame \(frame.number ?? 0), \(stock.name)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: step(1)
            case .decrement: step(-1)
            @unknown default: break
            }
        }
    }

    private func photo(_ page: Frame) -> some View {
        let isShown = page.id == frameID
        return Color.clear
            .overlay {
                // A photo taken with the phone on its side keeps its shape and sits in the middle.
                FrameImage(frame: page, maxPixel: 1600) { image in
                    if let image {
                        Image(uiImage: image).resizable().scaledToFit()
                    } else {
                        Theme.panel
                    }
                }
            }
            .overlay {
                if isShown, let outgoing {
                    Image(uiImage: outgoing).resizable().scaledToFit()
                        .transition(.identity)
                }
            }
            .overlay {
                if isShown, let preview {
                    Image(uiImage: preview).resizable().scaledToFit()
                        .id(previewStock)
                        .transition(.opacity)
                }
            }
            .overlay { if isShown, isWorking { ProgressView().tint(Theme.text) } }
    }

    /// Puts a development over the saved photo, or takes it away when `image` is nil.
    private func show(_ image: UIImage?, in stock: FilmStock?, fading: Bool = true) {
        // The picture on show now goes underneath, where it looks the same, then the new one fades in over it.
        // With nothing new to show, the picture on top fades out to the saved photo.
        outgoing = image == nil ? nil : preview
        withAnimation(fading ? .easeInOut(duration: 0.35) : nil) {
            preview = image
            previewStock = stock?.id
        }
    }

    private func step(_ offset: Int) {
        let frames = store.inOrder
        guard let index = frames.firstIndex(where: { $0.id == frameID }),
              frames.indices.contains(index + offset) else { return }
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) { pageID = frames[index + offset].id }
    }

    // MARK: How it was taken

    /// The settings in one row, in the order the camera's meter shows them.
    private func readout(_ frame: Frame) -> some View {
        var facts = [Readout(label: "Lens", value: "\(frame.focalLength) mm", spoken: "\(frame.focalLength) millimetres")]
        if frame.iso > 0, frame.shutter > 0, frame.aperture > 0 {
            let reading = MeterReading(iso: frame.iso, shutter: frame.shutter, aperture: frame.aperture)
            facts += [
                Readout(label: "ISO", value: "\(Int(frame.iso.rounded()))"),
                Readout(label: "Shutter", value: Format.shutter(frame.shutter), spoken: Format.spokenShutter(frame.shutter)),
                Readout(label: "Aperture", value: Format.aperture(frame.aperture), spoken: Format.spokenAperture(frame.aperture)),
                // The scene's brightness as an exposure value.
                Readout(label: "Light", value: String(format: "EV %.1f", reading.ev100 + frame.exposureBias),
                        spoken: Format.spokenLight(reading.ev100 + frame.exposureBias)),
            ]
        }
        return ReadoutRow(facts: facts)
            .padding(.horizontal, Theme.Space.small)
            .padding(.vertical, Theme.Space.small)
            .frame(maxWidth: .infinity)
            .background(Theme.panel)
    }

    // MARK: Developing again

    private func develop(_ frame: Frame, stock: FilmStock, changed: Bool) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.small) {
            // The save button sits beside the heading, close to the labels.
            // The row keeps its height, so the labels never move under your finger.
            HStack(spacing: Theme.Space.small) {
                SectionLabel("Develop again")
                Spacer(minLength: Theme.Space.small)
                if changed {
                    Button("Save to Photos") { save(frame, stock: stock) }
                        .buttonStyle(CompactButtonStyle())
                        .disabled(isWorking)
                        .transition(.opacity)
                } else if savedNote {
                    Label("Saved to Photos", systemImage: "checkmark.circle.fill")
                        .font(Theme.caption)
                        .foregroundStyle(Theme.accent)
                        .transition(.opacity)
                }
            }
            .frame(minHeight: CompactButtonStyle.height)
            .padding(.horizontal, Theme.Space.large)

            FilmPicker(selection: stock) { choose($0, for: frame) }

            VStack(alignment: .leading, spacing: Theme.Space.small) {
                Text(stock.note)
                    .font(Theme.body)
                    .foregroundStyle(Theme.text)
                if changed {
                    Text("Not saved yet. This frame is still \(frame.stock.name).")
                        .font(Theme.caption)
                        .foregroundStyle(Theme.dim)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Theme.Space.large)
        }
    }

    private func choose(_ stock: FilmStock, for frame: Frame) {
        choice = stock
        savedNote = false
        guard stock.id != frame.stockID else {
            show(nil, in: nil)
            return
        }
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                let image = try await camera.preview(frame, stock: stock)
                // Ignore a result the user has already moved on from.
                if choice?.id == stock.id, frameID == frame.id {
                    show(image, in: stock)
                    AccessibilityNotification.Announcement("Showing \(stock.name). Not saved yet.").post()
                }
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    private func save(_ frame: Frame, stock: FilmStock) {
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await camera.redevelop(frame, stock: stock)
                // The picture on show is the one just saved, so it stays. Nothing flickers.
                choice = nil
                savedNote = true
                AccessibilityNotification.Announcement("Saved to Photos as \(stock.name)").post()
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    // MARK: Details

    private func details(_ frame: Frame) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.small) {
            SectionLabel("Details")
            VStack(spacing: 0) {
                row("Taken", frame.date.formatted(date: .abbreviated, time: .shortened))
                // The row above the labels already shows a plain focal length.
                if frame.focalLength != frame.nativeFocalLength || frame.isFront == true {
                    row("Lens", lensText(frame), spoken: lensText(frame, unit: "millimetres"))
                }
                row("Compensation", "\(Format.bias(frame.exposureBias)) stops")
                row("Negative", String(format: "%@ · %.1f MP", frame.negativeKind, frame.megapixels),
                    spoken: String(format: "%@, %.1f megapixels", frame.negativeKind, frame.megapixels), last: true)
            }
            .background(Theme.panel, in: Theme.shape(Theme.Radius.surface))
        }
    }

    private func lensText(_ frame: Frame, unit: String = "mm") -> String {
        var text = "\(frame.focalLength) \(unit)"
        if frame.focalLength != frame.nativeFocalLength { text += ", cropped from \(frame.nativeFocalLength) \(unit)" }
        if frame.isFront == true { text += ", selfie camera" }
        return text
    }

    /// `spoken` is what VoiceOver says for the value, when the printed form is an abbreviation.
    private func row(_ label: String, _ value: String, spoken: String? = nil, last: Bool = false) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(label).foregroundStyle(Theme.dim)
                Spacer(minLength: Theme.Space.large)
                Text(value).foregroundStyle(Theme.text).multilineTextAlignment(.trailing)
            }
            .font(Theme.body)
            .monospacedDigit()
            .padding(.horizontal, Theme.Space.medium)
            .padding(.vertical, Theme.Space.medium)
            if !last { Theme.hairline.frame(height: 1).padding(.leading, Theme.Space.medium) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label), \(spoken ?? value)")
    }
}

extension View {
    /// Marks the picture that a frame's screen grows out of. Before iOS 18 this does nothing.
    @ViewBuilder
    func zoomSource(_ id: UUID, in namespace: Namespace.ID?) -> some View {
        if #available(iOS 18, *), let namespace {
            matchedTransitionSource(id: id, in: namespace)
        } else {
            self
        }
    }

    /// Opens this screen by growing it out of its source, and closes it by shrinking it back.
    /// Before iOS 18 the screen slides in as usual.
    @ViewBuilder
    func zoomDestination(_ id: UUID, in namespace: Namespace.ID?) -> some View {
        if #available(iOS 18, *), let namespace {
            navigationTransition(.zoom(sourceID: id, in: namespace))
        } else {
            self
        }
    }
}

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
    /// True while the photo fills the screen. The strip is then in the cover, not on this screen.
    @State private var fullScreen = false
    @State private var choice: FilmStock?
    /// The frame developed in the stock being tried. It sits over the saved photo.
    @State private var preview: UIImage?
    /// The stock `preview` was developed in. A new stock is a new picture, so one fades into the other.
    @State private var previewStock: String?
    /// The picture `preview` replaced. It stays underneath during a fade,
    /// so the fade goes from one stock to the next and never dips back to the saved photo.
    @State private var outgoing: UIImage?
    /// True while a preview is being made.
    @State private var isWorking = false
    /// True while the full-size photo develops for the share sheet.
    @State private var isSharing = false
    /// The file the share sheet is showing.
    @State private var shareFile: URL?
    @State private var confirmDelete = false
    @State private var problem: String?
    @State private var saveStage = SaveStage.ready
    /// How far the save button has filled, from 0 to 1.
    @State private var saveProgress = 0.0
    /// True while the full-size photo develops. The picture on show is seen as its negative.
    @State private var showsNegative = false

    private enum SaveStage {
        case ready
        /// The darkroom is developing the full-size photo.
        case working
        case saved
    }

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
        .onChange(of: sideways, initial: true) { _, turned in
            if turned, canExpand { fullScreen = true }
        }
        .fullScreenCover(isPresented: $fullScreen) {
            if let frame = store.frame(frameID) {
                fullScreenPhotos(frame)
            }
        }
    }

    private func content(_ frame: Frame) -> some View {
        let stock = choice ?? frame.stock
        let changed = stock.id != frame.stockID
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Group {
                    // Only 1 strip is on screen at a time. 2 strips would both steer `pageID`,
                    // and the one out of sight would fall behind the one in use.
                    if fullScreen {
                        photo(frame)
                    } else {
                        photos(showing: frame, stock: stock, expanded: false)
                    }
                }
                // The strip takes the shape of the photo on show, so a photo taken sideways leaves no empty bands.
                .aspectRatio(aspectRatio(of: frame), contentMode: .fit)
                .animation(reduceMotion ? nil : Theme.Motion.move, value: aspectRatio(of: frame))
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
        .animation(reduceMotion ? nil : Theme.Motion.quick, value: changed)
        .brandTitle("Frame \(frame.number ?? 0)")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if isSharing {
                    ProgressView().tint(Theme.text)
                } else {
                    Button { share(frame, stock: stock) } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .disabled(saveStage == .working || isWorking)
                    .accessibilityLabel("Share photo")
                }
                Button(role: .destructive) { confirmDelete = true } label: {
                    Image(systemName: "trash")
                }
                .disabled(saveStage == .working || isSharing)
                .accessibilityLabel("Delete frame")
            }
        }
        .onChange(of: saveStage) { _, stage in
            // These start once the empty button and the hidden negative are on screen, so both have a start to move from.
            guard stage == .working, !reduceMotion else { return }
            showsNegative = true
            saveProgress = Self.unfinished
        }
        .confirmationDialog("Delete this frame's negative?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete negative", role: .destructive) {
                store.delete(frame)
                dismiss()
            }
        } message: {
            Text("Photos already saved to your library stay there.")
        }
        .notice("Something went wrong", message: $problem)
        .shareSheet(file: $shareFile)
    }

    // MARK: Photos

    /// The photo's width over its height. A frame with no size on record takes the camera's shape.
    private func aspectRatio(of frame: Frame) -> CGFloat {
        guard frame.pixelWidth > 0, frame.pixelHeight > 0 else { return Theme.frameShape }
        return CGFloat(frame.pixelWidth) / CGFloat(frame.pixelHeight)
    }

    /// True when the phone is held on its side.
    private var sideways: Bool { !Int((camera.turn / 90).rounded()).isMultiple(of: 2) }

    /// False while something else has the screen: a save, the share sheet or a message.
    private var canExpand: Bool {
        saveStage != .working && !isSharing && shareFile == nil && !confirmDelete && problem == nil
    }

    /// The photo strip alone, filling the screen. The app stays upright, so the strip turns with
    /// the phone. The photo and the direction of a swipe then both follow the photographer.
    private func fullScreenPhotos(_ frame: Frame) -> some View {
        GeometryReader { room in
            let size = room.size
            photos(showing: frame, stock: choice ?? frame.stock, expanded: true)
                .frame(width: sideways ? size.height : size.width, height: sideways ? size.width : size.height)
                .rotationEffect(.degrees(camera.turn))
                .position(x: size.width / 2, y: size.height / 2)
        }
        .background(Theme.stage)
        .ignoresSafeArea()
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onChange(of: sideways) { _, turned in
            if !turned { closeFullScreen() }
        }
        // VoiceOver stays on the photo, not on the screens underneath.
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { closeFullScreen() }
    }

    private func toggleFullScreen() {
        if fullScreen {
            closeFullScreen()
        } else if canExpand {
            fullScreen = true
        }
    }

    private func closeFullScreen() {
        // The strip on this screen is made again at `pageID`, which is empty while a swipe is under way.
        pageID = frameID
        fullScreen = false
    }

    /// Every frame side by side, in shooting order. Swipe to move along the roll.
    private func photos(showing frame: Frame, stock: FilmStock, expanded: Bool) -> some View {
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
        .scrollDisabled(saveStage == .working)
        .onChange(of: pageID) { _, page in
            guard let page, page != frameID else { return }
            // A different frame: drop anything left from the last one.
            frameID = page
            onShow(page)
            choice = nil
            show(nil, in: nil, fading: false)
            saveStage = .ready
        }
        .contentShape(Rectangle())
        .onTapGesture { toggleFullScreen() }
        .accessibilityElement()
        .accessibilityLabel("Photo \(place) of \(frames.count)")
        .accessibilityValue("Frame \(frame.number ?? 0), \(stock.name)")
        .accessibilityHint(expanded ? "Closes full screen." : "Shows the photo full screen.")
        .accessibilityAction { toggleFullScreen() }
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
                FrameImage(frame: page, size: .full) { image in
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
            .overlay {
                // The picture on show as its negative, while the full-size photo develops.
                if isShown, saveStage != .ready, let preview {
                    Image(uiImage: preview).resizable().scaledToFit()
                        .negative(colour: (choice ?? page.stock).kind != .blackAndWhite)
                        .opacity(showsNegative ? 1 : 0)
                        .animation(showsNegative ? Theme.Motion.fade : Theme.Motion.develop, value: showsNegative)
                }
            }
            .overlay { if isShown, isWorking { ProgressView().tint(Theme.text) } }
    }

    /// Puts a development over the saved photo, or takes it away when `image` is nil.
    private func show(_ image: UIImage?, in stock: FilmStock?, fading: Bool = true) {
        // The picture on show now goes underneath, where it looks the same, then the new one fades in over it.
        // With nothing new to show, the picture on top fades out to the saved photo.
        outgoing = image == nil ? nil : preview
        withAnimation(fading ? Theme.Motion.fade : nil) {
            preview = image
            previewStock = stock?.id
        }
    }

    private func step(_ offset: Int) {
        let frames = store.inOrder
        guard saveStage != .working, let index = frames.firstIndex(where: { $0.id == frameID }),
              frames.indices.contains(index + offset) else { return }
        withAnimation(reduceMotion ? nil : Theme.Motion.move) { pageID = frames[index + offset].id }
    }

    // MARK: How it was taken

    /// The settings in one row, in the order the camera's meter shows them.
    private func readout(_ frame: Frame) -> some View {
        var facts = [Readout(label: "Lens", value: "\(frame.focalLength) mm", spoken: "\(frame.focalLength) millimetres")]
        if frame.iso > 0, frame.shutter > 0, frame.aperture > 0 {
            // The scene's brightness as an exposure value.
            let light = MeterReading(iso: frame.iso, shutter: frame.shutter, aperture: frame.aperture).ev100
                + frame.exposureBias
            facts += [
                Readout(label: "ISO", value: "\(Int(frame.iso.rounded()))"),
                Readout(label: "Shutter", value: Format.shutter(frame.shutter), spoken: Format.spokenShutter(frame.shutter)),
                Readout(label: "Aperture", value: Format.aperture(frame.aperture), spoken: Format.spokenAperture(frame.aperture)),
                Readout(label: "Light", value: String(format: "EV %.1f", light), spoken: Format.spokenLight(light)),
            ]
        }
        return ReadoutRow(facts: facts)
            .padding(Theme.Space.small)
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
                if saveStage == .saved {
                    SavedMark()
                        .transition(.opacity)
                } else if changed || saveStage == .working {
                    // The frame takes its new stock before the button has finished, so the stage keeps the button here.
                    Button { save(frame, stock: stock) } label: {
                        // The hidden words keep the button's width while it says what it is doing.
                        ZStack {
                            Text("Save to Photos").hidden()
                            Text(saveStage == .working ? "Developing" : "Save to Photos")
                        }
                        // The words change at once. Releasing a button is animated, and would blur one into the other.
                        .animation(nil, value: saveStage)
                    }
                    .buttonStyle(CompactButtonStyle(progress: saveStage == .working ? saveProgress : 1, fill: saveFill))
                    .disabled(isWorking)
                    .allowsHitTesting(saveStage == .ready)
                    .transition(.opacity)
                }
            }
            .frame(minHeight: Theme.compact)
            .padding(.horizontal, Theme.Space.large)

            // A changed film takes a moment to develop, so only the film the dial rests on is shown.
            FilmPicker(selection: stock, choosesInPassing: false) { choose($0, for: frame) }
                .allowsHitTesting(saveStage != .working)

            // The photo above shows the film's look, so no words describe it here.
            if changed {
                Text("Not saved yet. This frame is still \(frame.stock.name).")
                    .font(Theme.caption)
                    .foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Theme.Space.large)
            }
        }
    }

    /// How far the save button fills while the darkroom works. The rest fills when the work ends.
    private static let unfinished = 0.9

    /// How the save button's fill moves to where it is going.
    private var saveFill: Animation? {
        guard saveStage == .working else { return nil }
        switch saveProgress {
        // The button empties at once when the work starts.
        case 0: return nil
        // The darkroom does not say how far it has got. The button fills half way in the first
        // half second, then slows for up to 6 seconds.
        case Self.unfinished: return .timingCurve(0.1, 0.8, 0.2, 1, duration: 6)
        default: return Theme.Motion.quick
        }
    }

    private func choose(_ stock: FilmStock, for frame: Frame) {
        choice = stock
        saveStage = .ready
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

    /// Develops the full-size photo and saves it.
    ///
    /// The picture turns to its negative while the darkroom works, and the button fills.
    /// Then the negative gives way to the photo and a tick is drawn. See the change of `saveStage` above.
    private func save(_ frame: Frame, stock: FilmStock) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        saveProgress = 0
        saveStage = .working
        Task {
            let started = ContinuousClock.now
            do {
                try await camera.redevelop(frame, stock: stock)
            } catch {
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                showsNegative = false
                saveStage = .ready
                problem = error.localizedDescription
                return
            }
            if !reduceMotion {
                // A fast darkroom still leaves the negative on show for a moment, so the eye sees it.
                try? await Task.sleep(until: started + .seconds(0.9), clock: .continuous)
                saveProgress = 1
                try? await Task.sleep(for: .seconds(0.2))
            }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            // The picture on show is the one just saved, so it stays underneath.
            choice = nil
            showsNegative = false
            withAnimation(reduceMotion ? nil : Theme.Motion.quick) { saveStage = .saved }
            AccessibilityNotification.Announcement("Saved to Photos as \(stock.name)").post()
        }
    }

    /// Develops the photo on show at full size and hands it to the share sheet.
    /// A stock being tried is shared as shown. The frame itself does not change.
    private func share(_ frame: Frame, stock: FilmStock) {
        isSharing = true
        Task {
            defer { isSharing = false }
            do {
                shareFile = try await camera.shareFile(frame, stock: stock)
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
                if frame.flash == true { row("Flash", "Fired") }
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
            .padding(Theme.Space.medium)
            if !last { Theme.hairline.frame(height: 1).padding(.leading, Theme.Space.medium) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label), \(spoken ?? value)")
    }
}

/// Says the frame was saved. The tick draws itself in.
private struct SavedMark: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .caption) private var size: CGFloat = 12
    @State private var drawn = false

    var body: some View {
        HStack(spacing: Theme.Space.tight) {
            Tick()
                .trim(from: 0, to: drawn ? 1 : 0)
                .stroke(Theme.accent, style: StrokeStyle(lineWidth: size / 6, lineCap: .round, lineJoin: .round))
                .frame(width: size, height: size)
            Text("Saved to Photos")
                .font(Theme.caption)
                .foregroundStyle(Theme.accent)
        }
        .accessibilityElement(children: .combine)
        .onAppear {
            // It waits for the button to fade away first.
            withAnimation(reduceMotion ? nil : Theme.Motion.move.delay(0.15)) { drawn = true }
        }
    }
}

private struct Tick: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.08, y: rect.minY + rect.height * 0.55))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.38, y: rect.minY + rect.height * 0.85))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.92, y: rect.minY + rect.height * 0.18))
        return path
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

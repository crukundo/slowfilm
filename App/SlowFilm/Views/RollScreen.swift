import FilmKit
import SwiftUI

private enum Sheet {
    /// Frames across when the whole roll shows: 6 rows of 6, like a printed sheet.
    static let wholeRoll = 6
    /// Frames across when you look closer.
    static let larger = 3
    /// Every frame sits in an upright 3 by 4 space, the shape of a photo taken with the phone upright.
    static let frameShape: CGFloat = 3.0 / 4.0
}

/// A small tab in the colour of a stock's label.
private struct StockSwatch: View {
    let stock: FilmStock
    var size = CGSize(width: 12, height: 8)

    var body: some View {
        // The thin line keeps a dark label's colour visible on the dark screen.
        Theme.shape(2)
            .fill(FilmLabelStyle.of(stock).ground)
            .overlay { Theme.shape(2).strokeBorder(Theme.hairline, lineWidth: 1) }
            .frame(width: size.width, height: size.height)
            .accessibilityHidden(true)
    }
}

/// One frame as it appears on a contact sheet: the whole picture, uncropped,
/// with its number and stock printed underneath.
private struct SheetCell: View {
    let frame: Frame
    let image: UIImage?
    /// The stock's name is printed when the frame is wide enough for it.
    var showsName = true
    var font = Theme.edgePrint
    /// Set on a contact sheet, so the frame's screen can grow out of this picture.
    var zoom: Namespace.ID?
    /// Set while a finished roll develops. True shows the negative, false fades it away. Nil at other times.
    var showsNegative: Bool?
    /// How long this frame waits before it develops, so the roll develops as a wave.
    var developDelay = 0.0

    var body: some View {
        VStack(spacing: Theme.Space.tight) {
            Color.clear
                .aspectRatio(Sheet.frameShape, contentMode: .fit)
                .overlay {
                    if let image {
                        // A photo taken with the phone on its side keeps its shape and sits in the middle.
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .overlay {
                                if let showsNegative {
                                    negative(of: image)
                                        .opacity(showsNegative ? 1 : 0)
                                        .animation(.easeInOut(duration: 0.7).delay(developDelay), value: showsNegative)
                                }
                            }
                    } else {
                        Theme.panel
                    }
                }
                .zoomSource(frame.id, in: zoom)

            HStack(spacing: Theme.Space.tight) {
                Text(String(format: "%02d", frame.number ?? 0))
                    .fixedSize()
                Spacer(minLength: 0)
                if showsName {
                    Text(frame.stock.name.uppercased())
                        .minimumScaleFactor(0.75)
                }
                StockSwatch(stock: frame.stock)
            }
            .font(font)
            .lineLimit(1)
            .foregroundStyle(Theme.accent)
        }
    }

    /// The picture as a negative: dark where the scene was bright, and low in contrast.
    /// Colour stocks have an orange base. It matches the negative a new photo shows on the camera screen.
    private func negative(of image: UIImage) -> some View {
        let colour = frame.stock.kind != .blackAndWhite
        return Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .colorInvert()
            .contrast(0.8)
            .colorMultiply(colour ? Color(red: 1, green: 0.60, blue: 0.36) : Color(red: 0.95, green: 0.96, blue: 1))
    }
}

/// A frame on the roll that has no photo: not yet taken, or deleted.
private struct EmptySlot: View {
    var body: some View {
        VStack(spacing: Theme.Space.tight) {
            Theme.shape(Theme.Radius.small)
                .strokeBorder(Theme.hairline, lineWidth: 1)
                .aspectRatio(Sheet.frameShape, contentMode: .fit)
            // Keeps the row as tall as a row of photos.
            Text("00")
                .font(Theme.edgePrint)
                .lineLimit(1)
                .hidden()
        }
        .accessibilityHidden(true)
    }
}

/// Every roll as a contact sheet, newest first.
///
/// A contact sheet shows a whole roll at once, so you can compare frames and see your habits.
/// Pinch out, or use the magnifier, to look closer.
struct ContactSheetScreen: View {
    @Environment(FrameStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("sheetLargerFrames") private var largerFrames = false
    @State private var exportNote: String?
    /// Ties each frame on the sheet to its own screen, so one grows out of the other.
    @Namespace private var zoom
    /// The frame last shown on the frame screen, which may not be the one that was tapped.
    @State private var lastViewed: UUID?
    /// A roll that has just been finished. Its frames start as negatives and develop as a wave.
    @State private var momentRoll: Int?
    @State private var momentDeveloped = false
    /// The moment shows the whole roll, whichever size was last chosen.
    @State private var wholeRollForMoment = false

    /// Whether the sheets show larger frames now.
    private var showsLarger: Bool { largerFrames && !wholeRollForMoment }

    var body: some View {
        NavigationStack {
            Group {
                if store.frames.isEmpty {
                    ContentUnavailableView("No frames yet", systemImage: "film",
                                           description: Text("Take a photo and it appears here."))
                } else {
                    ScrollViewReader { sheet in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: Theme.Space.section) {
                                ForEach(store.rolls) { roll in
                                    RollSection(roll: roll, largerFrames: showsLarger, zoom: zoom,
                                                showsNegatives: roll.index == momentRoll ? !momentDeveloped : nil) {
                                        exportNote = $0
                                    }
                                }
                            }
                            .padding(.horizontal, Theme.Space.medium)
                            .padding(.vertical, Theme.Space.large)
                        }
                        // The pinch comes first, so 2 fingers on the sheet never open a frame.
                        .highPriorityGesture(
                            MagnifyGesture().onEnded { pinch in
                                if pinch.magnification > 1.2 { show(larger: true) }
                                if pinch.magnification < 0.83 { show(larger: false) }
                            }
                        )
                        .onAppear {
                            // Set before the first frame is drawn, so the roll opens as negatives.
                            guard let roll = store.finishedRoll else { return }
                            store.markFinishedRollSeen()
                            guard store.rolls.contains(where: { $0.index == roll }) else { return }
                            momentRoll = roll
                            wholeRollForMoment = true
                        }
                        .task {
                            guard let roll = momentRoll else { return }
                            sheet.scrollTo(roll, anchor: .top)
                            // Time for the sheet to rise and the negatives to be seen.
                            try? await Task.sleep(for: .seconds(1.1))
                            UINotificationFeedbackGenerator().notificationOccurred(.success)
                            momentDeveloped = true
                            // Long enough for the last frame of the wave to finish.
                            try? await Task.sleep(for: .seconds(2.5))
                            momentRoll = nil
                        }
                        .onChange(of: lastViewed) { _, frame in
                            // Keep that frame on the sheet in view, so its screen has somewhere to shrink back to.
                            if let frame { sheet.scrollTo(frame, anchor: .center) }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.ink)
            .brandTitle("Contact sheets")
            .navigationDestination(for: UUID.self) { frame in
                FrameScreen(frameID: frame, zoom: zoom) { lastViewed = $0 }
            }
            .toolbar {
                if !store.frames.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { show(larger: !showsLarger) } label: {
                            Image(systemName: showsLarger ? "minus.magnifyingglass" : "plus.magnifyingglass")
                        }
                        .accessibilityLabel(showsLarger ? "Show the whole roll" : "Show larger frames")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .alert("Contact sheet", isPresented: Binding(get: { exportNote != nil }, set: { if !$0 { exportNote = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(exportNote ?? "")
            }
        }
        .preferredColorScheme(.dark)
        .dynamicTypeSize(Theme.sheetTextSizes)
    }

    private func show(larger: Bool) {
        guard larger != showsLarger else { return }
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) {
            largerFrames = larger
            wholeRollForMoment = false
        }
    }
}

private struct RollSection: View {
    let roll: Roll
    let largerFrames: Bool
    let zoom: Namespace.ID
    /// Set while this roll's finished moment plays. True shows negatives, false develops them.
    var showsNegatives: Bool?
    let report: (String) -> Void
    @Environment(FrameStore.self) private var store
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isExporting = false

    private var columns: [GridItem] {
        // Large text needs a wider frame, so the stock's name still fits under it.
        let larger = textSize >= .xxLarge ? Sheet.larger - 1 : Sheet.larger
        let count = largerFrames ? larger : Sheet.wholeRoll
        return Array(repeating: GridItem(.flexible(), spacing: largerFrames ? Theme.Space.small : 6), count: count)
    }

    /// Each frame by its place on the roll, counted from 0.
    private var places: [Int: Frame] {
        Dictionary(roll.frames.map { ((($0.number ?? 1) - 1) % Roll.length, $0) }, uniquingKeysWith: { first, _ in first })
    }

    var body: some View {
        let places = places
        // The whole roll shows all 36 places, so you see how much of the roll is left.
        // The larger view shows only the photos.
        let shown = largerFrames ? places.keys.sorted() : Array(0..<Roll.length)

        VStack(alignment: .leading, spacing: Theme.Space.small) {
            HStack(alignment: .firstTextBaseline) {
                HStack(alignment: .firstTextBaseline) {
                    Text(String(format: "ROLL %02d", roll.index))
                        .font(Theme.label)
                        .capsLabel()
                        .foregroundStyle(Theme.text)
                    Text("\(roll.frames.count) of \(Roll.length)")
                        .font(Theme.readout)
                        .foregroundStyle(Theme.dim)
                }
                // A heading, so VoiceOver can jump from roll to roll.
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Roll \(roll.index), \(roll.frames.count) of \(Roll.length) frames")
                .accessibilityAddTraits(.isHeader)
                Spacer()
                if isExporting {
                    ProgressView()
                        .tint(Theme.text)
                        .touchTarget()
                } else {
                    Button(action: export) {
                        Image(systemName: "square.and.arrow.down")
                            .font(Theme.icon)
                            .touchTarget()
                    }
                    .accessibilityLabel(String(format: "Save roll %d to Photos as one picture", roll.index))
                }
            }

            Text(summary)
                .font(Theme.caption)
                .foregroundStyle(Theme.dim)
                .fixedSize(horizontal: false, vertical: true)

            LazyVGrid(columns: columns, spacing: Theme.Space.medium) {
                ForEach(shown, id: \.self) { place in
                    if let frame = places[place] {
                        NavigationLink(value: frame.id) {
                            FrameImage(frame: frame, maxPixel: 480, trimsBorder: true) {
                                SheetCell(frame: frame, image: $0, showsName: largerFrames, zoom: zoom,
                                          showsNegative: showsNegatives, developDelay: delay(for: place))
                            }
                        }
                        .buttonStyle(.plain)
                        .id(frame.id)
                        .accessibilityLabel(label(for: frame))
                    } else {
                        EmptySlot()
                    }
                }
            }
        }
    }

    private var summary: String {
        var parts: [String] = []
        if let first = roll.frames.first?.date, let last = roll.frames.last?.date {
            let start = first.formatted(.dateTime.day().month(.wide).year())
            let end = last.formatted(.dateTime.day().month(.wide).year())
            parts.append(start == end ? start : "\(start) to \(end)")
        }
        if !roll.habits.isEmpty { parts.append("mostly \(roll.habits)") }
        return parts.joined(separator: " · ")
    }

    /// The wave runs from the top left corner of the sheet to the bottom right.
    /// With reduced motion every frame develops together.
    private func delay(for place: Int) -> Double {
        guard !reduceMotion else { return 0 }
        let row = place / Sheet.wholeRoll
        let column = place % Sheet.wholeRoll
        return Double(row + column) * 0.09
    }

    private func label(for frame: Frame) -> String {
        "Frame \(frame.number ?? 0), \(frame.stock.name), \(frame.focalLength) millimetres"
    }

    /// Draws the roll as one picture and saves it to Photos.
    private func export() {
        isExporting = true
        let frames = roll.frames
        let urls = frames.map { ($0.id, store.thumbnailURL($0), $0.finish?.border) }
        Task {
            defer { isExporting = false }
            let images = await Task.detached(priority: .userInitiated) {
                var loaded: [UUID: UIImage] = [:]
                for (id, url, border) in urls {
                    loaded[id] = Darkroom.downsample(url: url, maxPixel: 600).map { Darkroom.trimmed($0, of: border) }
                }
                return loaded
            }.value

            let renderer = ImageRenderer(content: SheetPrint(roll: roll, summary: summary, images: images))
            renderer.scale = 2
            guard let image = renderer.uiImage, let data = image.jpegData(compressionQuality: 0.9) else {
                report("The sheet could not be drawn.")
                return
            }
            do {
                try await PhotoLibrary.save(data)
                report(String(format: "Roll %02d was saved to Photos.", roll.index))
            } catch {
                report(error.localizedDescription)
            }
        }
    }
}

/// The contact sheet as a single picture: 6 frames across, like a real sheet.
///
/// This is a picture, not a screen. Its sizes are fixed so every saved sheet matches.
private struct SheetPrint: View {
    let roll: Roll
    let summary: String
    let images: [UUID: UIImage]

    private let columns = Array(repeating: GridItem(.fixed(190), spacing: 10), count: Sheet.wholeRoll)

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text(String(format: "ROLL %02d", roll.index))
                    .font(Theme.mono(26, .bold))
                    .tracking(2.5)
                    .foregroundStyle(Theme.text)
                Text(summary)
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.dim)
                Spacer(minLength: 14)
                Wordmark(size: 15)
            }
            LazyVGrid(columns: columns, spacing: 18) {
                ForEach(roll.frames) { frame in
                    SheetCell(frame: frame, image: images[frame.id], font: Theme.mono(12, .semibold))
                }
            }
        }
        .padding(28)
        .frame(width: 6 * 190 + 5 * 10 + 56, alignment: .leading)
        .background(Theme.ink)
    }
}

import FilmKit
import SwiftUI

private enum Sheet {
    /// Frames across when the whole roll shows: 4 rows of 3. The saved sheet is laid out the same way.
    static let wholeRoll = 3
    /// Frames across when you look closer.
    static let larger = 2
}

/// A small tab in the colour of a stock's label.
private struct StockSwatch: View {
    let stock: FilmStock

    var body: some View {
        let shape = Theme.shape(Theme.Radius.hair)
        // The thin line keeps a dark label's colour visible on the dark screen.
        shape
            .fill(FilmLabelStyle.of(stock).ground)
            .overlay { shape.strokeBorder(Theme.hairline, lineWidth: 1) }
            .frame(width: Theme.Space.medium, height: Theme.Space.small)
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
            // The mount is square, so a photo taken sideways prints as large as an upright one.
            Theme.panel
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .overlay {
                                if let showsNegative {
                                    negative(of: image)
                                        .opacity(showsNegative ? 1 : 0)
                                        .animation(Theme.Motion.develop.delay(developDelay), value: showsNegative)
                                }
                            }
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

    /// The picture as a negative. It matches the negative a new photo shows on the camera screen.
    private func negative(of image: UIImage) -> some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .negative(colour: frame.stock.kind != .blackAndWhite)
    }
}

/// A frame on the roll that is not yet taken.
private struct EmptySlot: View {
    var font = Theme.edgePrint

    var body: some View {
        VStack(spacing: Theme.Space.tight) {
            Rectangle()
                .strokeBorder(Theme.hairline, lineWidth: 1)
                .aspectRatio(1, contentMode: .fit)
            // Keeps the row as tall as a row of photos.
            Text("00")
                .font(font)
                .lineLimit(1)
                .hidden()
        }
        .accessibilityHidden(true)
    }
}

/// Every roll as a contact sheet, newest first.
///
/// A contact sheet shows a whole roll at once, so you can compare frames.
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
                            // A newer roll may sit above the finished one. The sheet can only
                            // scroll once it has been laid out, so wait a moment first.
                            try? await Task.sleep(for: .seconds(0.1))
                            sheet.scrollTo(roll, anchor: .top)
                            // Time for the sheet to rise and the negatives to be seen.
                            try? await Task.sleep(for: .seconds(1))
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
            .notice("Contact sheet", message: $exportNote)
        }
        .preferredColorScheme(.dark)
        .dynamicTypeSize(Theme.sheetTextSizes)
    }

    private func show(larger: Bool) {
        guard larger != showsLarger else { return }
        withAnimation(reduceMotion ? nil : Theme.Motion.move) {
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
    /// The file the share sheet is showing.
    @State private var shareFile: URL?

    private var columns: [GridItem] {
        // Large text needs a wider frame, so the stock's name still fits under it.
        let larger = textSize >= .xxLarge ? Sheet.larger - 1 : Sheet.larger
        let count = largerFrames ? larger : Sheet.wholeRoll
        let gap = largerFrames ? Theme.Space.small : Theme.Space.tight
        return Array(repeating: GridItem(.flexible(), spacing: gap), count: count)
    }

    /// Frames still to take on this roll. Only the newest roll has any.
    ///
    /// A deleted frame is not one of them. The frames after it move up, because a gap
    /// would look the same as a frame not yet taken.
    private var unexposed: Int {
        max(roll.index * Roll.length + 1 - store.nextNumber, 0)
    }

    var body: some View {
        // The whole roll also shows the frames still to take, so you see how much of the roll is left.
        let empty = largerFrames ? 0 : unexposed

        VStack(alignment: .leading, spacing: Theme.Space.small) {
            HStack(alignment: .firstTextBaseline) {
                HStack(alignment: .firstTextBaseline) {
                    Text(Roll.name(roll.index))
                        .font(Theme.label)
                        .capsLabel()
                        .foregroundStyle(Theme.text)
                    // A long range of dates shrinks a little before it pushes the buttons off the screen.
                    Text(dates)
                        .font(Theme.readout)
                        .foregroundStyle(Theme.dim)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                // A heading, so VoiceOver can jump from roll to roll.
                // It also gives the count, because VoiceOver does not read the empty frames.
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Roll \(roll.index), \(roll.frames.count) of \(Roll.length) frames, \(dates)")
                .accessibilityAddTraits(.isHeader)
                Spacer()
                if isExporting {
                    ProgressView()
                        .tint(Theme.text)
                        .touchTarget()
                } else {
                    Button(action: share) {
                        Image(systemName: "square.and.arrow.up")
                            .font(Theme.icon)
                            .touchTarget()
                    }
                    .accessibilityLabel("Share roll \(roll.index) as one picture")
                    Button(action: export) {
                        Image(systemName: "square.and.arrow.down")
                            .font(Theme.icon)
                            .touchTarget()
                    }
                    .accessibilityLabel("Save roll \(roll.index) to Photos as one picture")
                }
            }

            LazyVGrid(columns: columns, spacing: Theme.Space.medium) {
                ForEach(Array(roll.frames.enumerated()), id: \.element.id) { place, frame in
                    NavigationLink(value: frame.id) {
                        FrameImage(frame: frame, size: .sheet) {
                            SheetCell(frame: frame, image: $0, showsName: largerFrames, zoom: zoom,
                                      showsNegative: showsNegatives, developDelay: delay(for: place))
                        }
                    }
                    .buttonStyle(.plain)
                    .id(frame.id)
                    .accessibilityLabel(label(for: frame))
                }
                ForEach(0..<empty, id: \.self) { _ in EmptySlot() }
            }
        }
        .shareSheet(file: $shareFile)
    }

    /// When the roll was shot: 1 date, or the first and last when it took more than a day.
    /// The months are short, so a range still fits beside the roll's name.
    private var dates: String {
        guard let first = roll.frames.first?.date, let last = roll.frames.last?.date else { return "" }
        return (min(first, last)..<max(first, last)).formatted(.interval.day().month(.abbreviated).year())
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

    /// Saves the roll to Photos as one picture.
    private func export() {
        isExporting = true
        Task {
            defer { isExporting = false }
            guard let data = await sheetPicture() else { return }
            do {
                try await PhotoLibrary.save(data)
                report(String(format: "Roll %02d was saved to Photos.", roll.index))
            } catch {
                report(error.localizedDescription)
            }
        }
    }

    /// Hands the roll to the share sheet as one picture.
    private func share() {
        isExporting = true
        Task {
            defer { isExporting = false }
            guard let data = await sheetPicture() else { return }
            do {
                let file = try ShareSheet.emptyFolder()
                    .appendingPathComponent(String(format: "Slow Film roll %02d.jpg", roll.index))
                try data.write(to: file, options: .atomic)
                shareFile = file
            } catch {
                report(error.localizedDescription)
            }
        }
    }

    /// Draws the roll as one JPEG picture. Reports the problem and returns nil if it cannot.
    private func sheetPicture() async -> Data? {
        let urls = roll.frames.map { ($0.id, store.thumbnailURL($0)) }
        let pixels = SheetPrint.picturePixels
        let images = await Task.detached(priority: .userInitiated) {
            var loaded: [UUID: UIImage] = [:]
            for (id, url) in urls { loaded[id] = Darkroom.downsample(url: url, maxPixel: pixels) }
            return loaded
        }.value

        let renderer = ImageRenderer(
            content: SheetPrint(roll: roll, dates: dates, images: images, unexposed: unexposed))
        renderer.scale = SheetPrint.scale
        guard let data = renderer.uiImage?.jpegData(compressionQuality: 0.9) else {
            report("The sheet could not be drawn.")
            return nil
        }
        return data
    }
}

/// The contact sheet as a single picture: 4 rows of 3 frames on a 4:5 sheet.
///
/// This is a picture, not a screen. Its sizes are fixed so every saved sheet matches,
/// however many frames the roll holds.
private struct SheetPrint: View {
    let roll: Roll
    let dates: String
    let images: [UUID: UIImage]
    /// Frames still to take. They print as outlines, as they show on the screen.
    let unexposed: Int

    /// Pixels for each point of the picture.
    static let scale: CGFloat = 2
    /// The longest side each frame is loaded at, in pixels. Each photo prints at 404 pixels on its long edge.
    static let picturePixels = 600

    /// 4:5. It saves as 1,728 by 2,160 pixels.
    private static let size = CGSize(width: 864, height: 1080)
    private static let margin: CGFloat = 32
    private static let gap: CGFloat = 12
    /// Between the heading and the frames.
    private static let headGap: CGFloat = 20
    /// A mount's side. 4 rows of this size leave room for the frame numbers, the heading and the wordmark.
    private static let frameWidth: CGFloat = 202
    private static let gridWidth = CGFloat(Sheet.wholeRoll) * (frameWidth + gap) - gap
    private static let edgePrint = Theme.mono(12, .semibold)

    private let columns = Array(repeating: GridItem(.fixed(frameWidth), spacing: gap), count: Sheet.wholeRoll)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Self.headGap) {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(Roll.name(roll.index))
                        .font(Theme.mono(26, .bold))
                        .tracking(2.5)
                        .foregroundStyle(Theme.text)
                    Text(dates)
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.dim)
                }
                LazyVGrid(columns: columns, spacing: Self.gap) {
                    ForEach(roll.frames) { frame in
                        SheetCell(frame: frame, image: images[frame.id], font: Self.edgePrint)
                    }
                    ForEach(0..<unexposed, id: \.self) { _ in EmptySlot(font: Self.edgePrint) }
                }
            }
            // A short roll leaves the rest of the sheet empty, and the name stays at the foot.
            Spacer(minLength: 0)
            Wordmark(size: 15)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(width: Self.gridWidth)
        .padding(.vertical, Self.margin)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .top)
        .background(Theme.ink)
    }
}

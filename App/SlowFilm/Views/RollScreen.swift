import FilmKit
import SwiftUI

/// Colours borrowed from a darkroom.
private enum Sheet {
    /// The amber print along the edge of a film strip.
    static let edgePrint = Theme.accent
    static let paper = Theme.ink
    static let columns = 4
}

/// One frame as it appears on a contact sheet: the whole picture, uncropped,
/// with its number and stock printed underneath.
private struct SheetCell: View {
    let frame: Frame
    let image: UIImage?

    var body: some View {
        VStack(spacing: 3) {
            ZStack {
                Theme.panel
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                }
            }
            .aspectRatio(1, contentMode: .fit)

            HStack(spacing: 2) {
                Text(String(format: "%02d", frame.number ?? 0))
                Spacer(minLength: 0)
                Text(frame.stock.name.uppercased())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .font(Theme.mono(8, .semibold))
            .foregroundStyle(Sheet.edgePrint)
        }
    }
}

/// Every roll as a contact sheet, newest first.
///
/// A contact sheet shows a whole roll at once, so you can compare frames and see your habits.
struct ContactSheetScreen: View {
    @Environment(FrameStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var exportNote: String?

    var body: some View {
        NavigationStack {
            Group {
                if store.frames.isEmpty {
                    ContentUnavailableView("No frames yet", systemImage: "film",
                                           description: Text("Take a photo and it appears here."))
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 32) {
                            ForEach(store.rolls) { roll in
                                RollSection(roll: roll) { exportNote = $0 }
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 16)
                    }
                    .background(Sheet.paper)
                }
            }
            .navigationTitle("Contact sheets")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: UUID.self) { FrameScreen(frameID: $0) }
            .toolbar {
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
    }
}

private struct RollSection: View {
    let roll: Roll
    let report: (String) -> Void
    @Environment(FrameStore.self) private var store
    @State private var isExporting = false

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: Sheet.columns)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(String(format: "ROLL %02d", roll.index))
                    .font(Theme.mono(15, .bold))
                    .foregroundStyle(.white)
                Text("\(roll.frames.count) of \(Roll.length)")
                    .font(Theme.readout(12))
                    .foregroundStyle(Theme.dim)
                Spacer()
                if isExporting {
                    ProgressView()
                } else {
                    Menu {
                        Button("Save sheet to Photos", systemImage: "square.and.arrow.down") { export() }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 18))
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(String(format: "Roll %d options", roll.index))
                }
            }

            Text(summary)
                .font(.system(size: 12))
                .foregroundStyle(Theme.dim)
                .fixedSize(horizontal: false, vertical: true)

            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(roll.frames) { frame in
                    NavigationLink(value: frame.id) {
                        FrameImage(frame: frame, maxPixel: 480) { SheetCell(frame: frame, image: $0) }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(label(for: frame))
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

    private func label(for frame: Frame) -> String {
        "Frame \(frame.number ?? 0), \(frame.stock.name), \(frame.focalLength) millimetres"
    }

    /// Draws the roll as one picture and saves it to Photos.
    private func export() {
        isExporting = true
        let frames = roll.frames
        let urls = frames.map { ($0.id, store.thumbnailURL($0)) }
        Task {
            defer { isExporting = false }
            let images = await Task.detached(priority: .userInitiated) {
                var loaded: [UUID: UIImage] = [:]
                for (id, url) in urls { loaded[id] = Darkroom.downsample(url: url, maxPixel: 600) }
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
private struct SheetPrint: View {
    let roll: Roll
    let summary: String
    let images: [UUID: UIImage]

    private let columns = Array(repeating: GridItem(.fixed(190), spacing: 10), count: 6)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text(String(format: "ROLL %02d", roll.index))
                    .font(Theme.mono(26, .bold))
                    .foregroundStyle(.white)
                Text(summary)
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.dim)
                Spacer(minLength: 14)
                Wordmark(size: 15)
            }
            LazyVGrid(columns: columns, spacing: 14) {
                ForEach(roll.frames) { frame in
                    SheetCell(frame: frame, image: images[frame.id])
                }
            }
        }
        .padding(28)
        .frame(width: 6 * 190 + 5 * 10 + 56, alignment: .leading)
        .background(Sheet.paper)
    }
}

/// One frame: how it was taken, and a way to develop it again.
struct FrameScreen: View {
    @Environment(CameraModel.self) private var camera
    @Environment(FrameStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var frameID: UUID
    @State private var choice: FilmStock?
    @State private var preview: UIImage?
    @State private var isWorking = false
    @State private var confirmDelete = false
    @State private var problem: String?
    @State private var savedNote = false

    init(frameID: UUID) {
        _frameID = State(initialValue: frameID)
    }

    var body: some View {
        if let frame = store.frame(frameID) {
            content(frame)
        } else {
            Color.black
        }
    }

    private func content(_ frame: Frame) -> some View {
        let stock = choice ?? frame.stock
        let changed = stock.id != frame.stockID
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Color.clear
                    .aspectRatio(CGFloat(frame.pixelWidth) / CGFloat(max(frame.pixelHeight, 1)), contentMode: .fit)
                    .overlay {
                        if let preview, changed {
                            Image(uiImage: preview).resizable().scaledToFill()
                        } else {
                            FrameThumbnail(frame: frame, maxPixel: 1600)
                        }
                    }
                    .overlay { if isWorking { ProgressView().tint(.white) } }
                    .clipped()

                details(frame, stock: stock)
                    .padding(.horizontal, 16)

                VStack(alignment: .leading, spacing: 10) {
                    Text("Develop again")
                        .font(.headline)
                        .padding(.horizontal, 16)
                    FilmPicker(selection: stock) { choose($0, for: frame) }
                }

                if changed {
                    Button {
                        save(frame, stock: stock)
                    } label: {
                        Text("Save this version to Photos")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity)
                            .frame(height: 50)
                            .background(Theme.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .disabled(isWorking)
                    .padding(.horizontal, 16)
                } else if savedNote {
                    Label("Saved to Photos", systemImage: "checkmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, 16)
                }
            }
            .padding(.bottom, 32)
        }
        .navigationTitle("Frame \(frame.number ?? 0)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(role: .destructive) { confirmDelete = true } label: {
                    Image(systemName: "trash")
                }
                .accessibilityLabel("Delete frame")
            }
            ToolbarItemGroup(placement: .bottomBar) {
                Button { step(-1) } label: { Image(systemName: "chevron.left") }
                    .disabled(neighbour(-1) == nil)
                    .accessibilityLabel("Previous frame")
                Spacer()
                Button { step(1) } label: { Image(systemName: "chevron.right") }
                    .disabled(neighbour(1) == nil)
                    .accessibilityLabel("Next frame")
            }
        }
        .onChange(of: frameID) {
            // A different frame: drop anything left from the last one.
            choice = nil
            preview = nil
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

    // MARK: Moving between frames

    private func neighbour(_ offset: Int) -> UUID? {
        let ordered = store.inOrder
        guard let index = ordered.firstIndex(where: { $0.id == frameID }) else { return nil }
        let target = index + offset
        return ordered.indices.contains(target) ? ordered[target].id : nil
    }

    private func step(_ offset: Int) {
        if let next = neighbour(offset) { frameID = next }
    }

    // MARK: Details

    private func details(_ frame: Frame, stock: FilmStock) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(stock.note)
                .font(.subheadline)
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 0) {
                row("Film", "\(stock.name), ISO \(stock.iso)")
                row("Lens", lensText(frame))
                if frame.iso > 0 {
                    row("Exposure", "ISO \(Int(frame.iso.rounded())) · \(Format.shutter(frame.shutter)) · \(Format.aperture(frame.aperture))")
                }
                row("Compensation", "\(Format.bias(frame.exposureBias)) stops")
                row("Negative", String(format: "%@ · %.1f MP", frame.negativeKind, frame.megapixels))
                row("Taken", frame.date.formatted(date: .abbreviated, time: .shortened), last: true)
            }
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func lensText(_ frame: Frame) -> String {
        var text = "\(frame.focalLength) mm"
        if frame.focalLength != frame.nativeFocalLength { text += ", cropped from \(frame.nativeFocalLength) mm" }
        if frame.isFront == true { text += ", selfie camera" }
        return text
    }

    private func row(_ label: String, _ value: String, last: Bool = false) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(label).foregroundStyle(Theme.dim)
                Spacer(minLength: 16)
                Text(value).foregroundStyle(.white).multilineTextAlignment(.trailing)
            }
            .font(.system(size: 14))
            .monospacedDigit()
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            if !last { Divider().padding(.leading, 14) }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Developing again

    private func choose(_ stock: FilmStock, for frame: Frame) {
        choice = stock
        savedNote = false
        guard stock.id != frame.stockID else {
            preview = nil
            return
        }
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                let image = try await camera.preview(frame, stock: stock)
                // Ignore a result the user has already moved on from.
                if choice?.id == stock.id, frameID == frame.id { preview = image }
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
                choice = nil
                preview = nil
                savedNote = true
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}

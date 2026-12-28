import FilmKit
import Foundation
import Observation
import UIKit

/// One photo on the roll: how it was taken and how it was developed.
struct Frame: Codable, Identifiable, Hashable {
    let id: UUID
    let date: Date
    var stockID: String
    let focalLength: Int
    let nativeFocalLength: Int
    let zoom: Double
    let isRAW: Bool
    /// "Bayer RAW", "ProRAW" or "HEIC".
    let negativeKind: String
    let iso: Double
    let shutter: Double
    let aperture: Double
    let exposureBias: Double
    /// Exposure passed to the develop step, in stops.
    let developExposure: Double
    var pixelWidth: Int
    var pixelHeight: Int
    let seed: UInt32
    // Added after the first version. Optional, so older saved rolls still load.
    /// Position on the roll, counted from 1 across the whole life of the app.
    var number: Int?
    // Marks and notes were removed from the app on 28 December 2026.
    // These stay so frames marked before then keep what was saved.
    var rating: Rating?
    var note: String?
    var isFront: Bool?
    /// True when `developExposure` is the whole adjustment, matched to the viewfinder.
    var fixedExposure: Bool?
    /// True when the photo is flipped left to right, as the selfie viewfinder showed it.
    var mirrored: Bool?
    /// The highlight roll-off used when the frame was developed. Nil means none.
    var highlightSoftness: Double?
    /// The light leak, border and date stamp on the saved photo. Nil means none.
    var finish: Finish?

    enum Rating: String, Codable {
        case pick
        case reject
    }

    var stock: FilmStock { Stocks.find(stockID) ?? Stocks.all[0] }
    /// The size of the picture itself. A border adds pixels that are not part of the negative.
    var megapixels: Double {
        var width = Double(pixelWidth), height = Double(pixelHeight)
        if let border = finish?.border, border != .none {
            let edge = Double(Finish.Border.width(within: CGSize(width: width, height: height)))
            width -= 2 * edge
            height -= 2 * edge
        }
        return width * height / 1_000_000
    }
}

/// 36 frames in shooting order, like one roll of 35 mm film.
struct Roll: Identifiable {
    static let length = 36

    /// Counted from 1.
    let index: Int
    /// Oldest first, as they sit on the film.
    let frames: [Frame]

    var id: Int { index }

    /// The focal length and stock used most on this roll.
    var habits: String {
        // Only a clear favourite counts. A tie says nothing about habits.
        func mostCommon<T: Hashable>(_ values: [T]) -> T? {
            let counts = Dictionary(grouping: values, by: { $0 }).mapValues(\.count)
            guard let top = counts.values.max(), top > 1 || counts.count == 1 else { return nil }
            let leaders = counts.filter { $0.value == top }
            return leaders.count == 1 ? leaders.first?.key : nil
        }
        var parts: [String] = []
        if let focal = mostCommon(frames.map(\.focalLength)) { parts.append("\(focal) mm") }
        if let stockID = mostCommon(frames.map(\.stockID)), let stock = Stocks.find(stockID) { parts.append(stock.name) }
        return parts.joined(separator: " · ")
    }
}

/// Keeps every frame's negative, so a frame can be developed again in another stock.
///
/// Negatives live in the app's own storage and are left out of iCloud backup,
/// because they are large. Finished photos are in the photo library.
@MainActor
@Observable
final class FrameStore {
    private(set) var frames: [Frame] = []
    /// A roll whose last frame has been taken, and whose contact sheet has not been opened since.
    /// Counted from 1. It is saved, so the moment is not lost if the app closes first.
    private(set) var finishedRoll: Int?
    private static let finishedRollKey = "finishedRoll"

    private let folder: URL
    private var indexURL: URL { folder.appendingPathComponent("index.json") }

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var folder = base.appendingPathComponent("Negatives", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        self.folder = folder

        if let data = try? Data(contentsOf: indexURL),
           let saved = try? JSONDecoder().decode([Frame].self, from: data) {
            frames = saved
        }
        numberOlderFrames()
        let finished = UserDefaults.standard.integer(forKey: Self.finishedRollKey)
        if finished > 0, frames.contains(where: { $0.number == finished * Roll.length }) { finishedRoll = finished }
    }

    /// Call when the finished roll's contact sheet has been shown.
    func markFinishedRollSeen() {
        finishedRoll = nil
        UserDefaults.standard.removeObject(forKey: Self.finishedRollKey)
    }

    /// Frames saved before rolls existed have no number. Number them in the order they were taken.
    private func numberOlderFrames() {
        guard frames.contains(where: { $0.number == nil }) else { return }
        var next = (frames.compactMap(\.number).max() ?? 0) + 1
        for frame in frames.filter({ $0.number == nil }).sorted(by: { $0.date < $1.date }) {
            if let index = frames.firstIndex(where: { $0.id == frame.id }) {
                frames[index].number = next
                next += 1
            }
        }
        saveIndex()
    }

    var nextNumber: Int { (frames.compactMap(\.number).max() ?? 0) + 1 }

    /// Newest roll first.
    var rolls: [Roll] {
        let grouped = Dictionary(grouping: frames) { (($0.number ?? 1) - 1) / Roll.length }
        return grouped.keys.sorted(by: >).map { key in
            Roll(index: key + 1, frames: grouped[key]!.sorted { ($0.number ?? 0) < ($1.number ?? 0) })
        }
    }

    /// Every frame in shooting order, oldest first.
    var inOrder: [Frame] { frames.sorted { ($0.number ?? 0) < ($1.number ?? 0) } }

    func negativeURL(_ frame: Frame) -> URL {
        folder.appendingPathComponent("\(frame.id.uuidString).\(frame.isRAW ? "dng" : "heic")")
    }

    func thumbnailURL(_ frame: Frame) -> URL {
        folder.appendingPathComponent("\(frame.id.uuidString).jpg")
    }

    func frame(_ id: UUID) -> Frame? { frames.first { $0.id == id } }

    /// Returns the frame as it joined the roll, with its number.
    @discardableResult
    func add(_ frame: Frame, negative: Data, thumbnail: Data) async throws -> Frame {
        let negativeURL = negativeURL(frame)
        let thumbnailURL = thumbnailURL(frame)
        // A RAW negative is tens of megabytes. Writing it on the main thread would freeze the screen.
        try await Task.detached(priority: .userInitiated) {
            try negative.write(to: negativeURL, options: .atomic)
            try thumbnail.write(to: thumbnailURL, options: .atomic)
        }.value
        // The frame gets its number here, as it joins the roll.
        // So 2 photos that develop at the same time never share a number.
        var frame = frame
        frame.number = nextNumber
        frames.insert(frame, at: 0)
        saveIndex()
        if let number = frame.number, number % Roll.length == 0 {
            // The last frame of a roll.
            finishedRoll = number / Roll.length
            UserDefaults.standard.set(number / Roll.length, forKey: Self.finishedRollKey)
        }
        return frame
    }

    /// Records a new development of a frame that is already on the roll.
    func update(_ frame: Frame, thumbnail: Data) throws {
        try thumbnail.write(to: thumbnailURL(frame), options: .atomic)
        ThumbnailCache.shared.remove(frame.id)
        if let index = frames.firstIndex(where: { $0.id == frame.id }) { frames[index] = frame }
        saveIndex()
    }

    func delete(_ frame: Frame) {
        try? FileManager.default.removeItem(at: negativeURL(frame))
        try? FileManager.default.removeItem(at: thumbnailURL(frame))
        ThumbnailCache.shared.remove(frame.id)
        frames.removeAll { $0.id == frame.id }
        saveIndex()
    }

    private func saveIndex() {
        guard let data = try? JSONEncoder().encode(frames) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }
}

/// Small decoded thumbnails, kept in memory while the roll is on screen.
final class ThumbnailCache: @unchecked Sendable {
    static let shared = ThumbnailCache()
    private let cache = NSCache<NSString, UIImage>()

    func image(_ id: UUID, maxPixel: Int) -> UIImage? {
        cache.object(forKey: "\(id.uuidString)-\(maxPixel)" as NSString)
    }

    func store(_ image: UIImage, id: UUID, maxPixel: Int) {
        cache.setObject(image, forKey: "\(id.uuidString)-\(maxPixel)" as NSString)
    }

    func remove(_ id: UUID) {
        // Sizes in use across the app.
        for maxPixel in [160, 480, 1600] {
            cache.removeObject(forKey: "\(id.uuidString)-\(maxPixel)" as NSString)
        }
    }
}

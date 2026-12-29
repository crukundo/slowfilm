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

    enum Rating: String, Codable {
        case pick
        case reject
    }

    var stock: FilmStock { Stocks.find(stockID) ?? Stocks.all[0] }

    /// How to develop this frame again, in any stock, so it matches the first time.
    func development(in stock: FilmStock) -> Development {
        Development(stock: stock, zoom: zoom, mirrored: mirrored == true, seed: seed, focalLength: focalLength,
                    exposure: developExposure, metered: fixedExposure != true, highlightSoftness: highlightSoftness)
    }
    var megapixels: Double { Double(pixelWidth * pixelHeight) / 1_000_000 }
}

/// 36 frames in shooting order, like one roll of 35 mm film.
struct Roll: Identifiable {
    static let length = 36

    /// A roll's name as the film edge prints it, such as ROLL 02.
    static func name(_ index: Int) -> String { String(format: "ROLL %02d", index) }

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
    /// Newest first. Every frame has a number once the store has loaded.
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
        frames.sort { ($0.number ?? 0) > ($1.number ?? 0) }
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

    var nextNumber: Int { (frames.first?.number ?? 0) + 1 }

    /// How many frames of the roll in the camera are taken.
    var takenOnRoll: Int { (nextNumber - 1) % Roll.length }

    /// Newest roll first.
    var rolls: [Roll] {
        Dictionary(grouping: inOrder) { (($0.number ?? 1) - 1) / Roll.length }
            .sorted { $0.key > $1.key }
            .map { Roll(index: $0.key + 1, frames: $0.value) }
    }

    /// Every frame in shooting order, oldest first.
    var inOrder: [Frame] { frames.reversed() }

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
        let number = nextNumber
        var frame = frame
        frame.number = number
        frames.insert(frame, at: 0)
        saveIndex()
        if number % Roll.length == 0 {
            // The last frame of a roll.
            let roll = number / Roll.length
            finishedRoll = roll
            UserDefaults.standard.set(roll, forKey: Self.finishedRollKey)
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

/// The sizes a frame's picture is shown at. Each is the longest side in pixels.
enum PictureSize: Int, CaseIterable {
    /// The contact sheet button on the camera.
    case button = 160
    /// A frame on a contact sheet.
    case sheet = 480
    /// A frame on its own screen. The copy saved beside the negative is this size.
    case full = 1600
}

/// Decoded pictures of frames, kept in memory so a screen does not load them twice.
final class ThumbnailCache: @unchecked Sendable {
    static let shared = ThumbnailCache()
    private let cache = NSCache<NSString, UIImage>()

    private init() {
        // A decoded full-size picture is about 8 megabytes. This holds 20 of them, or 230 from a contact sheet.
        cache.totalCostLimit = 160 * 1024 * 1024
    }

    func image(_ id: UUID, size: PictureSize) -> UIImage? {
        cache.object(forKey: key(id, size))
    }

    func store(_ image: UIImage, id: UUID, size: PictureSize) {
        let bytes = image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
        cache.setObject(image, forKey: key(id, size), cost: bytes)
    }

    func remove(_ id: UUID) {
        for size in PictureSize.allCases { cache.removeObject(forKey: key(id, size)) }
    }

    private func key(_ id: UUID, _ size: PictureSize) -> NSString {
        "\(id.uuidString)-\(size.rawValue)" as NSString
    }
}

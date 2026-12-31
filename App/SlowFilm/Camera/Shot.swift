import FilmKit
import Foundation

/// A photo between the shutter and the darkroom: the choices that were fixed when it was taken.
struct Shot: Codable {
    let date: Date
    let stockID: String
    let focalLength: Int
    let nativeFocalLength: Int
    let zoom: Double
    let isFront: Bool
    /// True for a selfie from a build that saved them flipped. A Lock Screen shot from then may still wait to develop.
    let mirrored: Bool
    let exposureBias: Double
    let iso: Double
    let shutter: Double
    let aperture: Double
    /// What the viewfinder showed. The photo is developed to the same brightness.
    let viewfinder: ViewfinderReading?
    let isRAW: Bool
    /// "Bayer RAW", "ProRAW" or "HEIC".
    let negativeKind: String
    /// True when the flash fired. Left out when it did not, so records from before flash still read.
    var flash: Bool?
}

/// What a camera on the Lock Screen has in place of rolls and a darkroom.
struct Handoff {
    /// Where its photos wait for the app.
    let folder: URL
    /// Asks the phone to unlock, then opens the app.
    let openApp: @MainActor () async -> Void
}

/// Photos taken from the Lock Screen, waiting in a folder until the app develops them.
///
/// Each photo is 2 files with one name: the negative, and a record of the shot.
enum WaitingShots {
    struct Entry {
        let shot: Shot
        let negative: URL
        let record: URL
    }

    static func add(_ shot: Shot, negative: Data, to folder: URL) throws {
        let name = UUID().uuidString
        try negative.write(to: folder.appendingPathComponent(name).appendingPathExtension("negative"), options: .atomic)
        // The record goes in last, so a record always has a whole negative beside it.
        try JSONEncoder().encode(shot).write(to: folder.appendingPathComponent(name).appendingPathExtension("json"),
                                             options: .atomic)
    }

    /// The photos in a folder, oldest first.
    static func all(in folder: URL) -> [Entry] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { record in
                guard let data = try? Data(contentsOf: record),
                      let shot = try? JSONDecoder().decode(Shot.self, from: data) else { return nil }
                return Entry(shot: shot, negative: record.deletingPathExtension().appendingPathExtension("negative"),
                             record: record)
            }
            .sorted { $0.shot.date < $1.shot.date }
    }

    static func remove(_ entry: Entry) {
        try? FileManager.default.removeItem(at: entry.record)
        try? FileManager.default.removeItem(at: entry.negative)
    }
}

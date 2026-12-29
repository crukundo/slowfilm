import FilmKit
import ImageIO
import Photos
import UIKit

/// How one negative is developed: the film, the crop and the exposure.
struct Development {
    let stock: FilmStock
    /// Crop for the chosen focal length. 1 keeps the whole frame.
    let zoom: Double
    /// Flips the photo left to right, as the selfie viewfinder showed it.
    let mirrored: Bool
    /// Sets the grain pattern.
    let seed: UInt32
    /// In 35 mm terms. It is written into the photo's details.
    let focalLength: Int
    /// Stops of exposure.
    let exposure: Double
    /// Adds the meter's own correction to `exposure`.
    var metered = true
    var highlightSoftness: Double?
}

/// A finished photo: the full-size file for the library and a small copy for the app.
struct DevelopedPhoto {
    let heic: Data
    let thumbnail: Data
    let pixelWidth: Int
    let pixelHeight: Int
    /// Stops of exposure the develop step applied.
    let exposure: Double
    /// True when `exposure` is the whole adjustment, with no metering on top.
    let fixedExposure: Bool
    /// The highlight roll-off applied, if any.
    let highlightSoftness: Double?
}

enum DarkroomError: LocalizedError {
    case thumbnailFailed
    case libraryDenied

    var errorDescription: String? {
        switch self {
        case .thumbnailFailed: return "The photo's small copy could not be made."
        case .libraryDenied: return "Slow Film is not allowed to add photos. Allow it in Settings, then develop the frame again from the roll."
        }
    }
}

/// Develops negatives off the main thread, one at a time.
actor Darkroom {
    private let developer: FilmDeveloper

    init(developer: FilmDeveloper) {
        self.developer = developer
    }

    /// Develops a negative at full size.
    ///
    /// A new frame passes what the viewfinder showed, so the photo has the brightness
    /// the photographer saw. The meter is the fallback.
    func develop(_ negative: Data, isRAW: Bool, as development: Development,
                 matching viewfinder: ViewfinderReading? = nil) throws -> DevelopedPhoto {
        let (image, source, settings) = try render(negative, isRAW: isRAW, as: development, matching: viewfinder)
        let heic = try developer.heifData(image, source: source, stock: development.stock,
                                          focalLength35mm: development.focalLength)
        return DevelopedPhoto(heic: heic, thumbnail: try Darkroom.thumbnail(from: heic, size: .full),
                              pixelWidth: Int(image.extent.width), pixelHeight: Int(image.extent.height),
                              exposure: settings.exposure, fixedExposure: !settings.autoExposure,
                              highlightSoftness: settings.highlightSoftness)
    }

    /// A quick look at a negative in a stock, at the size a frame's screen shows. Nothing is saved.
    func preview(_ negative: Data, isRAW: Bool, as development: Development) throws -> UIImage {
        let longEdge = Double(PictureSize.full.rawValue)
        let (image, _, _) = try render(negative, isRAW: isRAW, as: development, maxLongEdge: longEdge)
        return UIImage(cgImage: try developer.makeCGImage(image))
    }

    /// Develops a negative at full size into a JPEG file, for the share sheet. Nothing is added to Photos.
    ///
    /// JPEG is used because every app opens it, and some do not open HEIC.
    func shareFile(_ negative: Data, isRAW: Bool, as development: Development, named name: String) throws -> URL {
        let (image, source, _) = try render(negative, isRAW: isRAW, as: development)
        let url = try ShareSheet.emptyFolder().appendingPathComponent("\(name).jpg")
        try developer.write(image, to: url, source: source, stock: development.stock,
                            focalLength35mm: development.focalLength)
        return url
    }

    private func render(_ negative: Data, isRAW: Bool, as development: Development,
                        matching viewfinder: ViewfinderReading? = nil,
                        maxLongEdge: Double? = nil) throws -> (CIImage, SourceImage, DevelopSettings) {
        // Decode a little larger than asked, so the crop still fills the picture.
        var source = try developer.load(data: negative, isRAW: isRAW, maxLongEdge: maxLongEdge.map { $0 * development.zoom })
        source = developer.crop(source, zoom: development.zoom)
        if development.mirrored { source = developer.mirror(source) }

        var settings = DevelopSettings()
        settings.exposure = development.exposure
        settings.autoExposure = development.metered
        settings.seed = development.seed
        settings.highlightSoftness = development.highlightSoftness
        if let viewfinder, let stops = FilmDeveloper.matchStops(reference: viewfinder.tones, source: source.metering.tones) {
            settings.exposure = stops
            settings.autoExposure = false
            // Bright areas come down to the viewfinder's level too.
            settings.highlightSoftness = FilmDeveloper.highlightSoftness(
                reference: viewfinder.highlight, source: source.metering.highlight * pow(2, stops))
        }
        return (developer.develop(source, stock: development.stock, settings: settings), source, settings)
    }

    /// A small JPEG made from a larger photo.
    private static func thumbnail(from data: Data, size: PictureSize) throws -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, unkept),
              let jpeg = downsample(source, maxPixel: size.rawValue)?.jpegData(compressionQuality: 0.86) else {
            throw DarkroomError.thumbnailFailed
        }
        return jpeg
    }

    /// A picture file decoded at a small size. Call it off the main thread.
    static func downsample(url: URL, maxPixel: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, unkept) else { return nil }
        return downsample(source, maxPixel: maxPixel)
    }

    /// The full-size picture is only read to make a smaller one, so it is not kept in memory.
    private static let unkept = [kCGImageSourceShouldCache: false] as CFDictionary

    private static func downsample(_ source: CGImageSource, maxPixel: Int) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            // Decode here, on the caller's thread. Without this the picture is decoded when it is first drawn.
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}

enum PhotoLibrary {
    /// Adds a finished photo to the user's library. Asks for add-only access.
    static func save(_ photo: Data) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw DarkroomError.libraryDenied }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .photo, data: photo, options: nil)
        }
    }
}

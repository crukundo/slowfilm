import FilmKit
import ImageIO
import Photos
import UIKit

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
        case .thumbnailFailed: return "The photo could not be previewed."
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

    /// - Parameters:
    ///   - zoom: crop for the chosen focal length. 1 keeps the whole frame.
    ///   - maxLongEdge: set this for a quick preview. Leave it out for the full-size photo.
    func develop(negative: Data, isRAW: Bool, stock: FilmStock, zoom: Double, exposure: Double,
                 metered: Bool = true, highlightSoftness: Double? = nil,
                 matching viewfinder: ViewfinderReading? = nil, mirrored: Bool = false,
                 seed: UInt32, focalLength: Int, maxLongEdge: Double? = nil) throws -> DevelopedPhoto {
        // Decode a little larger than asked, so the crop still fills the preview.
        var source = try developer.load(data: negative, isRAW: isRAW, maxLongEdge: maxLongEdge.map { $0 * zoom })
        source = developer.crop(source, zoom: zoom)
        if mirrored { source = developer.mirror(source) }

        var settings = DevelopSettings()
        settings.exposure = exposure
        settings.autoExposure = metered
        settings.seed = seed
        settings.highlightSoftness = highlightSoftness
        // A new frame takes its brightness from the viewfinder, so the photo
        // matches what the photographer saw. The meter is the fallback.
        if let viewfinder, let stops = FilmDeveloper.matchStops(reference: viewfinder.tones, source: source.metering.tones) {
            settings.exposure = stops
            settings.autoExposure = false
            // Bright areas come down to the viewfinder's level too.
            settings.highlightSoftness = FilmDeveloper.highlightSoftness(
                reference: viewfinder.highlight, source: source.metering.highlight * pow(2, stops))
        }
        let image = developer.develop(source, stock: stock, settings: settings)
        let heic = try developer.heifData(image, source: source, stock: stock, focalLength35mm: focalLength)
        return DevelopedPhoto(heic: heic, thumbnail: try Darkroom.thumbnail(from: heic, maxPixel: 1600),
                              pixelWidth: Int(image.extent.width), pixelHeight: Int(image.extent.height),
                              exposure: settings.exposure, fixedExposure: !settings.autoExposure,
                              highlightSoftness: settings.highlightSoftness)
    }

    /// A small JPEG made from a larger photo.
    static func thumbnail(from data: Data, maxPixel: Int) throws -> Data {
        guard let image = downsample(data: data, maxPixel: maxPixel),
              let jpeg = image.jpegData(compressionQuality: 0.86) else {
            throw DarkroomError.thumbnailFailed
        }
        return jpeg
    }

    static func downsample(data: Data, maxPixel: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return downsample(source: source, maxPixel: maxPixel)
    }

    static func downsample(url: URL, maxPixel: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return downsample(source: source, maxPixel: maxPixel)
    }

    private static func downsample(source: CGImageSource, maxPixel: Int) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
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

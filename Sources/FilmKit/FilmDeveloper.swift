import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import Metal

/// Choices the photographer makes for one frame.
public struct DevelopSettings {
    /// Exposure compensation in stops.
    public var exposure: Double = 0
    /// Uses the metered gain so mid-tones land where the film expects them.
    public var autoExposure = true
    /// Multipliers on the stock's own grain and halation. 0 turns them off.
    public var grain: Double = 1
    public var halation: Double = 1
    /// Changes the grain pattern. Give each frame its own seed.
    public var seed: UInt32 = 1
    /// Compresses light brighter than `FilmDeveloper.highlightKnee`.
    /// Smaller values compress harder. Nil leaves highlights alone.
    public var highlightSoftness: Double?
    /// A light leak, a border and a date stamp. The leak's place follows `seed`.
    public var finish = Finish()
    /// The digits of the date stamp, from `DateStamp.text(for:)`. Used when `finish.dateStamp` is true.
    public var dateStamp: String?

    public init() {}
}

/// What the viewfinder showed for a frame, before the film curve.
public struct ViewfinderReading: Sendable {
    /// Brightness at the 20th to the 70th percentile, darkest first.
    public let tones: [Double]
    /// Brightness at the 99th percentile.
    public let highlight: Double

    public init(tones: [Double], highlight: Double) {
        self.tones = tones
        self.highlight = highlight
    }
}

/// What the meter read from a frame, as linear scene light.
public struct Metering {
    public let average: Double
    public let median: Double
    public let highlight: Double
    public let peak: Double
    /// Gain that places the frame's mid-tones on the film's mid grey.
    public let suggestedGain: Double
    /// Brightness at the 20th to the 70th percentile, darkest first.
    /// Used to give one frame the same brightness as another.
    public let tones: [Double]

    public init(average: Double, median: Double, highlight: Double, peak: Double,
                suggestedGain: Double, tones: [Double] = []) {
        self.average = average
        self.median = median
        self.highlight = highlight
        self.peak = peak
        self.suggestedGain = suggestedGain
        self.tones = tones
    }
}

/// A photo decoded to scene-linear light, upright, with its metadata.
public struct SourceImage {
    public let image: CIImage
    public let properties: [String: Any]
    public let isRAW: Bool
    public let metering: Metering
}

public enum FilmError: Error, CustomStringConvertible {
    case unreadable(URL)
    case unsupportedOutput(String)
    case renderFailed
    case undecodable

    public var description: String {
        switch self {
        case .unreadable(let url): return "Cannot read \(url.lastPathComponent) as a photo."
        case .unsupportedOutput(let ext): return "Cannot write .\(ext) files. Use heic, jpg, png or tif."
        case .renderFailed: return "The render failed."
        case .undecodable: return "Cannot decode the photo data."
        }
    }
}

/// Develops photos through film stocks.
///
/// Order of work, matching what happens to real film:
/// 1. exposure, then lens vignette
/// 2. stray light: a light leak and a date stamp, when asked for
/// 3. halation and diffusion, on scene light
/// 4. the stock's colour and tone response
/// 5. grain
/// 6. a border, when asked for
public final class FilmDeveloper {
    public static let workingSpace = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!
    public static let outputSpace = CGColorSpace(name: CGColorSpace.displayP3)!
    static let rawExtensions: Set<String> = ["dng", "cr2", "cr3", "nef", "arw", "raf", "orf", "rw2"]

    public let context: CIContext
    private var tables: [FilmStock: FilmLUT] = [:]
    private let lock = NSLock()

    /// - Parameter context: pass one made with `makeContext(device:)` to share
    ///   it with a Metal view. Leave it out for file work.
    public init(context: CIContext? = nil) {
        self.context = context ?? FilmDeveloper.makeContext()
    }

    /// A Core Image context set up for this pipeline: linear Display P3 and
    /// half-float maths, so highlights above white survive until the film curve.
    public static func makeContext(device: MTLDevice? = nil) -> CIContext {
        let options: [CIContextOption: Any] = [
            .workingColorSpace: FilmDeveloper.workingSpace,
            .workingFormat: CIFormat.RGBAh,
        ]
        if let device { return CIContext(mtlDevice: device, options: options) }
        return CIContext(options: options)
    }

    /// Builds lookup tables ahead of time, so the first use of a stock does not stall.
    public func prepare(_ stocks: [FilmStock]) {
        for stock in stocks { _ = table(for: stock) }
    }

    // MARK: Loading

    /// Decodes a photo file. RAW files skip Apple's tone curve, local tone
    /// mapping and most sharpening, so the film stock does that work instead.
    public func load(_ url: URL, maxLongEdge: Double? = nil) throws -> SourceImage {
        if FilmDeveloper.rawExtensions.contains(url.pathExtension.lowercased()) {
            guard let raw = CIRAWFilter(imageURL: url) else { throw FilmError.unreadable(url) }
            return try decode(raw, maxLongEdge: maxLongEdge)
        }
        guard let decoded = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else {
            throw FilmError.unreadable(url)
        }
        return finish(decoded, properties: decoded.properties, isRAW: false, maxLongEdge: maxLongEdge)
    }

    /// Decodes a photo held in memory, as the camera delivers it.
    public func load(data: Data, isRAW: Bool, maxLongEdge: Double? = nil) throws -> SourceImage {
        if isRAW {
            guard let raw = CIRAWFilter(imageData: data, identifierHint: "com.adobe.raw-image") else {
                throw FilmError.undecodable
            }
            return try decode(raw, maxLongEdge: maxLongEdge)
        }
        guard let decoded = CIImage(data: data, options: [.applyOrientationProperty: true]) else {
            throw FilmError.undecodable
        }
        return finish(decoded, properties: decoded.properties, isRAW: false, maxLongEdge: maxLongEdge)
    }

    private func decode(_ raw: CIRAWFilter, maxLongEdge: Double?) throws -> SourceImage {
        raw.boostAmount = 0
        raw.isGamutMappingEnabled = false
        raw.extendedDynamicRangeAmount = 2
        if raw.isLocalToneMapSupported { raw.localToneMapAmount = 0 }
        if raw.isSharpnessSupported { raw.sharpnessAmount = 0.25 }
        if raw.isLuminanceNoiseReductionSupported { raw.luminanceNoiseReductionAmount = 0.2 }
        if raw.isColorNoiseReductionSupported { raw.colorNoiseReductionAmount = 0.6 }
        if let maxLongEdge {
            let longEdge = max(raw.nativeSize.width, raw.nativeSize.height)
            if longEdge > 0 { raw.scaleFactor = Float(min(1, maxLongEdge / longEdge)) }
        }
        guard let output = raw.outputImage else { throw FilmError.undecodable }
        // The RAW decoder has already scaled the image, so skip the bitmap resize.
        return finish(output, properties: (raw.properties as? [String: Any]) ?? [:], isRAW: true, maxLongEdge: nil)
    }

    private func finish(_ decoded: CIImage, properties: [String: Any], isRAW: Bool, maxLongEdge: Double?) -> SourceImage {
        var image = decoded
        let longEdge = max(image.extent.width, image.extent.height)
        if let maxLongEdge, longEdge > maxLongEdge {
            image = image.applyingFilter("CILanczosScaleTransform", parameters: [
                kCIInputScaleKey: maxLongEdge / longEdge,
                kCIInputAspectRatioKey: 1.0,
            ])
        }
        image = FilmDeveloper.atOrigin(image)
        return SourceImage(image: image, properties: properties, isRAW: isRAW, metering: meter(image))
    }

    /// Whole-pixel extent starting at the origin keeps later maths simple.
    static func atOrigin(_ image: CIImage) -> CIImage {
        let extent = image.extent.integral
        return image
            .transformed(by: CGAffineTransform(translationX: -extent.origin.x, y: -extent.origin.y))
            .cropped(to: CGRect(origin: .zero, size: extent.size))
    }

    /// Wraps a live video frame for the viewfinder. The frame is not metered,
    /// because the camera has already set its exposure and metering every
    /// frame would be slow.
    public func liveSource(_ image: CIImage) -> SourceImage {
        let metering = Metering(average: 0.18, median: 0.18, highlight: 1, peak: 1, suggestedGain: 1)
        return SourceImage(image: FilmDeveloper.atOrigin(image), properties: [:], isRAW: false, metering: metering)
    }

    /// Flips the frame left to right, as a mirror shows it.
    public func mirror(_ source: SourceImage) -> SourceImage {
        let flipped = source.image.transformed(by: CGAffineTransform(scaleX: -1, y: 1))
        return SourceImage(image: FilmDeveloper.atOrigin(flipped), properties: source.properties,
                           isRAW: source.isRAW, metering: source.metering)
    }

    /// Crops to the centre of the frame, as a longer lens would see it.
    /// A zoom of 2 keeps the middle half of each side. The frame is metered again.
    public func crop(_ source: SourceImage, zoom: Double) -> SourceImage {
        guard zoom > 1.001 else { return source }
        let extent = source.image.extent
        let width = (extent.width / zoom).rounded(.down)
        let height = (extent.height / zoom).rounded(.down)
        let rect = CGRect(x: ((extent.width - width) / 2).rounded(.down),
                          y: ((extent.height - height) / 2).rounded(.down),
                          width: width, height: height)
        let image = FilmDeveloper.atOrigin(source.image.cropped(to: rect))
        return SourceImage(image: image, properties: source.properties, isRAW: source.isRAW, metering: meter(image))
    }

    /// The photo as Apple renders it by default, for comparison with a stock.
    public func reference(_ url: URL, maxLongEdge: Double) throws -> CIImage {
        var image: CIImage
        if FilmDeveloper.rawExtensions.contains(url.pathExtension.lowercased()) {
            guard let raw = CIRAWFilter(imageURL: url) else { throw FilmError.unreadable(url) }
            let longEdge = max(raw.nativeSize.width, raw.nativeSize.height)
            if longEdge > 0 { raw.scaleFactor = Float(min(1, maxLongEdge / longEdge)) }
            guard let output = raw.outputImage else { throw FilmError.unreadable(url) }
            image = output
        } else {
            guard let decoded = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else {
                throw FilmError.unreadable(url)
            }
            let longEdge = max(decoded.extent.width, decoded.extent.height)
            image = decoded.applyingFilter("CILanczosScaleTransform", parameters: [
                kCIInputScaleKey: min(1, maxLongEdge / longEdge),
                kCIInputAspectRatioKey: 1.0,
            ])
        }
        return FilmDeveloper.atOrigin(image)
    }

    /// Reads the frame's brightness from a small copy of it.
    public func meter(_ image: CIImage) -> Metering {
        let longEdge = max(image.extent.width, image.extent.height)
        let small = image.applyingFilter("CILanczosScaleTransform", parameters: [
            kCIInputScaleKey: min(1, 96 / longEdge),
            kCIInputAspectRatioKey: 1.0,
        ])
        let rect = small.extent.integral.insetBy(dx: 1, dy: 1)
        let width = Int(rect.width), height = Int(rect.height)
        guard width > 0, height > 0 else {
            return Metering(average: 0.18, median: 0.18, highlight: 1, peak: 1, suggestedGain: 1)
        }
        var pixels = [Float](repeating: 0, count: width * height * 4)
        context.render(small, toBitmap: &pixels, rowBytes: width * 16, bounds: rect,
                       format: .RGBAf, colorSpace: FilmDeveloper.workingSpace)

        var lumas: [Double] = []
        lumas.reserveCapacity(width * height)
        var logSum = 0.0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let l = max(0.2290 * Double(pixels[i]) + 0.6917 * Double(pixels[i + 1]) + 0.0793 * Double(pixels[i + 2]), 0.004)
            lumas.append(l)
            logSum += log(l)
        }
        lumas.sort()
        let average = exp(logSum / Double(lumas.count))
        let median = lumas[lumas.count / 2]
        let highlight = lumas[min(lumas.count - 1, Int(Double(lumas.count) * 0.99))]

        // Move the average most of the way to a mid-tone key, within limits.
        // A full correction would turn night scenes into day.
        let key = 0.16
        let stops = min(max(log2(key / average) * 0.8, -1.5), 2.5)
        let tones = [0.2, 0.3, 0.4, 0.5, 0.6, 0.7].map { lumas[min(lumas.count - 1, Int(Double(lumas.count) * $0))] }
        return Metering(average: average, median: median, highlight: highlight,
                        peak: lumas.last ?? 1, suggestedGain: pow(2, stops), tones: tones)
    }

    // MARK: Matching the viewfinder

    /// How much highlight headroom the develop step restores to frames that were already tone mapped.
    static let renderedExpand = 0.5

    /// The brightness the viewfinder shows for a live frame, before the film curve.
    public func viewfinderReading(_ image: CIImage) -> ViewfinderReading {
        // The same highlight step the develop kernel applies to a live frame.
        func shown(_ tone: Double) -> Double {
            tone * (1 - FilmDeveloper.renderedExpand * 0.18) / max(1 - FilmDeveloper.renderedExpand * min(tone, 1), 0.05)
        }
        let metering = meter(FilmDeveloper.atOrigin(image))
        return ViewfinderReading(tones: metering.tones.map(shown), highlight: shown(metering.highlight))
    }

    /// Light brighter than this is compressed when highlights are tamed.
    /// It sits about 1.7 stops above mid grey, clear of most skin tones.
    public static let highlightKnee = 0.6
    /// The hardest compression allowed. Lower values would flatten bright detail.
    static let hardestSoftness = 0.1

    /// The roll-off that brings a negative's highlights down to the viewfinder's.
    ///
    /// The camera's live feed flattens bright areas, such as a window behind
    /// the subject. A RAW negative keeps them at full strength. `reference` is
    /// the viewfinder's highlight and `source` is the negative's, after exposure.
    /// Returns nil when the negative's highlights need no taming.
    public static func highlightSoftness(reference: Double, source: Double) -> Double? {
        let knee = highlightKnee
        let target = max(reference, knee + 0.05)
        guard source > target * 1.1 else { return nil }
        func rolled(_ softness: Double) -> Double { knee + softness * log(1 + (source - knee) / softness) }
        var low = hardestSoftness, high = 64.0
        if rolled(low) >= target { return low }
        // The curve brightens as softness grows, so search for the value that lands on the target.
        for _ in 0..<40 {
            let middle = (low * high).squareRoot()
            if rolled(middle) < target { low = middle } else { high = middle }
        }
        return (low * high).squareRoot()
    }

    /// Stops of exposure that give `source` the mid-tone brightness of `reference`.
    ///
    /// Compares the frames tone by tone and takes the middle answer. A bright
    /// window or a deep shadow then cannot pull the result, as it would an average.
    /// Returns nil when the frames are too dark to compare.
    public static func matchStops(reference: [Double], source: [Double]) -> Double? {
        guard reference.count == source.count else { return nil }
        // Tones at the meter's floor carry no information.
        let stops = zip(reference, source)
            .filter { $0 > 0.0045 && $1 > 0.0045 }
            .map { log2($0 / $1) }
            .sorted()
        guard stops.count >= 3 else { return nil }
        let middle = stops.count / 2
        let median = stops.count % 2 == 0 ? (stops[middle - 1] + stops[middle]) / 2 : stops[middle]
        return min(max(median, -5), 5)
    }

    // MARK: Developing

    public func table(for stock: FilmStock) -> FilmLUT {
        lock.lock()
        defer { lock.unlock() }
        if let cached = tables[stock] { return cached }
        let table = FilmLUT(stock: stock)
        tables[stock] = table
        return table
    }

    public func develop(_ source: SourceImage, stock: FilmStock, settings: DevelopSettings = DevelopSettings()) -> CIImage {
        let extent = source.image.extent
        let longEdge = Double(max(extent.width, extent.height))
        // Pixels per micron, treating the frame's long edge as 36 mm of film.
        let pixelsPerMicron = longEdge / 36_000

        // 1. Exposure.
        var gain = pow(2, settings.exposure)
        if settings.autoExposure { gain *= source.metering.suggestedGain }
        var image = Kernels.apply("nkExposure", extent: extent, [source.image, gain, source.isRAW ? 0.0 : FilmDeveloper.renderedExpand])
        if let softness = settings.highlightSoftness {
            image = Kernels.apply("nkRolloff", extent: extent, [image, FilmDeveloper.highlightKnee, max(softness, 0.01)])
        }

        if stock.vignette > 0 {
            let centre = CIVector(x: extent.midX, y: extent.midY)
            let invRadius = 2 / hypot(Double(extent.width), Double(extent.height))
            image = Kernels.apply("nkVignette", extent: extent, [image, centre, invRadius, stock.vignette])
        }

        // 2. Stray light. It reaches the film before development, so the stock colours it.
        if settings.finish.lightLeak {
            let side = Double(min(extent.width, extent.height))
            for leak in LightLeak.make(seed: settings.seed) {
                let centre = CIVector(x: extent.minX + leak.centre.x * extent.width,
                                      y: extent.minY + leak.centre.y * extent.height)
                image = Kernels.apply("nkLeak", extent: extent, [
                    image, centre, CIVector(x: leak.axis.dx, y: leak.axis.dy),
                    CIVector(x: 1 / (leak.reach * side), y: 1 / (leak.run * side)),
                    CIVector(x: leak.tint.x, y: leak.tint.y, z: leak.tint.z), leak.strength,
                    CIVector(x: leak.wave.dx, y: leak.wave.dy),
                ])
            }
        }
        if settings.finish.dateStamp, let text = settings.dateStamp {
            image = stamp(text, on: image, extent: extent)
        }

        // 3. Halation and diffusion.
        let halation = stock.halation.strength * settings.halation
        if halation > 0 {
            let sigma = stock.halation.radius * pixelsPerMicron
            let bright = Kernels.apply("nkHighlights", extent: extent, [image, stock.halation.threshold]).clampedToExtent()
            let core = bright.applyingGaussianBlur(sigma: sigma).cropped(to: extent)
            let tail = bright.applyingGaussianBlur(sigma: sigma * 3).cropped(to: extent)
            let tint = CIVector(x: stock.halation.tint.x, y: stock.halation.tint.y, z: stock.halation.tint.z)
            image = Kernels.apply("nkHalation", extent: extent, [image, core, tail, tint, halation])
        }
        if stock.bloom > 0 {
            let soft = image.clampedToExtent().applyingGaussianBlur(sigma: longEdge * 0.012).cropped(to: extent)
            image = Kernels.apply("nkBloom", extent: extent, [image, soft, stock.bloom])
        }

        // 4. Film response.
        let lut = table(for: stock)
        let shaped = Kernels.apply("nkShaper", extent: extent, [image, FilmLUT.shaperLow, FilmLUT.shaperHigh])
        let cube = CIFilter.colorCube()
        cube.cubeDimension = Float(lut.size)
        cube.cubeData = lut.data
        cube.inputImage = shaped
        image = (cube.outputImage ?? shaped).cropped(to: extent)

        // 5. Grain.
        let amount = stock.grain.amount * settings.grain
        if amount > 0 {
            let sigma = stock.grain.size * pixelsPerMicron
            let seed = Double(settings.seed % 60_000)
            // Two sizes of grain: single grains, and the clumps they form.
            let fine = noise(extent: extent, sigma: sigma, seed: seed)
            let coarse = noise(extent: extent, sigma: sigma * 2.5, seed: seed + 1)
            image = Kernels.apply("nkGrain", extent: extent, [
                image, fine.image, coarse.image, amount, stock.grain.chroma, fine.gain, coarse.gain,
            ])
        }

        // 6. Border. It is paper, not film, so it has no grain.
        if let paper = settings.finish.border.colour {
            let width = Finish.Border.width(around: extent.size)
            let whole = CGRect(x: 0, y: 0, width: extent.width + 2 * width, height: extent.height + 2 * width)
            let picture = CGRect(x: width, y: width, width: extent.width, height: extent.height)
            // The paper's colour as linear light, which is what the kernels work in.
            func linear(_ value: Double) -> Double {
                value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            // The kernel decides pixel by pixel what is paper. Core Image can draw the
            // steps above past the picture's edge, so a plain composite would let them show.
            let moved = image.transformed(by: CGAffineTransform(translationX: width - extent.minX, y: width - extent.minY))
            image = Kernels.apply("nkBorder", extent: whole, [
                moved, CIVector(cgRect: picture),
                CIVector(x: linear(paper.red), y: linear(paper.green), z: linear(paper.blue)),
            ])
        }
        return image
    }

    /// Burns the date into the bottom right corner, in the orange of a camera's date lamps.
    private func stamp(_ text: String, on image: CIImage, extent: CGRect) -> CIImage {
        let longEdge = Double(max(extent.width, extent.height))
        let shortEdge = Double(min(extent.width, extent.height))
        let height = longEdge * 0.018
        guard let drawn = DateStamp.mask(text, height: height) else { return image }
        let margin = shortEdge * 0.055
        let mask = CIImage(cgImage: drawn).transformed(by: CGAffineTransform(
            translationX: extent.maxX - margin - CGFloat(drawn.width), y: extent.minY + margin))
        // The lamps shine through the film's back, so the digits are a little soft and glow.
        let soft = mask.applyingGaussianBlur(sigma: height * 0.035)
        let glow = mask.applyingGaussianBlur(sigma: height * 0.3)
        return Kernels.apply("nkBurn", extent: extent, [image, soft, glow, CIVector(x: 1, y: 0.27, z: 0.03), 3.2])
    }

    /// Soft-edged noise, plus the gain that restores its deviation to 1.
    private func noise(extent: CGRect, sigma requested: Double, seed: Double) -> (image: CIImage, gain: Double) {
        // Grain finer than a pixel averages out, as it does in a small scan.
        // Render it at the smallest size a pixel can show, and make it fainter.
        let sigma = max(requested, 0.5)
        let fade = min(requested / 0.5, 1)

        let pad = CGFloat(ceil(sigma * 4) + 2)
        let white = Kernels.apply("nkNoise", extent: extent.insetBy(dx: -pad, dy: -pad), [seed])
        let image = white.applyingGaussianBlur(sigma: sigma).cropped(to: extent)
        return (image, fade / FilmDeveloper.blurredNoiseDeviation(sigma: sigma))
    }

    /// Deviation of unit white noise after a Gaussian blur: the sum of the
    /// squared weights of the 1D blur.
    static func blurredNoiseDeviation(sigma: Double) -> Double {
        let reach = Int(ceil(sigma * 5))
        var weights: [Double] = []
        for i in -reach...reach { weights.append(exp(-Double(i * i) / (2 * sigma * sigma))) }
        let total = weights.reduce(0, +)
        return weights.reduce(0) { $0 + ($1 / total) * ($1 / total) }
    }

    // MARK: Output

    public func makeCGImage(_ image: CIImage) throws -> CGImage {
        guard let result = context.createCGImage(image, from: image.extent, format: .RGBA8,
                                                 colorSpace: FilmDeveloper.outputSpace) else {
            throw FilmError.renderFailed
        }
        return result
    }

    /// A developed frame as HEIC data, ready for the photo library.
    public func heifData(_ image: CIImage, source: SourceImage? = nil, stock: FilmStock? = nil,
                         focalLength35mm: Int? = nil, quality: Double = 0.93) throws -> Data {
        var properties = metadata(from: source?.properties ?? [:], stock: stock)
        if let focalLength35mm, var exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any] {
            exif[kCGImagePropertyExifFocalLenIn35mmFilm as String] = focalLength35mm
            properties[kCGImagePropertyExifDictionary as String] = exif
        }
        let options: [CIImageRepresentationOption: Any] = [
            CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): quality,
        ]
        guard let data = context.heifRepresentation(of: image.settingProperties(properties), format: .RGBA8,
                                                    colorSpace: FilmDeveloper.outputSpace, options: options) else {
            throw FilmError.renderFailed
        }
        return data
    }

    /// Writes a developed frame. The file type follows the extension.
    public func write(_ image: CIImage, to url: URL, source: SourceImage? = nil,
                      stock: FilmStock? = nil, quality: Double = 0.93) throws {
        let tagged = image.settingProperties(metadata(from: source?.properties ?? [:], stock: stock))
        let space = FilmDeveloper.outputSpace
        let options: [CIImageRepresentationOption: Any] = [
            CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): quality,
        ]
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "heic", "heif":
            try context.writeHEIFRepresentation(of: tagged, to: url, format: .RGBA8, colorSpace: space, options: options)
        case "jpg", "jpeg":
            try context.writeJPEGRepresentation(of: tagged, to: url, colorSpace: space, options: options)
        case "png":
            try context.writePNGRepresentation(of: tagged, to: url, format: .RGBA8, colorSpace: space, options: [:])
        case "tif", "tiff":
            try context.writeTIFFRepresentation(of: tagged, to: url, format: .RGBA16, colorSpace: space, options: [:])
        default:
            throw FilmError.unsupportedOutput(ext)
        }
    }

    /// Keeps the capture details, resets orientation and records the stock used.
    private func metadata(from properties: [String: Any], stock: FilmStock?) -> [String: Any] {
        var result: [String: Any] = [:]
        let keep = [kCGImagePropertyExifDictionary, kCGImagePropertyTIFFDictionary,
                    kCGImagePropertyGPSDictionary, kCGImagePropertyExifAuxDictionary]
        for key in keep {
            if let value = properties[key as String] { result[key as String] = value }
        }
        var exif = (result[kCGImagePropertyExifDictionary as String] as? [String: Any]) ?? [:]
        exif.removeValue(forKey: kCGImagePropertyExifPixelXDimension as String)
        exif.removeValue(forKey: kCGImagePropertyExifPixelYDimension as String)
        if let stock { exif[kCGImagePropertyExifUserComment as String] = "Film: \(stock.name) (\(stock.id))" }
        result[kCGImagePropertyExifDictionary as String] = exif

        // A RAW file's TIFF block describes the RAW data layout. Keep only who made the photo and when.
        let source = (result[kCGImagePropertyTIFFDictionary as String] as? [String: Any]) ?? [:]
        var tiff: [String: Any] = [:]
        for key in [kCGImagePropertyTIFFMake, kCGImagePropertyTIFFModel, kCGImagePropertyTIFFDateTime] {
            if let value = source[key as String] { tiff[key as String] = value }
        }
        tiff[kCGImagePropertyTIFFOrientation as String] = 1
        tiff[kCGImagePropertyTIFFSoftware as String] = "Slow Film"
        result[kCGImagePropertyTIFFDictionary as String] = tiff
        result[kCGImagePropertyOrientation as String] = 1
        return result
    }
}

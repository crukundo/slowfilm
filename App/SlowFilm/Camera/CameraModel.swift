import CoreImage
import AVFoundation
import FilmKit
import Metal
import Observation
import UIKit

/// A photo between the shutter and the end of the darkroom.
struct LatentShot: Equatable {
    let id: Int
    /// What the viewfinder showed when the shutter fired.
    let picture: UIImage
    /// The same picture as a negative.
    let negative: UIImage

    /// Makes the 2 small pictures from what the viewfinder showed. Safe to call off the main thread.
    nonisolated static func make(id: Int, from shown: CIImage, colour: Bool, context: CIContext) -> LatentShot? {
        let extent = shown.extent
        guard extent.width >= 1, extent.height >= 1, !extent.isInfinite else { return nil }
        let scale = min(1, 720 / max(extent.width, extent.height))
        let picture = shown
            .transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let space = FilmDeveloper.outputSpace
        guard let first = context.createCGImage(picture, from: picture.extent, format: .RGBA8, colorSpace: space) else {
            return nil
        }

        // A negative is dark where the scene was bright, and low in contrast.
        // Colour negatives also have an orange base. The sum is done on screen values, not light values.
        // It starts from the finished picture, so the film maths runs once.
        let base: [Double] = colour ? [1, 0.60, 0.36] : [0.95, 0.96, 1]
        let negative = CIImage(cgImage: first)
            .applyingFilter("CILinearToSRGBToneCurve")
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: -0.80 * base[0], y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: -0.80 * base[1], z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: -0.80 * base[2], w: 0),
                "inputBiasVector": CIVector(x: 0.92 * base[0], y: 0.92 * base[1], z: 0.92 * base[2], w: 0),
            ])
            .applyingFilter("CISRGBToneCurveToLinear")
        guard let second = context.createCGImage(negative, from: negative.extent, format: .RGBA8, colorSpace: space) else {
            return nil
        }
        return LatentShot(id: id, picture: UIImage(cgImage: first), negative: UIImage(cgImage: second))
    }
}

/// The camera as the screens see it: lenses, film, exposure and the shutter.
@MainActor
@Observable
final class CameraModel {
    enum Status: Equatable {
        case starting
        case ready
        case denied
        case failed(String)
    }

    // The simulator has no camera. There the app shows a sample scene and
    // develops that, so every screen can still be tried.
    #if targetEnvironment(simulator)
    static let isSimulated = true
    #else
    static let isSimulated = false
    #endif

    private(set) var status: Status = .starting
    private(set) var lenses: [Lens] = []
    private(set) var lens: Lens?
    private(set) var stock: FilmStock
    /// Exposure compensation in stops.
    private(set) var exposureBias: Double = 0
    private(set) var reading: MeterReading?
    private(set) var isCapturing = false
    /// Frames still in the darkroom.
    private(set) var developing = 0
    /// Goes up by 1 for each photo, so the viewfinder can blink.
    private(set) var shutterCount = 0
    /// The newest photo still in the darkroom. The camera screen shows its negative until the photo is ready.
    private(set) var latent: LatentShot?
    /// Photos between the shutter and the end of the darkroom.
    private var shotsInHand = 0
    /// True while a photo in hand has, or is about to have, a negative to show.
    private(set) var showsNegative = false
    /// Makes the small pictures of a new photo. It is separate from the viewfinder's
    /// and the darkroom's context, so it never waits behind their work.
    @ObservationIgnored private lazy var stillContext = FilmDeveloper.makeContext()
    /// Set by the viewfinder. Gives the picture it shows now.
    @ObservationIgnored var viewfinderPicture: (() -> CIImage?)?
    /// True while the session restarts on another real camera.
    private(set) var isSwitchingCamera = false
    private(set) var proRAW: Bool
    private(set) var showGrid: Bool
    /// Draws the viewfinder through the chosen stock. Off shows the plain scene.
    private(set) var filmPreview: Bool
    /// Saves selfies flipped left to right, as the viewfinder shows them.
    private(set) var mirrorSelfies: Bool
    var notice: String?

    var isFront: Bool { lens?.isFront ?? false }

    let session = CameraSession()
    let store: FrameStore
    /// One developer for the viewfinder and the darkroom, so they share lookup tables.
    let film: FilmDeveloper
    private let darkroom: Darkroom
    private var backLenses: [Lens] = []
    private var frontLenses: [Lens] = []
    private var lastBackLens: Lens?
    private var lastFrontLens: Lens?
    private let defaults = UserDefaults.standard
    private var meterTimer: Timer?

    init(store: FrameStore) {
        self.store = store
        stock = Stocks.find(defaults.string(forKey: "stock") ?? "") ?? Stocks.lantern400
        proRAW = defaults.bool(forKey: "proRAW")
        showGrid = defaults.bool(forKey: "showGrid")
        filmPreview = defaults.object(forKey: "filmPreview") as? Bool ?? true
        mirrorSelfies = defaults.object(forKey: "mirrorSelfies") as? Bool ?? true

        let film = FilmDeveloper(context: FilmDeveloper.makeContext(device: MTLCreateSystemDefaultDevice()))
        self.film = film
        darkroom = Darkroom(developer: film)
        // Build every stock's lookup table now, off the main thread, so
        // changing stock in the viewfinder is instant.
        let first = stock
        Task.detached(priority: .userInitiated) {
            film.prepare([first] + Stocks.all)
        }
    }

    // MARK: Starting and stopping

    func start() async {
        if status == .ready {
            resume()
            return
        }
        let wanted = defaults.integer(forKey: "focalLength")

        if Self.isSimulated {
            backLenses = (Lens.options(deviceID: "wide", nativeFocalLength: 24)
                + Lens.options(deviceID: "ultra", nativeFocalLength: 13)
                + Lens.options(deviceID: "tele", nativeFocalLength: 100)).sorted { $0.focalLength < $1.focalLength }
            frontLenses = Lens.frontOptions(deviceID: "front", nativeFocalLength: 20)
            lenses = backLenses
            lens = lenses.first { $0.focalLength == wanted } ?? lenses.first { $0.focalLength == 24 }
            reading = MeterReading(iso: 64, shutter: 1.0 / 250, aperture: 1.78)
            status = .ready
            return
        }

        guard await AVCaptureDevice.requestAccess(for: .video) else {
            status = .denied
            return
        }
        var found: [Int: Lens] = [:]
        for device in CameraSession.backCameras() {
            let native = CameraSession.equivalentFocalLength(device)
            for option in Lens.options(deviceID: device.uniqueID, nativeFocalLength: native) {
                // When 2 lenses reach the same length, keep the one that crops less.
                if let existing = found[option.focalLength], existing.zoom <= option.zoom { continue }
                found[option.focalLength] = option
            }
        }
        backLenses = found.values.sorted { $0.focalLength < $1.focalLength }
        if let front = CameraSession.frontCamera() {
            frontLenses = Lens.frontOptions(deviceID: front.uniqueID, nativeFocalLength: CameraSession.equivalentFocalLength(front))
        }
        lenses = backLenses
        let main = lenses.filter { !$0.isCrop }.min { abs($0.focalLength - 24) < abs($1.focalLength - 24) }
        guard let initial = lenses.first(where: { $0.focalLength == wanted }) ?? main else {
            status = .failed("No camera was found on this device.")
            return
        }
        do {
            try await session.configure(deviceID: initial.deviceID, proRAW: proRAW)
            lens = initial
            session.alignLiveView()
            session.start()
            startMeter()
            status = .ready
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    func pause() {
        guard !Self.isSimulated else { return }
        meterTimer?.invalidate()
        meterTimer = nil
        session.stop()
    }

    func resume() {
        guard !Self.isSimulated, status == .ready else { return }
        session.start()
        startMeter()
    }

    private func startMeter() {
        meterTimer?.invalidate()
        meterTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let latest = self.session.reading()
                if latest != self.reading { self.reading = latest }
            }
        }
    }

    // MARK: Choices

    func select(_ newLens: Lens) {
        guard newLens != lens else { return }
        let previous = lens
        lens = newLens
        defaults.set(newLens.focalLength, forKey: newLens.isFront ? "frontFocalLength" : "focalLength")
        UISelectionFeedbackGenerator().selectionChanged()
        guard previous?.deviceID != newLens.deviceID else { return }
        if Self.isSimulated {
            // No camera to restart here. Show the same transition, so it can be judged.
            isSwitchingCamera = true
            Task {
                try? await Task.sleep(for: .milliseconds(350))
                isSwitchingCamera = false
            }
            return
        }
        reconfigure(for: newLens)
    }

    func select(_ newStock: FilmStock) {
        guard newStock != stock else { return }
        stock = newStock
        defaults.set(newStock.id, forKey: "stock")
        UISelectionFeedbackGenerator().selectionChanged()
    }

    func setProRAW(_ enabled: Bool) {
        proRAW = enabled
        defaults.set(enabled, forKey: "proRAW")
        if let lens, !Self.isSimulated { reconfigure(for: lens) }
    }

    /// How bright the scene is, as an exposure value at ISO 100.
    /// Compensation shifts the camera's settings, so it is taken back out.
    var sceneEV: Double? { reading.map { $0.ev100 + exposureBias } }

    var canFlip: Bool { !frontLenses.isEmpty }

    /// Switches between the back cameras and the selfie camera.
    func flip() {
        if let current = lens, current.isFront {
            lastFrontLens = current
            lenses = backLenses
            if let back = lastBackLens ?? backLenses.first(where: { !$0.isCrop }) { select(back) }
        } else if let widest = frontLenses.first {
            lastBackLens = lens
            lenses = frontLenses
            let wanted = defaults.integer(forKey: "frontFocalLength")
            select(lastFrontLens ?? frontLenses.first { $0.focalLength == wanted } ?? widest)
        }
    }

    func setFilmPreview(_ enabled: Bool) {
        filmPreview = enabled
        defaults.set(enabled, forKey: "filmPreview")
    }

    func setMirrorSelfies(_ enabled: Bool) {
        mirrorSelfies = enabled
        defaults.set(enabled, forKey: "mirrorSelfies")
    }

    func setShowGrid(_ enabled: Bool) {
        showGrid = enabled
        defaults.set(enabled, forKey: "showGrid")
    }

    private func reconfigure(for lens: Lens) {
        // The viewfinder softens while this is true, to cover the restart.
        isSwitchingCamera = true
        Task {
            do {
                try await session.configure(deviceID: lens.deviceID, proRAW: proRAW)
                session.setExposureBias(exposureBias)
                session.alignLiveView()
            } catch {
                notice = error.localizedDescription
            }
            isSwitchingCamera = false
        }
    }

    /// Moves exposure compensation in thirds of a stop, within 2 stops either way.
    func adjustExposure(thirds: Int) {
        let steps = (exposureBias * 3).rounded() + Double(thirds)
        setExposureBias(min(max(steps, -6), 6) / 3)
    }

    func resetExposure() { setExposureBias(0) }

    private func setExposureBias(_ stops: Double) {
        guard stops != exposureBias else { return }
        exposureBias = stops
        UISelectionFeedbackGenerator().selectionChanged()
        if !Self.isSimulated { session.setExposureBias(stops) }
    }

    /// Focuses and meters at a point on the full frame, 0 to 1 from the top left.
    func focus(atViewPoint point: CGPoint) {
        if !Self.isSimulated { session.focus(atViewPoint: point, mirrored: isFront) }
    }

    // MARK: Shutter

    func shoot() {
        guard status == .ready, !isCapturing, !isSwitchingCamera, let lens else { return }
        isCapturing = true
        shutterCount += 1
        shotsInHand += 1
        keepStill(of: shutterCount)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()

        // Fix the choices now. The photographer may change them while this frame develops.
        let stock = stock
        let bias = exposureBias
        let reading = reading
        // What the viewfinder shows at this instant. The photo is developed to the same brightness.
        let viewfinder = viewfinderReading(zoom: lens.zoom)
        let mirrored = lens.isFront && mirrorSelfies

        Task {
            // The negative leaves the screen when the last photo in hand is ready, or has failed.
            defer {
                shotsInHand -= 1
                if shotsInHand == 0 {
                    latent = nil
                    showsNegative = false
                }
            }
            let negative: CapturedNegative
            do {
                negative = try await captureNegative()
            } catch {
                isCapturing = false
                notice = error.localizedDescription
                return
            }
            // The shutter is free again while the darkroom works.
            isCapturing = false
            developing += 1
            defer { developing -= 1 }

            do {
                let seed = UInt32.random(in: 1...50_000)
                // Used only when the frame cannot be matched to the viewfinder.
                // The meter undoes most of a compensation made in camera, so pass the rest back.
                let fallback = Self.isSimulated ? bias : bias * 0.8
                let photo = try await darkroom.develop(
                    negative: negative.data, isRAW: negative.isRAW, stock: stock, zoom: lens.zoom,
                    exposure: fallback, matching: viewfinder, mirrored: mirrored,
                    seed: seed, focalLength: lens.focalLength)
                let frame = Frame(
                    id: UUID(), date: Date(), stockID: stock.id,
                    focalLength: lens.focalLength, nativeFocalLength: lens.nativeFocalLength, zoom: lens.zoom,
                    isRAW: negative.isRAW, negativeKind: negative.kind,
                    iso: reading?.iso ?? 0, shutter: reading?.shutter ?? 0, aperture: reading?.aperture ?? 0,
                    exposureBias: bias, developExposure: photo.exposure,
                    pixelWidth: photo.pixelWidth, pixelHeight: photo.pixelHeight, seed: seed,
                    number: store.nextNumber, isFront: lens.isFront,
                    fixedExposure: photo.fixedExposure ? true : nil, mirrored: mirrored ? true : nil,
                    highlightSoftness: photo.highlightSoftness)
                let added = try await store.add(frame, negative: negative.data, thumbnail: photo.thumbnail)
                try await PhotoLibrary.save(photo.heic)
                // The negative and its fade are only seen. This tells VoiceOver the photo is ready.
                UIAccessibility.post(notification: .announcement,
                                     argument: "Frame \(added.number ?? 0), \(stock.name), saved to Photos")
            } catch {
                notice = error.localizedDescription
            }
        }
    }

    /// Keeps what the viewfinder shows now, as the picture of this photo while it develops.
    /// The pictures are made off the main thread, so the shutter never waits for them.
    private func keepStill(of shot: Int) {
        guard let shown = viewfinderPicture?() else { return }
        showsNegative = true
        let colour = stock.kind != .blackAndWhite
        let context = stillContext
        Task.detached(priority: .userInitiated) { [weak self] in
            let still = LatentShot.make(id: shot, from: shown, colour: colour, context: context)
            await self?.show(still, of: shot)
        }
    }

    private func show(_ still: LatentShot?, of shot: Int) {
        // Too late if the photo is already developed, or a newer photo has been taken.
        guard shotsInHand > 0, shot == shutterCount else { return }
        if let still {
            latent = still
        } else if latent == nil {
            // No picture could be made. The contact sheet button shows a spinner instead.
            showsNegative = false
        }
    }

    /// Measures the newest live frame over the part of it the chosen focal length keeps.
    private func viewfinderReading(zoom: Double) -> ViewfinderReading? {
        guard !Self.isSimulated, let buffer = session.latestFrame() else { return nil }
        let image = CIImage(cvPixelBuffer: buffer)
        let extent = image.extent
        let inset = (1 - 1 / max(zoom, 1)) / 2
        return film.viewfinderReading(image.cropped(to: extent.insetBy(dx: extent.width * inset, dy: extent.height * inset)))
    }

    private func captureNegative() async throws -> CapturedNegative {
        if Self.isSimulated {
            guard let url = Bundle.main.url(forResource: "SimulatorScene", withExtension: "jpg") else {
                throw CameraError.captureFailed("The sample scene is missing.")
            }
            return CapturedNegative(data: try Data(contentsOf: url), isRAW: false, kind: "Sample")
        }
        return try await session.capture()
    }

    // MARK: Developing again

    /// A quick look at a frame in another stock.
    func preview(_ frame: Frame, stock: FilmStock) async throws -> UIImage {
        let negative = try await negativeData(frame)
        let photo = try await darkroom.develop(
            negative: negative, isRAW: frame.isRAW, stock: stock, zoom: frame.zoom,
            exposure: frame.developExposure, metered: frame.fixedExposure != true,
            highlightSoftness: frame.highlightSoftness,
            mirrored: frame.mirrored == true,
            seed: frame.seed, focalLength: frame.focalLength, maxLongEdge: 1400)
        guard let image = UIImage(data: photo.thumbnail) else { throw DarkroomError.thumbnailFailed }
        return image
    }

    /// Develops a frame again at full size, saves it to Photos and updates the roll.
    func redevelop(_ frame: Frame, stock: FilmStock) async throws {
        let negative = try await negativeData(frame)
        developing += 1
        defer { developing -= 1 }
        let photo = try await darkroom.develop(
            negative: negative, isRAW: frame.isRAW, stock: stock, zoom: frame.zoom,
            exposure: frame.developExposure, metered: frame.fixedExposure != true,
            highlightSoftness: frame.highlightSoftness,
            mirrored: frame.mirrored == true,
            seed: frame.seed, focalLength: frame.focalLength)
        var updated = frame
        updated.stockID = stock.id
        updated.pixelWidth = photo.pixelWidth
        updated.pixelHeight = photo.pixelHeight
        try store.update(updated, thumbnail: photo.thumbnail)
        try await PhotoLibrary.save(photo.heic)
    }

    // MARK: One-off clean-up

    /// Develops again every frame that was saved with a border, so its picture has none.
    ///
    /// Slow Film offered light leaks, date stamps and borders for part of 28 December 2026.
    /// They are gone, but frames taken with a border kept it. The negative never had one,
    /// so developing the frame again gives the plain photo. Nothing is added to Photos.
    /// This runs until it has finished once, then never again.
    func removeLeftoverBorders() async {
        let key = "leftoverBordersRemoved"
        guard !defaults.bool(forKey: key) else { return }
        var finished = true
        for id in store.inOrder.map(\.id) {
            guard let frame = store.frame(id) else { continue }
            let url = store.thumbnailURL(frame)
            let bordered = await Task.detached(priority: .utility) { Darkroom.hasBorder(url: url) }.value
            guard bordered else { continue }
            do {
                let negative = try await negativeData(frame)
                let photo = try await darkroom.develop(
                    negative: negative, isRAW: frame.isRAW, stock: frame.stock, zoom: frame.zoom,
                    exposure: frame.developExposure, metered: frame.fixedExposure != true,
                    highlightSoftness: frame.highlightSoftness,
                    mirrored: frame.mirrored == true,
                    seed: frame.seed, focalLength: frame.focalLength)
                // The frame may have been deleted, or developed again, while this one was in the darkroom.
                guard var updated = store.frame(id), updated.stockID == frame.stockID else { continue }
                updated.pixelWidth = photo.pixelWidth
                updated.pixelHeight = photo.pixelHeight
                try store.update(updated, thumbnail: photo.thumbnail)
            } catch {
                // Try this frame again the next time the app opens.
                finished = false
            }
        }
        if finished { defaults.set(true, forKey: key) }
    }

    private func negativeData(_ frame: Frame) async throws -> Data {
        let url = store.negativeURL(frame)
        return try await Task.detached(priority: .userInitiated) {
            try Data(contentsOf: url, options: .mappedIfSafe)
        }.value
    }
}

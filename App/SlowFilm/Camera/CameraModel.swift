import CoreImage
import AVFoundation
import FilmKit
import LockedCameraCapture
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

    /// The longest side of the 2 pictures, in pixels. They are only seen small, and in flight.
    private static let longEdge: CGFloat = 720

    /// Makes the 2 small pictures from what the viewfinder showed. Safe to call off the main thread.
    nonisolated static func make(id: Int, from shown: CIImage, colour: Bool, context: CIContext) -> LatentShot? {
        let extent = shown.extent
        guard extent.width >= 1, extent.height >= 1, !extent.isInfinite else { return nil }
        let scale = min(1, longEdge / max(extent.width, extent.height))
        let picture = shown
            .transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let space = FilmDeveloper.outputSpace
        guard let first = context.createCGImage(picture, from: picture.extent, format: .RGBA8, colorSpace: space) else {
            return nil
        }

        // The sum is done on screen values, not light values.
        // It starts from the finished picture, so the film maths runs once.
        let base = Theme.Negative.base(colour: colour)
        let slope = -Theme.Negative.contrast, lift = 0.92
        let negative = CIImage(cgImage: first)
            .applyingFilter("CILinearToSRGBToneCurve")
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: slope * base.red, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: slope * base.green, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: slope * base.blue, w: 0),
                "inputBiasVector": CIVector(x: lift * base.red, y: lift * base.green, z: lift * base.blue, w: 0),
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
    /// Exposure compensation in thirds of a stop. It runs 2 stops either way.
    private(set) var exposureThirds = 0
    static let exposureRange = -6...6
    /// Exposure compensation in stops.
    var exposureBias: Double { Double(exposureThirds) / 3 }
    /// Whether focus and exposure are held at a point. A hold lasts until the next tap or change of camera.
    enum Hold { case free, settling, held }
    private(set) var hold = Hold.free
    @ObservationIgnored private var holding: Task<Void, Never>?
    /// How far the controls turn to stay upright when the phone is turned, in degrees.
    /// The screen itself stays put, as in the phone's own camera.
    private(set) var turn: Double = 0
    private(set) var reading: MeterReading?
    private(set) var isCapturing = false
    /// Frames still in the darkroom.
    private(set) var developing = 0
    /// Goes up by 1 for each photo, so the viewfinder can blink.
    private(set) var shutterCount = 0
    /// The newest photo still in the darkroom. The camera screen shows its negative until the photo is ready.
    private(set) var latent: LatentShot?
    /// Photos between the shutter and the end of the darkroom.
    /// On the Lock Screen they stay in hand, because the app develops them later.
    private(set) var shotsInHand = 0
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
    /// Fires the flash with each photo.
    private(set) var flash: Bool
    /// Shows ISO, shutter time, aperture and light level on the viewfinder, beside the exposure ruler.
    private(set) var showMeter: Bool
    /// Names lenses by focal length. Off names them as the phone's own camera does: 0.5×, 1×, 2×.
    private(set) var lensesInMillimetres: Bool
    /// True when the camera in use has a flash.
    private(set) var canFlash = false
    var notice: String?

    var isFront: Bool { lens?.isFront ?? false }

    let session = CameraSession()
    let store: FrameStore
    /// Set when the camera runs from the Lock Screen.
    let handoff: Handoff?
    /// True while the app is at the front.
    @ObservationIgnored private var isActive = false {
        didSet { if isActive { lookForWaiting() } }
    }
    @ObservationIgnored private var looking: Task<Void, Never>?
    /// When to look for photos from the Lock Screen, counted from the app coming to the front.
    /// The phone hands them over a moment later, and does not always say when it has.
    private static let looks: [Duration] = [.zero, .seconds(0.5), .seconds(1), .seconds(2), .seconds(4)]
    /// True when photos from the Lock Screen may be waiting.
    @ObservationIgnored private var hasWaiting = false
    @ObservationIgnored private var isCollecting = false
    /// One developer for the viewfinder and the darkroom, so they share lookup tables.
    let film: FilmDeveloper
    private let darkroom: Darkroom
    @ObservationIgnored private var backLenses: [Lens] = [] {
        didSet { mainLens = backLenses.filter { !$0.isCrop }.min { abs($0.focalLength - 24) < abs($1.focalLength - 24) } }
    }
    /// The back lens the phone's own camera calls 1×: the real lens nearest 24 mm.
    private var mainLens: Lens?
    private var frontLenses: [Lens] = []
    private var lastBackLens: Lens?
    private var lastFrontLens: Lens?
    private let defaults = UserDefaults.standard
    // The 3 taps the camera gives: a choice, a firm stop and the shutter.
    private let tick = UISelectionFeedbackGenerator()
    private let thud = UIImpactFeedbackGenerator(style: .rigid)
    private let click = UIImpactFeedbackGenerator(style: .medium)
    private var meterTimer: Timer?

    /// A choice that is on or off. Each is saved under its own name.
    enum Switch: String {
        case proRAW, showGrid, filmPreview, mirrorSelfies, flash, showMeter, lensesInMillimetres
    }

    /// The names the photographer's other choices are saved under.
    private enum Key {
        static let stock = "stock"
        static let focalLength = "focalLength"
        static let frontFocalLength = "frontFocalLength"
    }

    /// Puts the app's choices in place for a camera on the Lock Screen. Call before that camera is made.
    static func adopt(_ choices: CameraChoices) {
        let defaults = UserDefaults.standard
        defaults.set(choices.stockID, forKey: Key.stock)
        defaults.set(choices.focalLength, forKey: Key.focalLength)
        defaults.set(choices.frontFocalLength, forKey: Key.frontFocalLength)
        defaults.set(choices.proRAW, forKey: Switch.proRAW.rawValue)
        defaults.set(choices.showGrid, forKey: Switch.showGrid.rawValue)
        defaults.set(choices.filmPreview, forKey: Switch.filmPreview.rawValue)
        defaults.set(choices.mirrorSelfies, forKey: Switch.mirrorSelfies.rawValue)
        defaults.set(choices.flash, forKey: Switch.flash.rawValue)
        defaults.set(choices.showMeter, forKey: Switch.showMeter.rawValue)
        defaults.set(choices.lensesInMillimetres, forKey: Switch.lensesInMillimetres.rawValue)
    }

    /// Passes the choices to the camera on the Lock Screen, which cannot read them from the app.
    private func shareChoices() {
        guard handoff == nil else { return }
        let choices = CameraChoices(
            stockID: stock.id, focalLength: defaults.integer(forKey: Key.focalLength),
            frontFocalLength: defaults.integer(forKey: Key.frontFocalLength),
            proRAW: proRAW, showGrid: showGrid, filmPreview: filmPreview, mirrorSelfies: mirrorSelfies,
            flash: flash, showMeter: showMeter, lensesInMillimetres: lensesInMillimetres)
        Task { try? await OpenCamera.updateAppContext(choices) }
    }

    init(store: FrameStore, handoff: Handoff? = nil) {
        self.store = store
        self.handoff = handoff
        stock = Stocks.find(defaults.string(forKey: Key.stock) ?? "") ?? Stocks.lantern400
        proRAW = defaults.bool(forKey: Switch.proRAW.rawValue)
        showGrid = defaults.bool(forKey: Switch.showGrid.rawValue)
        filmPreview = defaults.object(forKey: Switch.filmPreview.rawValue) as? Bool ?? true
        mirrorSelfies = defaults.object(forKey: Switch.mirrorSelfies.rawValue) as? Bool ?? true
        flash = defaults.bool(forKey: Switch.flash.rawValue)
        showMeter = defaults.bool(forKey: Switch.showMeter.rawValue)
        lensesInMillimetres = defaults.bool(forKey: Switch.lensesInMillimetres.rawValue)

        let film = FilmDeveloper(context: FilmDeveloper.makeContext(device: MTLCreateSystemDefaultDevice()))
        self.film = film
        darkroom = Darkroom(developer: film)
        // Build every stock's lookup table now, off the main thread, so
        // changing stock in the viewfinder is instant.
        let first = stock
        Task.detached(priority: .userInitiated) {
            film.prepare([first] + Stocks.all)
        }
        shareChoices()
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        if handoff != nil {
            // The Lock Screen camera turns its own photos. It needs a turn from the start, even lying flat.
            session.setDeviceTurn(0)
        } else {
            // Photos from the Lock Screen can arrive a moment after the app opens.
            Task {
                for await _ in LockedCameraCaptureManager.shared.sessionContentUpdates { await collectWaiting() }
            }
        }
        followTurn()
    }

    // MARK: Starting and stopping

    func start() async {
        if status == .ready {
            resume()
            return
        }
        isActive = true
        let wanted = defaults.integer(forKey: Key.focalLength)

        if Self.isSimulated {
            backLenses = (Lens.options(deviceID: "wide", nativeFocalLength: 24)
                + Lens.options(deviceID: "ultra", nativeFocalLength: 13)
                + Lens.options(deviceID: "tele", nativeFocalLength: 100)).sorted { $0.focalLength < $1.focalLength }
            frontLenses = Lens.frontOptions(deviceID: "front", nativeFocalLength: 20)
            lenses = backLenses
            lens = lenses.first { $0.focalLength == wanted } ?? lenses.first { $0.focalLength == 24 }
            reading = MeterReading(iso: 64, shutter: 1.0 / 250, aperture: 1.78)
            // No flash here. Offer one, so the button and the developing can be judged.
            canFlash = true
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
        guard let initial = lenses.first(where: { $0.focalLength == wanted }) ?? mainLens else {
            status = .failed("No camera was found on this device.")
            return
        }
        do {
            try await session.configure(deviceID: initial.deviceID, proRAW: proRAW)
            canFlash = session.canFlash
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
        isActive = false
        // A hold ends when the photographer leaves. The light may have changed when they come back.
        if hold != .free, !Self.isSimulated { session.free() }
        release()
        guard !Self.isSimulated else { return }
        meterTimer?.invalidate()
        meterTimer = nil
        session.stop()
    }

    func resume() {
        isActive = true
        followTurn()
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
        defaults.set(newLens.focalLength, forKey: newLens.isFront ? Key.frontFocalLength : Key.focalLength)
        shareChoices()
        tick.selectionChanged()
        guard previous?.deviceID != newLens.deviceID else { return }
        release()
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

    /// The lens names the row shows. Named by zoom, a real lens and its small crops share
    /// 1 name, as on the phone's own camera. Named by focal length, each has its own.
    var lensStops: [[Lens]] {
        var stops: [[Lens]] = []
        if !lensesInMillimetres {
            for lens in lenses {
                if lens.isCrop, lens.zoom < 2, stops.last?.first?.deviceID == lens.deviceID {
                    stops[stops.count - 1].append(lens)
                } else {
                    stops.append([lens])
                }
            }
        }
        // A single name would hide that there is a choice, as on the selfie camera.
        return stops.count > 1 ? stops : lenses.map { [$0] }
    }

    /// Picks the first lens under a name. On the name already chosen, steps through its crops.
    func select(from stop: [Lens]) {
        let next = lens.flatMap { stop.firstIndex(of: $0) }.map { ($0 + 1) % stop.count } ?? 0
        select(stop[next])
    }

    func select(_ newStock: FilmStock) {
        guard newStock != stock else { return }
        stock = newStock
        defaults.set(newStock.id, forKey: Key.stock)
        shareChoices()
        tick.selectionChanged()
    }

    /// Moves to the next film on the dial, or the one before. The dial loops.
    func stepStock(by offset: Int) {
        guard let index = Stocks.all.firstIndex(where: { $0.id == stock.id }) else { return }
        let count = Stocks.all.count
        select(Stocks.all[((index + offset) % count + count) % count])
    }

    /// Turns a choice on or off, saves it and shares it with the camera on the Lock Screen.
    func set(_ choice: Switch, to enabled: Bool) {
        switch choice {
        case .proRAW: proRAW = enabled
        case .showGrid: showGrid = enabled
        case .filmPreview: filmPreview = enabled
        case .mirrorSelfies: mirrorSelfies = enabled
        case .flash: flash = enabled
        case .showMeter: showMeter = enabled
        case .lensesInMillimetres: lensesInMillimetres = enabled
        }
        defaults.set(enabled, forKey: choice.rawValue)
        shareChoices()
        if choice == .flash { tick.selectionChanged() }
        // The camera is set up for one kind of negative, so it starts again for the other.
        if choice == .proRAW, let lens, !Self.isSimulated {
            release()
            reconfigure(for: lens)
        }
    }

    var canFlip: Bool { !frontLenses.isEmpty }

    /// A lens's zoom as the phone's own camera counts it. The main back lens is 1, and so is the selfie camera's own lens.
    func magnification(of lens: Lens) -> Double {
        let base = lens.isFront ? lens.nativeFocalLength : mainLens?.focalLength ?? lens.nativeFocalLength
        return Double(lens.focalLength) / Double(base)
    }

    /// Switches between the back cameras and the selfie camera.
    func flip() {
        if let current = lens, current.isFront {
            lastFrontLens = current
            lenses = backLenses
            if let back = lastBackLens ?? backLenses.first(where: { !$0.isCrop }) { select(back) }
        } else if let widest = frontLenses.first {
            lastBackLens = lens
            lenses = frontLenses
            let wanted = defaults.integer(forKey: Key.frontFocalLength)
            select(lastFrontLens ?? frontLenses.first { $0.focalLength == wanted } ?? widest)
        }
    }

    private func reconfigure(for lens: Lens) {
        // The viewfinder softens while this is true, to cover the restart.
        isSwitchingCamera = true
        Task {
            do {
                try await session.configure(deviceID: lens.deviceID, proRAW: proRAW)
                canFlash = session.canFlash
                session.setExposureBias(exposureBias)
                session.alignLiveView()
            } catch {
                notice = error.localizedDescription
            }
            isSwitchingCamera = false
        }
    }

    /// Reads which way up the phone is held, and turns the controls the short way round to match.
    func followTurn() {
        let wanted: Double
        switch UIDevice.current.orientation {
        case .portrait: wanted = 0
        case .landscapeLeft: wanted = 90
        case .portraitUpsideDown: wanted = 180
        case .landscapeRight: wanted = 270
        // Lying flat says nothing about the turn. Keep the last one.
        default: return
        }
        if handoff != nil { session.setDeviceTurn(wanted) }
        let change = (wanted - turn).truncatingRemainder(dividingBy: 360)
        turn += change > 180 ? change - 360 : change < -180 ? change + 360 : change
    }

    /// Sets exposure compensation in thirds of a stop, kept within its range.
    func setExposure(thirds: Int) {
        let range = Self.exposureRange
        let thirds = min(max(thirds, range.lowerBound), range.upperBound)
        guard thirds != exposureThirds else { return }
        exposureThirds = thirds
        // A whole stop lands harder than the thirds between.
        if thirds % 3 == 0 { thud.impactOccurred() } else { tick.selectionChanged() }
        if !Self.isSimulated { session.setExposureBias(exposureBias) }
    }

    /// Focuses and meters at a point on the full frame, 0 to 1 from the top left. Ends a hold.
    func focus(atViewPoint point: CGPoint) {
        release()
        if !Self.isSimulated { session.focus(atViewPoint: point, mirrored: isFront) }
    }

    /// Focuses and meters at a point, then holds both there.
    func hold(atViewPoint point: CGPoint) {
        release()
        hold = .settling
        let mirrored = isFront
        holding = Task {
            if Self.isSimulated {
                // No camera to settle here. Wait as long, so the mark can be judged.
                try? await Task.sleep(for: .milliseconds(400))
            } else {
                await session.hold(atViewPoint: point, mirrored: mirrored)
            }
            guard !Task.isCancelled else { return }
            hold = .held
            thud.impactOccurred()
            AccessibilityNotification.Announcement("Focus and exposure held").post()
        }
    }

    private func release() {
        holding?.cancel()
        holding = nil
        hold = .free
    }

    // MARK: Shutter

    func shoot() {
        guard status == .ready, !isCapturing, !isSwitchingCamera, let lens else { return }
        isCapturing = true
        shutterCount += 1
        shotsInHand += 1
        keepStill(of: shutterCount)
        click.impactOccurred()

        // Fix the choices now. The photographer may change them while this frame develops.
        let stock = stock
        let bias = exposureBias
        let reading = reading
        // What the viewfinder shows at this instant. The photo is developed to the same brightness.
        let viewfinder = viewfinderReading(zoom: lens.zoom)
        let mirrored = lens.isFront && mirrorSelfies
        let flash = flash && canFlash

        Task {
            // A photo from the Lock Screen stays in hand, as a negative, until the app develops it.
            var isWaiting = false
            // The negative leaves the screen when the last photo in hand is ready, or has failed.
            defer {
                if !isWaiting {
                    shotsInHand -= 1
                    if shotsInHand == 0 {
                        latent = nil
                        showsNegative = false
                    }
                }
            }
            let negative: CapturedNegative
            do {
                negative = try await captureNegative(flash: flash)
            } catch {
                isCapturing = false
                notice = error.localizedDescription
                return
            }
            // The shutter is free again while the darkroom works.
            isCapturing = false
            let shot = Shot(
                date: Date(), stockID: stock.id, focalLength: lens.focalLength,
                nativeFocalLength: lens.nativeFocalLength, zoom: lens.zoom, isFront: lens.isFront, mirrored: mirrored,
                exposureBias: bias, iso: reading?.iso ?? 0, shutter: reading?.shutter ?? 0,
                aperture: reading?.aperture ?? 0, viewfinder: viewfinder, isRAW: negative.isRAW,
                negativeKind: negative.kind, flash: negative.flash ? true : nil)
            do {
                if let handoff {
                    // A RAW negative is tens of megabytes. Writing it on the main thread would freeze the screen.
                    try await Task.detached(priority: .userInitiated) {
                        try WaitingShots.add(shot, negative: negative.data, to: handoff.folder)
                    }.value
                    isWaiting = true
                } else {
                    try await develop(shot, negative: negative.data)
                }
            } catch {
                notice = error.localizedDescription
            }
        }
    }

    /// Develops a photo, adds it to the roll and saves it to Photos.
    private func develop(_ shot: Shot, negative: Data, waiting entry: WaitingShots.Entry? = nil) async throws {
        developing += 1
        defer { developing -= 1 }
        let stock = Stocks.find(shot.stockID) ?? stock
        let seed = UInt32.random(in: 1...50_000)
        let flash = shot.flash == true
        // The exposure is used only when the frame cannot be matched to the viewfinder.
        // The meter undoes most of a compensation made in camera, so pass the rest back.
        // A flash photo keeps the exposure the phone gave it. The viewfinder showed the scene
        // without the flash, and the meter would lift the dark behind the subject.
        let development = Development(
            stock: stock, zoom: shot.zoom, mirrored: shot.mirrored, seed: seed, focalLength: shot.focalLength,
            exposure: flash ? 0 : Self.isSimulated ? shot.exposureBias : shot.exposureBias * 0.8,
            metered: !flash)
        let photo = try await darkroom.develop(negative, isRAW: shot.isRAW, as: development,
                                               matching: flash ? nil : shot.viewfinder)
        let frame = Frame(
            id: UUID(), date: shot.date, stockID: stock.id,
            focalLength: shot.focalLength, nativeFocalLength: shot.nativeFocalLength, zoom: shot.zoom,
            isRAW: shot.isRAW, negativeKind: shot.negativeKind,
            iso: shot.iso, shutter: shot.shutter, aperture: shot.aperture,
            exposureBias: shot.exposureBias, developExposure: photo.exposure,
            pixelWidth: photo.pixelWidth, pixelHeight: photo.pixelHeight, seed: seed,
            number: store.nextNumber, isFront: shot.isFront,
            fixedExposure: photo.fixedExposure ? true : nil, mirrored: shot.mirrored ? true : nil,
            highlightSoftness: photo.highlightSoftness, flash: shot.flash)
        let added = try await store.add(frame, negative: negative, thumbnail: photo.thumbnail)
        // The photo is on the roll now. Its copy from the Lock Screen goes, so it is never developed twice.
        if let entry { WaitingShots.remove(entry) }
        try await PhotoLibrary.save(photo.heic)
        // The negative and its fade are only seen. This tells VoiceOver the photo is ready.
        UIAccessibility.post(notification: .announcement,
                             argument: "Frame \(added.number ?? 0), \(stock.name), saved to Photos")
    }

    private func lookForWaiting() {
        guard handoff == nil else { return }
        looking?.cancel()
        looking = Task {
            for wait in Self.looks {
                try? await Task.sleep(for: wait)
                guard !Task.isCancelled else { return }
                await collectWaiting()
            }
        }
    }

    /// Develops the photos taken from the Lock Screen, oldest first.
    ///
    /// It works only while the app is at the front. The phone is unlocked then,
    /// so no camera on the Lock Screen is using these folders.
    private func collectWaiting() async {
        guard handoff == nil else { return }
        hasWaiting = true
        guard !isCollecting else { return }
        isCollecting = true
        defer { isCollecting = false }
        // A folder can arrive while another is being developed. The loop then goes round again.
        while hasWaiting, isActive {
            hasWaiting = false
            for folder in LockedCameraCaptureManager.shared.sessionContentURLs {
                for entry in WaitingShots.all(in: folder) {
                    do {
                        let negative = try await Task.detached(priority: .userInitiated) {
                            try Data(contentsOf: entry.negative, options: .mappedIfSafe)
                        }.value
                        try await develop(entry.shot, negative: negative, waiting: entry)
                    } catch {
                        notice = error.localizedDescription
                    }
                }
                guard isActive else {
                    hasWaiting = true
                    return
                }
                // The phone deletes a folder once the app says it is finished with it.
                // A photo that failed stays in its folder, to be tried the next time the app opens.
                if WaitingShots.all(in: folder).isEmpty {
                    try? await LockedCameraCaptureManager.shared.invalidateSessionContent(at: folder)
                }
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

    private func captureNegative(flash: Bool) async throws -> CapturedNegative {
        if Self.isSimulated {
            guard let url = Bundle.main.url(forResource: "SimulatorScene", withExtension: "jpg") else {
                throw CameraError.captureFailed("The sample scene is missing.")
            }
            return CapturedNegative(data: try Data(contentsOf: url), isRAW: false, kind: "Sample", flash: flash)
        }
        return try await session.capture(flash: flash)
    }

    // MARK: Developing again

    /// A quick look at a frame in another stock.
    func preview(_ frame: Frame, stock: FilmStock) async throws -> UIImage {
        try await darkroom.preview(negativeData(frame), isRAW: frame.isRAW, as: frame.development(in: stock))
    }

    /// Develops a frame again at full size, saves it to Photos and updates the roll.
    func redevelop(_ frame: Frame, stock: FilmStock) async throws {
        let negative = try await negativeData(frame)
        developing += 1
        defer { developing -= 1 }
        let photo = try await darkroom.develop(negative, isRAW: frame.isRAW, as: frame.development(in: stock))
        var updated = frame
        updated.stockID = stock.id
        updated.pixelWidth = photo.pixelWidth
        updated.pixelHeight = photo.pixelHeight
        try store.update(updated, thumbnail: photo.thumbnail)
        try await PhotoLibrary.save(photo.heic)
    }

    /// A frame developed at full size as a file to share. Photos and the roll are left as they are.
    func shareFile(_ frame: Frame, stock: FilmStock) async throws -> URL {
        let name = "Slow Film \(stock.name) frame \(frame.number ?? 0)"
        return try await darkroom.shareFile(negativeData(frame), isRAW: frame.isRAW,
                                            as: frame.development(in: stock), named: name)
    }

    private func negativeData(_ frame: Frame) async throws -> Data {
        let url = store.negativeURL(frame)
        return try await Task.detached(priority: .userInitiated) {
            try Data(contentsOf: url, options: .mappedIfSafe)
        }.value
    }
}

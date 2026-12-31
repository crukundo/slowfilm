import AVFoundation
import UIKit

/// What the camera's own meter has chosen.
struct MeterReading: Equatable {
    var iso: Double
    /// Shutter time in seconds.
    var shutter: Double
    var aperture: Double

    /// Exposure value at ISO 100: one number for how bright the scene is.
    var ev100: Double { log2(aperture * aperture / shutter) - log2(iso / 100) }
}

/// The undeveloped photo, as the camera delivers it.
struct CapturedNegative {
    let data: Data
    let isRAW: Bool
    /// "Bayer RAW", "ProRAW" or "HEIC".
    let kind: String
    /// True when the flash fired.
    let flash: Bool
}

enum CameraError: LocalizedError {
    case noCamera
    case cannotConfigure
    case captureFailed(String)

    var errorDescription: String? {
        switch self {
        case .noCamera: return "No camera was found."
        case .cannotConfigure: return "The camera could not be set up."
        case .captureFailed(let reason): return "The photo was not taken. \(reason)"
        }
    }
}

/// Owns the capture session. All session work runs on one background queue.
final class CameraSession: NSObject, @unchecked Sendable {
    let session = AVCaptureSession()

    /// Receives each live frame for the viewfinder. Called on a background queue.
    /// Set it before the session starts.
    var onFrame: ((CVPixelBuffer) -> Void)?

    private let queue = DispatchQueue(label: "slowfilm.camera")
    private let videoQueue = DispatchQueue(label: "slowfilm.camera.video", qos: .userInteractive)
    private let output = AVCapturePhotoOutput()
    private let videoOutput = AVCaptureVideoDataOutput()
    private var input: AVCaptureDeviceInput?
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var delegates: [Int64: PhotoDelegate] = [:]

    /// The layer that shows the live view. Set on the main thread.
    weak var liveLayer: CALayer?
    private var liveCoordinator: AVCaptureDevice.RotationCoordinator?
    private var liveObservation: NSKeyValueObservation?

    private let lock = NSLock()
    private var liveAngle: CGFloat = 90
    /// How far the phone is turned from upright, in degrees. Nil unless `followDeviceTurn` was called.
    private var deviceTurn: CGFloat?
    private var turnObservation: NSObjectProtocol?
    private var newestFrame: CVPixelBuffer?
    private var currentDevice: AVCaptureDevice?
    private var flashSupported = false
    /// True when the camera in use has a flash. The selfie camera's flash is the screen.
    var canFlash: Bool {
        lock.lock()
        defer { lock.unlock() }
        return flashSupported
    }
    private var device: AVCaptureDevice? {
        lock.lock()
        defer { lock.unlock() }
        return currentDevice
    }

    // MARK: Lenses

    /// The real lenses on the back of the phone, one device each.
    /// Single lenses are used because Bayer RAW is not offered on combined cameras.
    static func backCameras() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInUltraWideCamera, .builtInWideAngleCamera, .builtInTelephotoCamera],
            mediaType: .video, position: .back
        ).devices
    }

    static func frontCamera() -> AVCaptureDevice? {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .builtInUltraWideCamera, .builtInTrueDepthCamera],
            mediaType: .video, position: .front
        ).devices.first
    }

    /// Focal length in 35 mm terms.
    static func equivalentFocalLength(_ device: AVCaptureDevice) -> Double {
        if #available(iOS 26.0, *) {
            let nominal = Double(device.nominalFocalLengthIn35mmFilm)
            if nominal > 0 { return nominal }
        }
        // Older systems: work it out from the horizontal field of view of a 4:3 frame.
        let halfAngle = Double(device.activeFormat.videoFieldOfView) * .pi / 360
        let estimate = 17.3 / tan(halfAngle)
        if estimate.isFinite, estimate > 5 { return estimate }
        switch device.deviceType {
        case .builtInUltraWideCamera: return 13
        case .builtInTelephotoCamera: return 77
        default: return 26
        }
    }

    // MARK: Session

    func configure(deviceID: String, proRAW: Bool) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    try self.configureOnQueue(deviceID: deviceID, proRAW: proRAW)
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func configureOnQueue(deviceID: String, proRAW: Bool) throws {
        guard let device = AVCaptureDevice(uniqueID: deviceID) else { throw CameraError.noCamera }

        session.beginConfiguration()
        session.sessionPreset = .photo
        if let input {
            session.removeInput(input)
            self.input = nil
        }
        do {
            let newInput = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(newInput) else { throw CameraError.cannotConfigure }
            session.addInput(newInput)
            input = newInput
            if !session.outputs.contains(output) {
                guard session.canAddOutput(output) else { throw CameraError.cannotConfigure }
                session.addOutput(output)
            }
            // Live frames for the viewfinder. The viewfinder draws them through the film stock.
            if !session.outputs.contains(videoOutput), session.canAddOutput(videoOutput) {
                videoOutput.alwaysDiscardsLateVideoFrames = true
                videoOutput.setSampleBufferDelegate(self, queue: videoQueue)
                session.addOutput(videoOutput)
            }
        } catch {
            session.commitConfiguration()
            throw error
        }

        // A camera may come back as it was left. Free it, so a hold never outlives a change of lens.
        if (try? device.lockForConfiguration()) != nil {
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
            device.unlockForConfiguration()
        }

        let capture = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
        rotation = capture
        if let connection = videoOutput.connection(with: .video) {
            // A first guess at the turn that makes live frames upright. Sensors
            // are not all mounted the same way, so `alignLiveView` corrects it.
            let guess: CGFloat = device.position == .front ? capture.videoRotationAngleForHorizonLevelCapture : 90
            if connection.isVideoRotationAngleSupported(guess) {
                connection.videoRotationAngle = guess
                setLiveAngle(guess)
            }
            // The selfie view is mirrored, as a mirror would show it. Saved photos are not.
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = device.position == .front
            }
        }
        session.commitConfiguration()

        // These depend on the format the session has just chosen. Setting them
        // in one step restarts the camera once, not once for each.
        let wantsProRAW = proRAW && output.isAppleProRAWSupported
        let largest = device.activeFormat.supportedMaxPhotoDimensions.max {
            Int($0.width) * Int($0.height) < Int($1.width) * Int($1.height)
        }
        let current = output.maxPhotoDimensions
        let needsSize = largest.map { $0.width != current.width || $0.height != current.height } ?? false
        if needsSize || output.isAppleProRAWEnabled != wantsProRAW || output.maxPhotoQualityPrioritization != .quality {
            session.beginConfiguration()
            output.maxPhotoQualityPrioritization = .quality
            output.isAppleProRAWEnabled = wantsProRAW
            if let largest { output.maxPhotoDimensions = largest }
            session.commitConfiguration()
        }

        lock.lock()
        currentDevice = device
        flashSupported = output.supportedFlashModes.contains(.on)
        lock.unlock()
    }

    private func setLiveAngle(_ angle: CGFloat) {
        lock.lock()
        liveAngle = angle
        lock.unlock()
    }

    /// Reads which way up the phone is held from the device, for the photos it takes.
    ///
    /// The Lock Screen camera needs this. There the system's own angle for a level
    /// photo stays at 0, however the phone is held.
    @MainActor
    func followDeviceTurn() {
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        setDeviceTurn(0)
        readDeviceTurn()
        turnObservation = NotificationCenter.default.addObserver(
            forName: UIDevice.orientationDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.readDeviceTurn() }
        }
    }

    @MainActor
    private func readDeviceTurn() {
        // Lying flat says nothing about the turn. Keep the last one.
        if let turn = Self.turn(for: UIDevice.current.orientation) { setDeviceTurn(turn) }
    }

    /// How far a phone is turned from upright, in degrees. A phone lying flat gives no answer.
    static func turn(for orientation: UIDeviceOrientation) -> CGFloat? {
        switch orientation {
        case .portrait: 0
        case .landscapeLeft: 90
        case .portraitUpsideDown: 180
        case .landscapeRight: 270
        default: nil
        }
    }

    private func setDeviceTurn(_ turn: CGFloat) {
        lock.lock()
        deviceTurn = turn
        lock.unlock()
    }

    /// The turn that makes a photo level, for the way the phone is held now.
    private func captureAngle() -> CGFloat? {
        lock.lock()
        let turn = deviceTurn
        let upright = liveAngle
        let isFront = currentDevice?.position == .front
        lock.unlock()
        guard let turn else { return rotation?.videoRotationAngleForHorizonLevelCapture }
        // The live view's angle is right for an upright phone.
        // A back camera's picture turns against the phone. A selfie camera's turns with it.
        return (upright + (isFront ? turn : -turn) + 360).truncatingRemainder(dividingBy: 360)
    }

    /// Asks the system which turn makes this camera upright in the live view,
    /// and applies it. Call on the main thread after `configure`, and when the
    /// live view joins a window.
    @MainActor
    func alignLiveView() {
        // Back cameras on an iPhone always need the same quarter turn, which
        // `configure` has applied. Selfie sensors vary by model, so ask.
        // The system can only answer once the layer is on screen.
        guard let device, device.position == .front, let layer = liveLayer, layer.superlayer != nil else {
            liveObservation = nil
            return
        }
        liveObservation = nil
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: layer)
        liveCoordinator = coordinator
        liveObservation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) { [weak self] coordinator, _ in
            let angle = coordinator.videoRotationAngleForHorizonLevelPreview
            self?.queue.async {
                guard let self, let connection = self.videoOutput.connection(with: .video),
                      connection.isVideoRotationAngleSupported(angle),
                      connection.videoRotationAngle != angle else { return }
                connection.videoRotationAngle = angle
                self.setLiveAngle(angle)
            }
        }
    }

    func start() {
        queue.async { if !self.session.isRunning { self.session.startRunning() } }
    }

    func stop() {
        queue.async { if self.session.isRunning { self.session.stopRunning() } }
    }

    // MARK: Exposure and focus

    func reading() -> MeterReading? {
        guard let device else { return nil }
        let shutter = device.exposureDuration.seconds
        guard shutter.isFinite, shutter > 0, device.iso > 0 else { return nil }
        return MeterReading(iso: Double(device.iso), shutter: shutter, aperture: Double(device.lensAperture))
    }

    /// Exposure compensation in stops.
    func setExposureBias(_ stops: Double) {
        queue.async {
            guard let device = self.device, (try? device.lockForConfiguration()) != nil else { return }
            let bias = min(max(Float(stops), device.minExposureTargetBias), device.maxExposureTargetBias)
            device.setExposureTargetBias(bias, completionHandler: nil)
            device.unlockForConfiguration()
        }
    }

    /// Focuses and meters at a point in the live view. The point runs from 0 to 1
    /// across the full frame, from the top left.
    func focus(atViewPoint point: CGPoint, mirrored: Bool) {
        lock.lock()
        let angle = Int(liveAngle.rounded())
        lock.unlock()
        // Undo the mirror, then undo the turn that made the frame upright.
        let x = mirrored ? 1 - point.x : point.x
        let y = point.y
        let sensor: CGPoint
        switch angle {
        case 90: sensor = CGPoint(x: y, y: 1 - x)
        case 180: sensor = CGPoint(x: 1 - x, y: 1 - y)
        case 270: sensor = CGPoint(x: 1 - y, y: x)
        default: sensor = CGPoint(x: x, y: y)
        }
        queue.async {
            guard let device = self.device, (try? device.lockForConfiguration()) != nil else { return }
            if device.isFocusPointOfInterestSupported, device.isFocusModeSupported(.autoFocus) {
                device.focusPointOfInterest = sensor
                device.focusMode = .autoFocus
            }
            if device.isExposurePointOfInterestSupported, device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposurePointOfInterest = sensor
                device.exposureMode = .continuousAutoExposure
            }
            device.unlockForConfiguration()
        }
    }

    /// Focuses and meters at a point, then holds both there. The next `focus` frees them.
    /// Returns once they are held. Focus holds by itself after `focus`, so this holds exposure.
    func hold(atViewPoint point: CGPoint, mirrored: Bool) async {
        focus(atViewPoint: point, mirrored: mirrored)
        // The camera takes a moment to start adjusting. Then wait for it to settle, for 1.5 seconds at most.
        for check in 1...15 {
            try? await Task.sleep(for: .milliseconds(100))
            if check >= 3, let device, !device.isAdjustingFocus, !device.isAdjustingExposure { break }
        }
        guard !Task.isCancelled else { return }
        queue.async {
            guard let device = self.device, (try? device.lockForConfiguration()) != nil else { return }
            if device.isExposureModeSupported(.locked) { device.exposureMode = .locked }
            device.unlockForConfiguration()
        }
    }

    // MARK: Capture

    /// Takes one photo. Prefers Bayer RAW, which carries no Apple processing.
    func capture(flash: Bool) async throws -> CapturedNegative {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                guard self.session.isRunning, let connection = self.output.connection(with: .video) else {
                    continuation.resume(throwing: CameraError.captureFailed("The camera is not running."))
                    return
                }
                // Records which way up the phone was held.
                if let angle = self.captureAngle(), connection.isVideoRotationAngleSupported(angle) {
                    connection.videoRotationAngle = angle
                }

                let formats = self.output.availableRawPhotoPixelFormatTypes
                let proRAW = formats.first { AVCapturePhotoOutput.isAppleProRAWPixelFormat($0) }
                let bayer = formats.first { AVCapturePhotoOutput.isBayerRAWPixelFormat($0) }

                let settings: AVCapturePhotoSettings
                let kind: String
                if self.output.isAppleProRAWEnabled, let proRAW {
                    settings = AVCapturePhotoSettings(rawPixelFormatType: proRAW)
                    settings.photoQualityPrioritization = .quality
                    kind = "ProRAW"
                } else if let bayer {
                    settings = AVCapturePhotoSettings(rawPixelFormatType: bayer)
                    // Bayer RAW is only offered at this setting.
                    settings.photoQualityPrioritization = .speed
                    kind = "Bayer RAW"
                } else {
                    settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc])
                    kind = "HEIC"
                }
                settings.maxPhotoDimensions = self.output.maxPhotoDimensions
                settings.flashMode = flash && self.output.supportedFlashModes.contains(.on) ? .on : .off

                let delegate = PhotoDelegate(kind: kind) { [weak self] id, result in
                    self?.queue.async { self?.delegates[id] = nil }
                    continuation.resume(with: result)
                }
                self.delegates[settings.uniqueID] = delegate
                self.output.capturePhoto(with: settings, delegate: delegate)
            }
        }
    }
}

extension CameraSession: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lock.lock()
        newestFrame = buffer
        lock.unlock()
        onFrame?(buffer)
    }

    /// The newest live frame, as the viewfinder shows it.
    func latestFrame() -> CVPixelBuffer? {
        lock.lock()
        defer { lock.unlock() }
        return newestFrame
    }
}

/// Collects the data for one capture and reports once, when the capture ends.
private final class PhotoDelegate: NSObject, AVCapturePhotoCaptureDelegate {
    private let kind: String
    private let completion: (Int64, Result<CapturedNegative, Error>) -> Void
    private var raw: Data?
    private var processed: Data?
    private var failure: Error?

    init(kind: String, completion: @escaping (Int64, Result<CapturedNegative, Error>) -> Void) {
        self.kind = kind
        self.completion = completion
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if let error {
            failure = error
        } else if photo.isRawPhoto {
            raw = photo.fileDataRepresentation()
        } else {
            processed = photo.fileDataRepresentation()
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        let id = resolvedSettings.uniqueID
        // A hot phone can refuse the flash, so this is what happened, not what was asked for.
        let flash = resolvedSettings.isFlashEnabled
        if let raw {
            completion(id, .success(CapturedNegative(data: raw, isRAW: true, kind: kind, flash: flash)))
        } else if let processed {
            completion(id, .success(CapturedNegative(data: processed, isRAW: false, kind: "HEIC", flash: flash)))
        } else {
            let reason = (error ?? failure)?.localizedDescription ?? "The camera returned no data."
            completion(id, .failure(CameraError.captureFailed(reason)))
        }
    }
}

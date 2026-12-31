import CoreImage
import FilmKit
import MetalKit
import SwiftUI

/// The live view, drawn through the chosen film stock.
///
/// The live view comes from the camera's video feed, which Apple has already
/// processed. The saved photo is developed from RAW. So the viewfinder is a
/// close guide to the result, not an exact match.
struct Viewfinder: View {
    @Environment(CameraModel.self) private var camera
    /// Where the focus mark sits, 0 to 1 across the viewfinder from the top left.
    @State private var focusPoint: CGPoint?
    @State private var focusCount = 0
    @State private var blackout = false
    /// Where the finger went down. Empty when nothing touches the viewfinder.
    @GestureState private var touchStart: CGPoint?
    @State private var holdTimer: Task<Void, Never>?
    /// True once this touch has held focus, so lifting the finger does nothing more.
    @State private var touchHeld = false

    /// What a moving finger is doing. It is set once for each touch, so a swipe that curves keeps its job.
    private enum Drag {
        case film
        /// `start` is the exposure when the pull began, in thirds. `from` is how far the finger had moved by then.
        case exposure(start: Int, from: CGFloat)
    }
    @State private var drag: Drag?
    /// A finger travels this far up or down before exposure follows it. A tap that drifts stops short of it.
    private static let exposurePull: CGFloat = 24
    /// Each third of a stop takes this much more travel.
    private static let exposureStep: CGFloat = 32

    /// How long a finger rests before focus and exposure hold.
    private static let holdTime = Duration.milliseconds(500)
    /// A finger that moves less than this has not moved.
    private static let slop: CGFloat = 10
    /// A move this long across the screen changes the film. It must run this many times further across than up or down.
    private static let swipe: CGFloat = 48
    private static let swipeLean: CGFloat = 2
    /// How long the mark stays after a tap.
    private static let markTime = Duration.seconds(1.2)
    private static let centre = CGPoint(x: 0.5, y: 0.5)

    var body: some View {
        GeometryReader { proxy in
            let zoom = camera.lens?.zoom ?? 1
            ZStack {
                LiveView(camera: camera,
                         look: LiveFilmView.Look(stock: camera.stock, zoom: zoom, mirrored: camera.isFront,
                                                 bias: camera.exposureBias, switching: camera.isSwitchingCamera))

                if camera.showGrid {
                    // As the phone's own camera draws it: a clear light line, with a dark edge so it shows on a bright sky.
                    ThirdsGrid()
                        .stroke(Theme.guide, lineWidth: 1)
                        .shadow(color: Theme.scrim, radius: 1)
                }

                if let focusPoint {
                    FocusMark(held: camera.hold == .held)
                        .position(x: focusPoint.x * proxy.size.width, y: focusPoint.y * proxy.size.height)
                        .id(focusCount)
                        .transition(.opacity)
                }

                Color.black.opacity(blackout ? 1 : 0)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
            .contentShape(Rectangle())
            .gesture(touches(in: proxy.size))
            .onChange(of: touchStart) { _, start in
                holdTimer?.cancel()
                drag = nil
                guard let start else { return }
                touchHeld = false
                let point = Self.unit(start, in: proxy.size)
                holdTimer = Task {
                    try? await Task.sleep(for: Self.holdTime)
                    guard !Task.isCancelled else { return }
                    touchHeld = true
                    focus(at: point, hold: true)
                }
            }
        }
        .aspectRatio(Theme.frameShape, contentMode: .fit)
        .clipShape(Theme.shape(Theme.Radius.surface))
        .onChange(of: camera.shutterCount) { blink() }
        // The mark fades soon after a tap. It stays for as long as focus is held.
        .task(id: MarkLife(count: focusCount, hold: camera.hold)) {
            guard focusPoint != nil, camera.hold == .free else { return }
            try? await Task.sleep(for: Self.markTime)
            if !Task.isCancelled { withAnimation(Theme.Motion.slide) { focusPoint = nil } }
        }
        .accessibilityElement()
        .accessibilityLabel("Viewfinder")
        .accessibilityValue(camera.hold == .held ? "Focus and exposure held" : "")
        .accessibilityHint("Focuses and meters on the centre.")
        // VoiceOver cannot point at a place in the picture, so its actions use the centre.
        .accessibilityAction { focus(at: Self.centre, hold: false) }
        .accessibilityAction(named: "Hold focus and exposure") { focus(at: Self.centre, hold: true) }
    }

    /// One gesture reads every touch, so a tap, a hold, a swipe and a pull never compete.
    /// A tap focuses. A finger that rests holds focus and exposure. A swipe along the film dial
    /// changes the film. A pull across it changes exposure. The dial does not turn with the phone,
    /// so neither do these directions.
    private func touches(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($touchStart) { value, start, _ in start = start ?? value.startLocation }
            .onChanged { value in
                guard !touchHeld, Self.length(value.translation) > Self.slop else { return }
                holdTimer?.cancel()
                let move = value.translation
                if drag == nil {
                    if abs(move.width) > abs(move.height) * Self.swipeLean {
                        drag = .film
                    } else if abs(move.height) >= Self.exposurePull, abs(move.height) > abs(move.width) * Self.swipeLean {
                        drag = .exposure(start: camera.exposureThirds, from: move.height)
                    }
                }
                if case let .exposure(start, from) = drag {
                    // Up is brighter. The count starts where the pull was recognised.
                    camera.setExposure(thirds: start - Int(((move.height - from) / Self.exposureStep).rounded()))
                }
            }
            .onEnded { value in
                guard !touchHeld else { return }
                let move = value.translation
                switch drag {
                case .film:
                    if abs(move.width) >= Self.swipe {
                        camera.stepStock(by: move.width < 0 ? 1 : -1)
                    }
                case .exposure:
                    break
                case nil:
                    if Self.length(move) <= Self.slop {
                        focus(at: Self.unit(value.startLocation, in: size), hold: false)
                    }
                }
            }
    }

    private static func length(_ move: CGSize) -> CGFloat { hypot(move.width, move.height) }

    /// A place on the viewfinder as 0 to 1 each way, from the top left.
    private static func unit(_ point: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: point.x / size.width, y: point.y / size.height)
    }

    /// Focuses at a point on the viewfinder, 0 to 1 from the top left.
    private func focus(at point: CGPoint, hold: Bool) {
        focusPoint = point
        focusCount += 1
        // Undo the crop enlargement to find the point on the full frame.
        let zoom = camera.lens?.zoom ?? 1
        let onFrame = CGPoint(x: 0.5 + (point.x - 0.5) / zoom, y: 0.5 + (point.y - 0.5) / zoom)
        if hold { camera.hold(atViewPoint: onFrame) } else { camera.focus(atViewPoint: onFrame) }
    }

    /// Restarts the mark's fade when a new mark appears or a hold ends.
    private struct MarkLife: Equatable {
        let count: Int
        let hold: CameraModel.Hold
    }

    private func blink() {
        blackout = true
        withAnimation(.easeOut(duration: 0.22).delay(0.06)) { blackout = false }
    }
}

/// The lines that split the picture into thirds each way.
private struct ThirdsGrid: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for step in 1...2 {
            let x = rect.minX + rect.width * CGFloat(step) / 3
            let y = rect.minY + rect.height * CGFloat(step) / 3
            path.move(to: CGPoint(x: x, y: rect.minY))
            path.addLine(to: CGPoint(x: x, y: rect.maxY))
            path.move(to: CGPoint(x: rect.minX, y: y))
            path.addLine(to: CGPoint(x: rect.maxX, y: y))
        }
        return path
    }
}

/// 4 corners around a small cross. The corners join into a square when focus is held.
private struct FocusMark: View {
    let held: Bool
    @State private var settled = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let side: CGFloat = 72
    /// How far each corner's arms reach before focus is held.
    private let open = 0.4

    var body: some View {
        Outline(reach: held ? 1 : open)
            .stroke(Theme.accent, style: StrokeStyle(lineWidth: 1.5, lineCap: .square))
            .frame(width: side, height: side)
            // It lands from a little larger and fainter.
            .scaleEffect(settled ? 1 : 1.35)
            .opacity(settled ? 1 : 0.4)
            .animation(reduceMotion ? nil : Theme.Motion.move, value: held)
            .onAppear { withAnimation(reduceMotion ? nil : Theme.Motion.slide) { settled = true } }
    }

    private struct Outline: Shape {
        /// How far each corner's arms reach towards the middle of a side. 1 closes the square.
        var reach: Double
        var animatableData: Double {
            get { reach }
            set { reach = newValue }
        }

        func path(in rect: CGRect) -> Path {
            var path = Path()
            let arm = rect.width / 2 * reach
            for (x, y) in [(-1.0, -1.0), (1.0, -1.0), (1.0, 1.0), (-1.0, 1.0)] {
                let corner = CGPoint(x: rect.midX + x * rect.width / 2, y: rect.midY + y * rect.height / 2)
                path.move(to: CGPoint(x: corner.x - x * arm, y: corner.y))
                path.addLine(to: corner)
                path.addLine(to: CGPoint(x: corner.x, y: corner.y - y * arm))
            }
            let cross = rect.width / 12
            path.move(to: CGPoint(x: rect.midX - cross, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.midX + cross, y: rect.midY))
            path.move(to: CGPoint(x: rect.midX, y: rect.midY - cross))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.midY + cross))
            return path
        }
    }
}

private struct LiveView: UIViewRepresentable {
    let camera: CameraModel
    let look: LiveFilmView.Look

    func makeUIView(context: Context) -> LiveFilmView {
        let view = LiveFilmView(developer: camera.film)
        if CameraModel.isSimulated {
            // The simulator has no camera. Show the sample scene through the stock instead.
            if let url = Bundle.main.url(forResource: "SimulatorScene", withExtension: "jpg"),
               let image = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) {
                view.setStill(image)
            }
        } else {
            camera.session.onFrame = { [weak view] buffer in view?.enqueue(buffer) }
            camera.session.liveLayer = view.layer
            // The system can only say which way up a camera is once the view is on screen.
            view.onJoinWindow = { [weak camera] in camera?.session.alignLiveView() }
        }
        camera.viewfinderPicture = { [weak view] in view?.picture }
        view.look = look
        return view
    }

    func updateUIView(_ view: LiveFilmView, context: Context) {
        view.look = look
    }
}

/// Draws live camera frames through a film stock with Metal.
final class LiveFilmView: MTKView, MTKViewDelegate {
    struct Look: Equatable {
        var stock: FilmStock
        /// Crop for the chosen focal length.
        var zoom: Double
        /// Only used for the simulator's still scene. Live frames arrive already mirrored.
        var mirrored: Bool
        var bias: Double
        /// True while the session restarts on another real camera.
        var switching: Bool
    }

    var look: Look? {
        didSet {
            guard look != oldValue else { return }
            if let look, look.switching != (oldValue?.switching ?? false) { setSwitching(look.switching) }
            if let look, let oldValue, look.stock != oldValue.stock {
                // A change of film fades in. The old look is drawn under the new one for a moment.
                fadeFrom = oldValue
                fadeStart = nil
            }
            markDirty()
        }
    }

    /// Called when the view is put on screen.
    var onJoinWindow: (() -> Void)?

    private let developer: FilmDeveloper
    private let commandQueue: MTLCommandQueue?
    private var still: CIImage?
    private var frameNumber: UInt32 = 0

    // Shared with the camera's queue. Guarded by `lock`.
    private let lock = NSLock()
    private var latest: CVPixelBuffer?
    private var dirty = false
    /// 1 softens the view to cover a camera restart. 0 is the clear view.
    private var coverTarget = 0.0
    /// The restart is done, and the cover lifts when the next frame arrives.
    private var awaitingFrame = false
    private var awaitingSince: CFTimeInterval = 0
    private var snapZoom = false

    // Animated values. Only touched while drawing, on the main thread.
    private var cover = 0.0
    private var shownZoom: Double?
    /// The look being faded out after a change of film, and when the fade began.
    private var fadeFrom: Look?
    private var fadeStart: CFTimeInterval?
    private static let fadeTime = 0.3
    /// The picture last drawn, before any cover. A new photo's still is made from it. Read it on the main thread.
    private(set) var picture: CIImage?
    private var lastDraw: CFTimeInterval = 0

    init(developer: FilmDeveloper) {
        self.developer = developer
        let device = MTLCreateSystemDefaultDevice()
        commandQueue = device?.makeCommandQueue()
        super.init(frame: .zero, device: device)
        // Core Image writes to the drawable, so it cannot be display-only.
        framebufferOnly = false
        colorPixelFormat = .bgra8Unorm
        (layer as? CAMetalLayer)?.colorspace = FilmDeveloper.outputSpace
        preferredFramesPerSecond = 60
        isPaused = false
        enableSetNeedsDisplay = false
        isOpaque = true
        backgroundColor = .black
        isUserInteractionEnabled = false
        delegate = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("LiveFilmView is created in code.")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { onJoinWindow?() }
    }

    /// Hands over the newest camera frame. Safe to call from any queue.
    func enqueue(_ buffer: CVPixelBuffer) {
        lock.lock()
        latest = buffer
        dirty = true
        if awaitingFrame {
            // First frame from the new camera: lift the cover and jump to its framing.
            awaitingFrame = false
            coverTarget = 0
            snapZoom = true
        }
        lock.unlock()
    }

    func setStill(_ image: CIImage) {
        still = image
        markDirty()
    }

    private func setSwitching(_ switching: Bool) {
        lock.lock()
        if switching {
            coverTarget = 1
            awaitingFrame = false
        } else if latest == nil {
            // No live frames, as in the simulator. Nothing to wait for.
            coverTarget = 0
            snapZoom = true
        } else {
            awaitingFrame = true
            awaitingSince = CACurrentMediaTime()
        }
        dirty = true
        lock.unlock()
    }

    private func markDirty() {
        lock.lock()
        dirty = true
        lock.unlock()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        markDirty()
    }

    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        lock.lock()
        // Never leave the view covered if the new camera sends nothing.
        if awaitingFrame, now - awaitingSince > 1.5 {
            awaitingFrame = false
            coverTarget = 0
            snapZoom = true
        }
        let needsDraw = dirty
        let buffer = latest
        let target = coverTarget
        let covering = target > 0 || awaitingFrame
        let snap = snapZoom
        dirty = false
        snapZoom = false
        lock.unlock()

        let size = drawableSize
        guard needsDraw, size.width >= 1, size.height >= 1, let look,
              let drawable = currentDrawable, let commandBuffer = commandQueue?.makeCommandBuffer() else { return }

        // Ease the crop and the cover towards their targets, so changes glide.
        let elapsed = min(max(now - lastDraw, 0), 0.1)
        lastDraw = now
        var zoom = shownZoom ?? look.zoom
        if snap {
            zoom = look.zoom
        } else if !covering {
            // While covered, the old camera's frame keeps its own framing.
            zoom += (look.zoom - zoom) * (1 - exp(-elapsed / 0.07))
            if abs(look.zoom - zoom) < 0.002 { zoom = look.zoom }
        }
        shownZoom = zoom
        cover += (target - cover) * (1 - exp(-elapsed / (target > cover ? 0.05 : 0.10)))
        if abs(target - cover) < 0.01 { cover = target }
        if zoom != look.zoom || cover != target { markDirty() }

        var image: CIImage
        if let buffer {
            image = CIImage(cvPixelBuffer: buffer)
        } else if let still {
            image = look.mirrored ? still.oriented(.upMirrored) : still
            // The simulator has no sensor to respond to exposure changes.
            if look.bias != 0 {
                image = image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: look.bias])
            }
        } else {
            return
        }

        // Crop to the chosen focal length and the view's shape, then resize to
        // the screen. Working at screen size keeps the film maths fast.
        let extent = image.extent
        var rect = CGRect(x: extent.midX - extent.width / zoom / 2,
                          y: extent.midY - extent.height / zoom / 2,
                          width: extent.width / zoom, height: extent.height / zoom)
        let shape = size.width / size.height
        if rect.width / rect.height > shape {
            rect = rect.insetBy(dx: (rect.width - rect.height * shape) / 2, dy: 0)
        } else {
            rect = rect.insetBy(dx: 0, dy: (rect.height - rect.width / shape) / 2)
        }
        let scale = size.width / rect.width
        let bounds = CGRect(x: 0, y: 0, width: size.width.rounded(.down), height: size.height.rounded(.down))
        image = image
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale).translatedBy(x: -rect.minX, y: -rect.minY))
            .cropped(to: bounds)

        // A new grain pattern each frame, as film has when it moves.
        frameNumber &+= 1
        let seed = frameNumber
        let scene = image
        func developed(as look: Look) -> CIImage {
            var settings = DevelopSettings()
            // The camera has already set exposure for the live feed.
            settings.autoExposure = false
            settings.seed = seed
            return developer.develop(developer.liveSource(scene), stock: look.stock, settings: settings)
        }
        image = developed(as: look)

        if let from = fadeFrom {
            // The clock starts here, after the new film's colour table exists.
            // A film's first use builds that table, and the fade must not run out while it is built.
            let start = fadeStart ?? CACurrentMediaTime()
            fadeStart = start
            let progress = max(0, now - start) / Self.fadeTime
            if progress >= 1 {
                fadeFrom = nil
            } else {
                // Each frame is developed twice during the fade, once for each film.
                let eased = progress * progress * (3 - 2 * progress)
                image = developed(as: from)
                    .applyingFilter("CIDissolveTransition", parameters: [
                        kCIInputTargetImageKey: image,
                        kCIInputTimeKey: eased,
                    ])
                    .cropped(to: bounds)
                markDirty()
            }
        }

        picture = image.cropped(to: bounds)

        if cover > 0 {
            // Soften and dim the last frame while the next camera starts.
            image = image.clampedToExtent()
                .applyingGaussianBlur(sigma: cover * Double(bounds.width) * 0.03)
                .applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: -1.2 * cover])
                .cropped(to: bounds)
        }

        let destination = CIRenderDestination(width: Int(bounds.width), height: Int(bounds.height),
                                              pixelFormat: colorPixelFormat, commandBuffer: commandBuffer) {
            drawable.texture
        }
        destination.colorSpace = FilmDeveloper.outputSpace
        _ = try? developer.context.startTask(toRender: image, from: bounds, to: destination, at: .zero)
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }
}

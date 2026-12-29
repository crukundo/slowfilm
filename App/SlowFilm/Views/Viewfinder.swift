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
    @State private var focusPoint: CGPoint?
    @State private var focusCount = 0
    @State private var blackout = false
    /// The thirds of a stop that the drag in progress has added so far.
    @State private var draggedThirds = 0
    @GestureState private var isDragging = false

    /// How long the focus mark stays after the last touch, in seconds.
    private static let linger = 3.0
    /// How far a finger moves to change exposure by a third of a stop.
    private static let pointsPerThird: CGFloat = 16

    /// What keeps the focus mark on screen. It leaves a while after the last of these changes.
    private struct Attention: Equatable {
        var focus: Int
        var bias: Double
        var dragging: Bool
    }

    var body: some View {
        GeometryReader { proxy in
            let zoom = camera.lens?.zoom ?? 1
            ZStack {
                LiveView(camera: camera,
                         look: LiveFilmView.Look(stock: camera.stock, filmOn: camera.filmPreview,
                                                 zoom: zoom, mirrored: camera.isFront,
                                                 switching: camera.isSwitchingCamera))

                if camera.showGrid { ThirdsGrid() }

                if let focusPoint {
                    FocusReticle(bias: camera.exposureBias, sliderOnLeft: focusPoint.x > proxy.size.width / 2)
                        .position(focusPoint)
                        .id(focusCount)
                        .transition(.opacity)
                }

                Color.black.opacity(blackout ? 1 : 0)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture { location in
                focus(at: location, in: proxy.size, zoom: zoom)
            }
            // As in Apple's camera: tap to focus, then drag up or down to change exposure.
            .gesture(DragGesture()
                .updating($isDragging) { _, dragging, _ in dragging = true }
                .onChanged { drag in
                    guard focusPoint != nil else { return }
                    let thirds = Int((-drag.translation.height / Self.pointsPerThird).rounded())
                    guard thirds != draggedThirds else { return }
                    camera.adjustExposure(thirds: thirds - draggedThirds)
                    draggedThirds = thirds
                }
                .onEnded { _ in draggedThirds = 0 })
        }
        .aspectRatio(Theme.frameShape, contentMode: .fit)
        .clipShape(Theme.shape(Theme.Radius.surface))
        .onChange(of: camera.shutterCount) { blink() }
        .task(id: Attention(focus: focusCount, bias: camera.exposureBias, dragging: isDragging)) {
            guard focusPoint != nil, !isDragging else { return }
            try? await Task.sleep(for: .seconds(Self.linger))
            if !Task.isCancelled { withAnimation(Theme.Motion.slide) { focusPoint = nil } }
        }
        .accessibilityElement()
        .accessibilityLabel("Viewfinder")
        .accessibilityValue("Exposure compensation, \(Format.bias(camera.exposureBias)) stops")
        .accessibilityHint("Focuses and meters on the centre. Swipe up or down to change exposure.")
        // VoiceOver cannot point at a place in the picture, so its tap uses the centre.
        .accessibilityAction { camera.focus(atViewPoint: CGPoint(x: 0.5, y: 0.5)) }
        .accessibilityAdjustableAction { direction in
            camera.adjustExposure(thirds: direction == .increment ? 1 : -1)
        }
    }

    private func focus(at location: CGPoint, in size: CGSize, zoom: Double) {
        focusPoint = location
        focusCount += 1
        // Undo the crop enlargement to find the point on the full frame.
        let x = (size.width / 2 + (location.x - size.width / 2) / zoom) / size.width
        let y = (size.height / 2 + (location.y - size.height / 2) / zoom) / size.height
        camera.focus(atViewPoint: CGPoint(x: x, y: y))
    }

    private func blink() {
        blackout = true
        withAnimation(.easeOut(duration: 0.22).delay(0.06)) { blackout = false }
    }
}

private struct ThirdsGrid: View {
    var body: some View {
        GeometryReader { proxy in
            Path { path in
                for step in 1...2 {
                    let x = proxy.size.width * CGFloat(step) / 3
                    let y = proxy.size.height * CGFloat(step) / 3
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: proxy.size.height))
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: proxy.size.width, y: y))
                }
            }
            .stroke(Theme.text.opacity(0.28), lineWidth: 0.5)
        }
        .allowsHitTesting(false)
    }
}

/// The focus mark, with a slider beside it that shows exposure compensation.
private struct FocusReticle: View {
    /// Exposure compensation, in stops.
    let bias: Double
    /// The slider sits on the side with more room.
    let sliderOnLeft: Bool
    @State private var settled = false

    private static let size: CGFloat = 72
    private static let line: CGFloat = 1.5

    var body: some View {
        Theme.shape(Theme.Radius.small)
            .stroke(Theme.accent, lineWidth: Self.line)
            .frame(width: Self.size, height: Self.size)
            .overlay {
                ZStack {
                    Capsule().fill(Theme.accent.opacity(0.6)).frame(width: Self.line)
                    // The sun rides up the line as the photo gets brighter.
                    Image(systemName: "sun.max.fill")
                        .font(Theme.fine)
                        .foregroundStyle(Theme.accent)
                        .padding(Theme.Space.hair)
                        .background(Theme.ink, in: Circle())
                        .offset(y: -bias / CameraModel.exposureLimit * Self.size / 2)
                        .animation(Theme.Motion.press, value: bias)
                }
                .offset(x: (sliderOnLeft ? -1 : 1) * (Self.size / 2 + Theme.Space.medium))
            }
            .scaleEffect(settled ? 1 : 1.35)
            .opacity(settled ? 1 : 0.4)
            .onAppear { withAnimation(Theme.Motion.slide) { settled = true } }
            .allowsHitTesting(false)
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
        var filmOn: Bool
        /// Crop for the chosen focal length.
        var zoom: Double
        /// Only used for the simulator's still scene. Live frames arrive already mirrored.
        var mirrored: Bool
        /// True while the session restarts on another real camera.
        var switching: Bool
    }

    var look: Look? {
        didSet {
            guard look != oldValue else { return }
            if let look, look.switching != (oldValue?.switching ?? false) { setSwitching(look.switching) }
            if let look, let oldValue, look.stock != oldValue.stock || look.filmOn != oldValue.filmOn {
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
            guard look.filmOn else { return scene }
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

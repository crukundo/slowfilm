import AVKit
import SwiftUI

struct CameraScreen: View {
    @Environment(CameraModel.self) private var camera
    @Environment(FrameStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showRoll = false
    @State private var showOptions = false
    /// Where a new photo takes off and where it lands, on the screen.
    @State private var viewfinderFrame = CGRect.zero
    @State private var thumbnailFrame = CGRect.zero
    /// How far the finished-roll tag sits above the contact sheet button: its own height and a small gap.
    @ScaledMetric(relativeTo: .caption2) private var tagLift: CGFloat = 24
    /// 1 at the standard text size. The film dial grows with larger text, and the rows above and below keep in line with it.
    @ScaledMetric(relativeTo: .caption2) private var dialScale: CGFloat = 1
    /// The contact sheet button and the button that flips the camera, either side of the lens names.
    private let sideButton = Theme.touch

    var body: some View {
        ZStack {
            Theme.ink.ignoresSafeArea()

            GeometryReader { room in
                let bar = CameraBar(width: room.size.width, scale: dialScale)
                VStack(spacing: 0) {
                    topBar.modifier(bar)

                    Viewfinder()
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { viewfinderFrame = $0 }
                        .overlay(alignment: [.top, .topTrailing, .top, .topLeading][quarter]) { meter }
                        .overlay { statusOverlay }
                        .padding(.horizontal, Theme.Space.small)

                    VStack(spacing: 0) { controls(bar) }
                        // The viewfinder takes the space it needs first. The controls take what is left.
                        .layoutPriority(-1)
                }
            }

            // Above everything, so the picture passes over the controls on its way.
            ShotFlight(shot: camera.latent, from: viewfinderFrame, to: thumbnailFrame, reduceMotion: reduceMotion)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
        .dynamicTypeSize(Theme.cameraTextSizes)
        // The meter fades to its new place when the phone is turned.
        .animation(reduceMotion ? nil : Theme.Motion.move, value: quarter)
        .task { await camera.start() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { camera.resume() } else if phase == .background { camera.pause() }
        }
        // The volume buttons and Camera Control take a photo. A camera on the Lock Screen must
        // answer them, or the phone closes it.
        .onCameraCaptureEvent(isEnabled: !showRoll) { event in
            if event.phase == .ended {
                showOptions = false
                camera.shoot()
            }
        }
        // A camera shortcut was used while the app was open.
        .onReceive(NotificationCenter.default.publisher(for: .openCamera)) { _ in
            showOptions = false
            showRoll = false
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            camera.followTurn()
        }
        .sheet(isPresented: $showRoll) { ContactSheetScreen() }
        .notice("Something went wrong", message: Bindable(camera).notice)
    }

    /// Flash, exposure compensation and options. They sit above the picture, not on it.
    private var topBar: some View {
        HStack(spacing: 0) {
            flashButton
            ExposureRuler()
                .frame(maxWidth: .infinity)
            optionsMenu
        }
    }

    /// How many quarter turns the phone has made from upright: 0 to 3.
    private var quarter: Int {
        (Int((camera.turn / 90).rounded()) % 4 + 4) % 4
    }

    /// The meter's reading, on the edge of the picture beside the exposure ruler. Upright it is
    /// under the ruler. On its side it faces the photographer, in the corner at the ruler's upper end.
    @ViewBuilder
    private var meter: some View {
        if camera.showMeter {
            TurnedRoom(sideways: quarter % 2 == 1) {
                MeterReadout()
                    .padding(.horizontal, Theme.Space.medium)
                    .plate()
                    .rotationEffect(.degrees(camera.turn))
            }
            .padding(Theme.Space.small)
            .allowsHitTesting(false)
            // A turn moves it to another place. It fades there, not slides.
            .id(quarter)
            .transition(.opacity)
        }
    }

    @ViewBuilder
    private func controls(_ bar: CameraBar) -> some View {
        // The 2 rows share the spare height, so a taller phone gives each of them more room.
        // The viewfinder shows the film's look, so no words describe it here.
        Spacer(minLength: Theme.Space.small)

        // The film in the middle is the shutter. The Lock Screen camera cannot see the roll, so it shows no count.
        FilmPicker(
            selection: camera.stock, turn: camera.turn,
            shutter: .init(unit: bar.unit, shots: camera.handoff == nil ? store.shotsOnRoll : nil,
                           isBusy: camera.isCapturing || camera.status != .ready) { camera.shoot() }
        ) { camera.select($0) }

        Spacer(minLength: Theme.Space.small)

        // The shutter sits next to the picture. The smaller controls go below it.
        HStack(spacing: 0) {
            rollButton
            LensPicker().frame(maxWidth: .infinity)
            flipButton
        }
        .modifier(bar)

        Spacer(minLength: Theme.Space.hair)
    }

    private var rollButton: some View {
        Button { openRoll() } label: {
            ZStack {
                if let latest = store.frames.first {
                    FrameThumbnail(frame: latest, size: .button).upright()
                } else {
                    Theme.panel
                    Image(systemName: "film").foregroundStyle(Theme.dim)
                }
                // A new photo shows its negative here while it develops. See `ShotFlight`.
                // Anything else in the darkroom shows a spinner.
                if camera.developing > 0, !camera.showsNegative {
                    Theme.scrim
                    ProgressView().tint(Theme.text)
                }
            }
            .frame(width: sideButton, height: sideButton)
            .clipShape(Theme.shape(Theme.Radius.control))
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { thumbnailFrame = $0 }
            .overlay {
                Theme.shape(Theme.Radius.control).strokeBorder(Theme.hairline, lineWidth: 1)
            }
        }
        .accessibilityLabel(rollLabel)
        .accessibilityValue(store.finishedRoll.map { "Roll \($0) is finished" } ?? "")
        .accessibilityHint(camera.handoff == nil ? "" : "Unlocks the phone and opens Slow Film.")
        .overlay(alignment: .topLeading) {
            if let tag {
                // A button of its own, because a button only answers taps inside its own frame.
                Button { openRoll() } label: { EdgeTag(text: tag) }
                    .fixedSize()
                    .offset(y: -tagLift)
                    .transition(.scale(scale: 0.8, anchor: .bottomLeading).combined(with: .opacity))
                    // The contact sheet button already says this.
                    .accessibilityHidden(true)
            }
        }
        .animation(reduceMotion ? nil : Theme.Motion.move, value: tag != nil)
        .onChange(of: store.finishedRoll) { _, roll in
            if let roll { AccessibilityNotification.Announcement("Roll \(roll) is finished").post() }
        }
    }

    private var flipButton: some View {
        Button { camera.flip() } label: {
            mark("arrow.triangle.2.circlepath")
                .rotationEffect(.degrees(camera.isFront && !reduceMotion ? 180 : 0))
                .animation(reduceMotion ? nil : Theme.Motion.move, value: camera.isFront)
        }
        .disabled(!camera.canFlip || camera.status != .ready)
        .accessibilityLabel(camera.isFront ? "Switch to back camera" : "Switch to selfie camera")
    }

    /// Opens the contact sheets. From the Lock Screen they are out of reach, so this opens the app.
    private func openRoll() {
        if let handoff = camera.handoff {
            Task { await handoff.openApp() }
        } else {
            showRoll = true
        }
    }

    private var rollLabel: String {
        if camera.handoff != nil {
            return camera.shotsInHand == 1 ? "1 photo waiting to develop" : "\(camera.shotsInHand) photos waiting to develop"
        }
        if camera.developing > 0 { return "Contact sheet, developing" }
        return store.frames.count == 1 ? "Contact sheet, 1 frame" : "Contact sheet, \(store.frames.count) frames"
    }

    /// The words above the contact sheet button, when there is something to say.
    private var tag: String? {
        if camera.handoff != nil {
            return camera.shotsInHand > 0 ? "\(camera.shotsInHand) TO DEVELOP" : nil
        }
        // Waits until the last photo has developed, then stays until the sheet is opened.
        if let roll = store.finishedRoll, !camera.showsNegative { return "\(Roll.name(roll)) FINISHED" }
        return nil
    }

    private var optionsMenu: some View {
        Button { showOptions = true } label: {
            mark("slider.horizontal.3", tint: showOptions ? Theme.accent : Theme.text)
        }
        .accessibilityLabel("Settings")
        .popover(isPresented: $showOptions, arrowEdge: .top) {
            CameraSettings()
                .presentationCompactAdaptation(.popover)
                .presentationBackground(Theme.panel)
        }
    }

    /// Empty on a camera with no flash. It keeps its place, so the exposure control stays in the middle.
    @ViewBuilder
    private var flashButton: some View {
        if !camera.canFlash {
            Color.clear.frame(width: Theme.touch, height: Theme.touch)
        } else {
            Button { camera.set(.flash, to: !camera.flash) } label: {
                mark(camera.flash ? "bolt.fill" : "bolt.slash", tint: camera.flash ? Theme.accent : Theme.text)
                    .contentTransition(.symbolEffect(.replace))
            }
            .accessibilityLabel("Flash")
            .accessibilityValue(camera.flash ? "On" : "Off")
            .accessibilityAddTraits(.isToggle)
        }
    }

    private func mark(_ symbol: String, tint: Color = Theme.text) -> some View {
        Image(systemName: symbol)
            .font(Theme.icon)
            .foregroundStyle(tint)
            .upright()
            .touchTarget()
    }

    @ViewBuilder
    private var statusOverlay: some View {
        switch camera.status {
        case .ready:
            EmptyView()
        case .starting:
            ZStack {
                Color.black
                ProgressView().tint(Theme.text)
            }
            .clipShape(Theme.shape(Theme.Radius.surface))
        case .denied:
            message("Slow Film needs the camera",
                    detail: "Allow camera access in Settings to take photos.",
                    button: "Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
        case .failed(let reason):
            message("The camera did not start", detail: reason, button: "Try again") {
                Task { await camera.start() }
            }
        }
    }

    private func message(_ title: String, detail: String, button: String, action: @escaping () -> Void) -> some View {
        ZStack {
            Theme.panel
            VStack(spacing: Theme.Space.small) {
                Text(title).font(Theme.heading).foregroundStyle(Theme.text)
                Text(detail)
                    .font(Theme.body)
                    .foregroundStyle(Theme.dim)
                    .multilineTextAlignment(.center)
                Button(button, action: action)
                    .buttonStyle(PrimaryButtonStyle())
                    .padding(.top, Theme.Space.small)
            }
            .padding(Theme.Space.wide)
        }
        .clipShape(Theme.shape(Theme.Radius.surface))
    }
}

/// The camera's settings. They open over the camera and stay open, so several can change in 1 visit.
private struct CameraSettings: View {
    @Environment(CameraModel.self) private var camera
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                heading("Viewfinder")
                Spacer()
                Button("Done") { dismiss() }
                    .font(Theme.body.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .touchTarget()
            }
            toggle("Grid", camera.showGrid, .showGrid)
            toggle("Light meter", camera.showMeter, .showMeter)

            if !CameraModel.isSimulated {
                Divider().overlay(Theme.hairline).padding(.vertical, Theme.Space.medium)
                heading("Saved photos")
                    .padding(.bottom, Theme.Space.tight)
                toggle("ProRAW", camera.proRAW, .proRAW)
            }
        }
        .font(Theme.body)
        .foregroundStyle(Theme.text)
        .tint(Theme.accent)
        .padding(.horizontal, Theme.Space.large)
        .padding(.top, Theme.Space.tight)
        .padding(.bottom, Theme.Space.medium)
        .frame(idealWidth: Theme.settingsWidth)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func heading(_ title: String) -> some View {
        Text(title.uppercased())
            .font(Theme.edgePrint)
            .foregroundStyle(Theme.dim)
            .capsLabel()
            .accessibilityAddTraits(.isHeader)
    }

    private func toggle(_ title: String, _ isOn: Bool, _ choice: CameraModel.Switch) -> some View {
        Toggle(title, isOn: Binding(get: { isOn }, set: { camera.set(choice, to: $0) }))
            .frame(minHeight: Theme.touch)
    }
}

/// Gives a view that is drawn turned the room it takes. On its side, its width and height swap.
private struct TurnedRoom: Layout {
    let sideways: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(.unspecified) ?? .zero
        return sideways ? CGSize(width: size.height, height: size.width) : size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: .unspecified)
    }
}

/// A few words in the style of a film edge. It sits above the contact sheet button.
private struct EdgeTag: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Theme.edgePrint)
            .foregroundStyle(Theme.ink)
            .lineLimit(1)
            .padding(.horizontal, Theme.Space.tight)
            .padding(.vertical, 3)
            .background(Theme.accent, in: Theme.shape(Theme.Radius.small))
            .accessibilityHidden(true)
    }
}

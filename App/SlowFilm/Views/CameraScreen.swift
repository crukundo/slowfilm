import AVKit
import SwiftUI

struct CameraScreen: View {
    @Environment(CameraModel.self) private var camera
    @Environment(FrameStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showRoll = false
    /// Where a new photo takes off and where it lands, on the screen.
    @State private var viewfinderFrame = CGRect.zero
    @State private var thumbnailFrame = CGRect.zero
    /// How far the finished-roll tag sits above the contact sheet button: its own height and a small gap.
    @ScaledMetric(relativeTo: .caption2) private var tagLift: CGFloat = 24
    /// The contact sheet button and the button that flips the camera, either side of the shutter.
    private let sideButton: CGFloat = 52
    /// A round mark on the viewfinder. The tap area around it is 44 points.
    private let markSize: CGFloat = 40

    var body: some View {
        ZStack {
            Theme.ink.ignoresSafeArea()

            VStack(spacing: 0) {
                MeterBar()

                Viewfinder()
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { viewfinderFrame = $0 }
                    .overlay(alignment: .topLeading) { flashButton.padding(Theme.Space.small) }
                    .overlay(alignment: .topTrailing) { optionsMenu.padding(Theme.Space.small) }
                    .overlay { statusOverlay }
                    .padding(.horizontal, Theme.Space.small)

                VStack(spacing: 0) { controls }
                    // The viewfinder takes the space it needs first. The controls take what is left.
                    .layoutPriority(-1)
            }

            // Above everything, so the picture passes over the controls on its way.
            ShotFlight(shot: camera.latent, from: viewfinderFrame, to: thumbnailFrame, reduceMotion: reduceMotion)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
        .dynamicTypeSize(Theme.cameraTextSizes)
        .task { await camera.start() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { camera.resume() } else if phase == .background { camera.pause() }
        }
        // The volume buttons and Camera Control take a photo. A camera on the Lock Screen must
        // answer them, or the phone closes it.
        .onCameraCaptureEvent(isEnabled: !showRoll) { event in
            if event.phase == .ended { camera.shoot() }
        }
        // A camera shortcut was used while the app was open.
        .onReceive(NotificationCenter.default.publisher(for: .openCamera)) { _ in showRoll = false }
        .sheet(isPresented: $showRoll) { ContactSheetScreen() }
        .notice("Something went wrong", message: Bindable(camera).notice)
    }

    @ViewBuilder
    private var controls: some View {
        LensPicker()
            .padding(.top, Theme.Space.hair)

        // The labels carry their own margin above and below.
        FilmPicker(selection: camera.stock) { camera.select($0) }

        // The viewfinder shows the look. This line says when to pick the film.
        // The frame screen has the full description.
        Text(camera.stock.summary)
            .font(Theme.caption)
            .foregroundStyle(Theme.dim)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            // Each film's label already says its own summary.
            .accessibilityHidden(true)
            .multilineTextAlignment(.center)
            .padding(.horizontal, Theme.Space.wide)
            .padding(.top, Theme.Space.tight)

        Spacer(minLength: 0)

        bottomBar
            .padding(.horizontal, Theme.Space.wide)
            .padding(.bottom, Theme.Space.tight)
    }

    private var bottomBar: some View {
        HStack {
            Button { openRoll() } label: {
                ZStack {
                    if let latest = store.frames.first {
                        FrameThumbnail(frame: latest, size: .button)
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

            Spacer()
            ShutterButton(isBusy: camera.isCapturing || camera.status != .ready) { camera.shoot() }
            Spacer()

            Button { camera.flip() } label: {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(Theme.icon)
                    .foregroundStyle(Theme.text)
                    .frame(width: sideButton, height: sideButton)
                    .background(Theme.panel, in: Circle())
            }
            .disabled(!camera.canFlip || camera.status != .ready)
            .accessibilityLabel(camera.isFront ? "Switch to back camera" : "Switch to selfie camera")
        }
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
        Menu {
            Toggle("Film look in viewfinder", isOn: Binding(get: { camera.filmPreview }, set: { camera.setFilmPreview($0) }))
            Toggle("Grid", isOn: Binding(get: { camera.showGrid }, set: { camera.setShowGrid($0) }))
            Toggle("Mirror saved selfies", isOn: Binding(get: { camera.mirrorSelfies }, set: { camera.setMirrorSelfies($0) }))
            if !CameraModel.isSimulated {
                Toggle("ProRAW", isOn: Binding(get: { camera.proRAW }, set: { camera.setProRAW($0) }))
            }
        } label: {
            mark("slider.horizontal.3")
        }
        .accessibilityLabel("Options")
    }

    /// Hidden on a camera with no flash.
    @ViewBuilder
    private var flashButton: some View {
        if camera.canFlash {
            Button { camera.setFlash(!camera.flash) } label: {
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
            .imageScale(.small)
            .foregroundStyle(tint)
            .frame(width: markSize, height: markSize)
            .background(Theme.scrim, in: Circle())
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

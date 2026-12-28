import SwiftUI

struct CameraScreen: View {
    @Environment(CameraModel.self) private var camera
    @Environment(FrameStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var showRoll = false
    /// The exposure game hides the meter and replaces the controls.
    @State private var isPlaying = false
    @State private var showEye = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Ties the flying picture to the viewfinder it leaves and the thumbnail it lands on.
    @Namespace private var shotSpace
    /// The picture on its way from the viewfinder to the thumbnail.
    @State private var flying: LatentShot?
    @State private var hasLanded = false
    /// The negative resting on the thumbnail while the darkroom works.
    @State private var resting: LatentShot?

    var body: some View {
        ZStack {
            Theme.ink.ignoresSafeArea()

            VStack(spacing: 0) {
                if isPlaying {
                    GameBar(showEye: { showEye = true }) { isPlaying = false }
                } else {
                    MeterBar()
                }

                Viewfinder()
                    .matchedGeometryEffect(id: ShotPlace.viewfinder, in: shotSpace)
                    .overlay(alignment: .topTrailing) { optionsMenu.padding(Theme.Space.small) }
                    .overlay { statusOverlay }
                    .padding(.horizontal, Theme.Space.small)

                // The camera's controls always take their space, even when the game
                // covers them. So the viewfinder keeps its size when the game starts.
                VStack(spacing: 0) { controls }
                    .opacity(isPlaying ? 0 : 1)
                    .allowsHitTesting(!isPlaying)
                    .accessibilityHidden(isPlaying)
                    .overlay { if isPlaying { GuessPanel() } }
                    // The viewfinder takes the space it needs first. The controls take what is left.
                    .layoutPriority(-1)
            }

            if let flying {
                FlyingShot(shot: flying, hasLanded: hasLanded)
                    .matchedGeometryEffect(id: hasLanded ? ShotPlace.thumbnail : ShotPlace.viewfinder,
                                           in: shotSpace, isSource: false)
                    .onAppear {
                        withAnimation(.smooth(duration: 0.55)) { hasLanded = true } completion: { land(flying) }
                    }
                    // Each photo is a new picture, so each takes off from the viewfinder.
                    .id(flying.id)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .onChange(of: camera.latent?.id) { shotChanged() }
        .dynamicTypeSize(Theme.cameraTextSizes)
        .task { await camera.start() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { camera.resume() } else if phase == .background { camera.pause() }
        }
        .sheet(isPresented: $showRoll) { ContactSheetScreen() }
        .sheet(isPresented: $showEye) { EyeScreen() }
        .alert("Something went wrong", isPresented: noticeShown) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(camera.notice ?? "")
        }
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
            .multilineTextAlignment(.center)
            .padding(.horizontal, Theme.Space.wide)
            .padding(.top, Theme.Space.tight)

        Spacer(minLength: 0)

        bottomBar
            .padding(.horizontal, Theme.Space.wide)
            .padding(.bottom, Theme.Space.tight)
    }

    // MARK: The new photo

    /// A new photo lifts off the viewfinder. When the darkroom has finished, the negative develops.
    private func shotChanged() {
        guard let shot = camera.latent else {
            // A picture still in the air develops when it lands.
            if flying == nil { develop() }
            return
        }
        if reduceMotion {
            // No flight. The negative fades in over the thumbnail.
            withAnimation(.easeInOut(duration: 0.3)) { resting = shot }
        } else {
            // A picture still in the air lands at once, to make way for the new one.
            if let earlier = flying { resting = earlier }
            hasLanded = false
            flying = shot
        }
    }

    private func land(_ shot: LatentShot) {
        // A newer photo may have taken off since.
        guard flying?.id == shot.id else { return }
        resting = shot
        flying = nil
        guard camera.latent == nil else { return }
        // The darkroom finished while the picture was in the air.
        // Let the negative rest for a moment, so the eye sees it before it develops.
        Task {
            try? await Task.sleep(for: .seconds(0.35))
            if resting?.id == shot.id, camera.latent == nil { develop() }
        }
    }

    /// The negative gives way to the finished photo underneath, slowly, as a print comes up in a tray.
    private func develop() {
        withAnimation(.easeInOut(duration: 0.9)) { resting = nil }
    }

    private var noticeShown: Binding<Bool> {
        Binding(get: { camera.notice != nil }, set: { if !$0 { camera.notice = nil } })
    }

    private var bottomBar: some View {
        HStack {
            Button { showRoll = true } label: {
                ZStack {
                    if let latest = store.frames.first {
                        FrameThumbnail(frame: latest, maxPixel: 160)
                    } else {
                        Theme.panel
                        Image(systemName: "film").foregroundStyle(Theme.dim)
                    }
                    if let resting {
                        Color.clear
                            .overlay { Image(uiImage: resting.negative).resizable().scaledToFill() }
                            .transition(.opacity)
                            // Without this, a view leaving a stack drops behind the others and seems to vanish at once.
                            .zIndex(1)
                    }
                    // A photo shows its negative while it develops. Anything else in the darkroom shows a spinner.
                    if camera.developing > 0, !camera.showsNegative, resting == nil, flying == nil {
                        Theme.scrim
                        ProgressView().tint(Theme.text)
                    }
                }
                .frame(width: 52, height: 52)
                .clipShape(Theme.shape(Theme.Radius.control))
                .matchedGeometryEffect(id: ShotPlace.thumbnail, in: shotSpace)
                .overlay {
                    Theme.shape(Theme.Radius.control).strokeBorder(Theme.hairline, lineWidth: 1)
                }
            }
            .accessibilityLabel(camera.developing > 0 ? "Contact sheet, developing" : "Contact sheet, \(frameCount)")

            Spacer()
            ShutterButton(isBusy: camera.isCapturing || camera.status != .ready) { camera.shoot() }
            Spacer()

            Button { camera.flip() } label: {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(Theme.icon)
                    .foregroundStyle(Theme.text)
                    .frame(width: 52, height: 52)
                    .background(Theme.panel, in: Circle())
            }
            .disabled(!camera.canFlip || camera.status != .ready)
            .accessibilityLabel(camera.isFront ? "Switch to back camera" : "Switch to selfie camera")
        }
    }

    private var frameCount: String {
        store.frames.count == 1 ? "1 frame" : "\(store.frames.count) frames"
    }

    private var optionsMenu: some View {
        Menu {
            Section {
                if isPlaying {
                    Button("Back to the camera", systemImage: "camera") { isPlaying = false }
                } else {
                    Button("Guess the exposure", systemImage: "sun.max") { isPlaying = true }
                }
                Button("Your eye", systemImage: "chart.bar.xaxis") { showEye = true }
            }
            Toggle("Film look in viewfinder", isOn: Binding(get: { camera.filmPreview }, set: { camera.setFilmPreview($0) }))
            Toggle("Grid", isOn: Binding(get: { camera.showGrid }, set: { camera.setShowGrid($0) }))
            Toggle("Mirror saved selfies", isOn: Binding(get: { camera.mirrorSelfies }, set: { camera.setMirrorSelfies($0) }))
            if !CameraModel.isSimulated {
                Toggle("ProRAW", isOn: Binding(get: { camera.proRAW }, set: { camera.setProRAW($0) }))
            }
        } label: {
            // The mark is 40 points across. The tap area around it is 44.
            Image(systemName: "slider.horizontal.3")
                .font(Theme.icon)
                .imageScale(.small)
                .foregroundStyle(Theme.text)
                .frame(width: 40, height: 40)
                .background(Theme.scrim, in: Circle())
                .touchTarget()
        }
        .accessibilityLabel("Options")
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

private enum ShotPlace: Hashable {
    case viewfinder, thumbnail
}

/// The picture just taken, on its way to the contact sheet button. It turns into its negative as it goes.
private struct FlyingShot: View {
    let shot: LatentShot
    let hasLanded: Bool

    var body: some View {
        Color.clear
            .overlay { Image(uiImage: shot.picture).resizable().scaledToFill() }
            .overlay {
                // The picture stays itself for the first part of the flight, then turns.
                Image(uiImage: shot.negative).resizable().scaledToFill()
                    .opacity(hasLanded ? 1 : 0)
                    .animation(.easeInOut(duration: 0.3).delay(0.12), value: hasLanded)
            }
            .clipShape(Theme.shape(hasLanded ? Theme.Radius.control : Theme.Radius.surface))
    }
}

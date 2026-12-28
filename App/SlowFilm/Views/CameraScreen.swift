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
    /// Where a new photo takes off and where it lands, on the screen.
    @State private var viewfinderFrame = CGRect.zero
    @State private var thumbnailFrame = CGRect.zero
    /// How far the finished-roll tag sits above the contact sheet button: its own height and a small gap.
    @ScaledMetric(relativeTo: .caption2) private var tagLift: CGFloat = 24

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
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { viewfinderFrame = $0 }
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

            // Above everything, so the picture passes over the controls on its way.
            ShotFlight(shot: camera.latent, from: viewfinderFrame, to: thumbnailFrame, reduceMotion: reduceMotion)
                .ignoresSafeArea()
                .allowsHitTesting(false)
                // The exposure game hides the contact sheet button, so there is nowhere to land.
                .opacity(isPlaying ? 0 : 1)
        }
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
                    // A new photo shows its negative here while it develops. See `ShotFlight`.
                    // Anything else in the darkroom shows a spinner.
                    if camera.developing > 0, !camera.showsNegative {
                        Theme.scrim
                        ProgressView().tint(Theme.text)
                    }
                }
                .frame(width: 52, height: 52)
                .clipShape(Theme.shape(Theme.Radius.control))
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { thumbnailFrame = $0 }
                .overlay {
                    Theme.shape(Theme.Radius.control).strokeBorder(Theme.hairline, lineWidth: 1)
                }
            }
            .accessibilityLabel(camera.developing > 0 ? "Contact sheet, developing" : "Contact sheet, \(frameCount)")
            .accessibilityValue(store.finishedRoll.map { "Roll \($0) is finished" } ?? "")
            .overlay(alignment: .topLeading) {
                // Waits until the last photo has developed, then stays until the sheet is opened.
                if let roll = store.finishedRoll, !camera.showsNegative {
                    // A button of its own, because a button only answers taps inside its own frame.
                    Button { showRoll = true } label: { RollFinishedTag(roll: roll) }
                        .fixedSize()
                        // Lifted clear of the contact sheet button.
                        .offset(y: -tagLift)
                        .transition(.scale(scale: 0.8, anchor: .bottomLeading).combined(with: .opacity))
                        // The contact sheet button already says the roll is finished.
                        .accessibilityHidden(true)
                }
            }
            .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: store.finishedRoll != nil && !camera.showsNegative)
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

/// Says a roll is finished. It sits above the contact sheet button, where the roll can be opened.
private struct RollFinishedTag: View {
    let roll: Int

    var body: some View {
        Text(String(format: "ROLL %02d FINISHED", roll))
            .font(Theme.edgePrint)
            .foregroundStyle(Theme.ink)
            .lineLimit(1)
            .padding(.horizontal, Theme.Space.tight)
            .padding(.vertical, 3)
            .background(Theme.accent, in: Theme.shape(Theme.Radius.small))
            .accessibilityHidden(true)
    }
}

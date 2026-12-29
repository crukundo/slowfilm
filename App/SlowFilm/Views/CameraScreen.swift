import FilmKit
import SwiftUI

struct CameraScreen: View {
    @Environment(CameraModel.self) private var camera
    @Environment(FrameStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showRoll = false
    /// The film whose name is on show, just after it is chosen.
    @State private var named: FilmStock?
    /// Where a new photo takes off and where it lands, on the screen.
    @State private var viewfinderFrame = CGRect.zero
    @State private var thumbnailFrame = CGRect.zero
    /// How far the finished-roll tag sits above the contact sheet button: its own height and a small gap.
    @ScaledMetric(relativeTo: .caption2) private var tagLift: CGFloat = 24
    /// The contact sheet button and the button that flips the camera, either side of the shutter.
    private let sideButton: CGFloat = 52

    var body: some View {
        ZStack {
            Theme.ink.ignoresSafeArea()

            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    MeterBar()
                    Spacer(minLength: Theme.Space.small)
                    RollCount()
                    optionsMenu
                }
                .padding(.leading, Theme.Space.large)
                .padding(.trailing, Theme.Space.tight)
                .frame(height: Theme.touch)

                Viewfinder()
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { viewfinderFrame = $0 }
                    .overlay(alignment: .top) { filmCaption }
                    .overlay(alignment: .bottom) { LensPicker().padding(.bottom, Theme.Space.small) }
                    .overlay { statusOverlay }

                // The shutter sits half way between the viewfinder and the bottom row, under the thumb.
                VStack(spacing: 0) {
                    Spacer(minLength: Theme.Space.small)
                    ShutterButton(isBusy: camera.isCapturing || camera.status != .ready) { camera.shoot() }
                    Spacer(minLength: Theme.Space.small)
                    bottomBar
                        .padding(.horizontal, Theme.Space.large)
                        .padding(.bottom, Theme.Space.tight)
                }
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
        .onChange(of: camera.stock) { _, stock in named = stock }
        .task(id: named) {
            guard named != nil else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { named = nil }
        }
        .sheet(isPresented: $showRoll) { ContactSheetScreen() }
        .notice("Something went wrong", message: Bindable(camera).notice)
    }

    /// Names a film for a moment after it is chosen. The viewfinder shows the look. This says when to pick it.
    private var filmCaption: some View {
        ZStack {
            if let named {
                VStack(spacing: Theme.Space.hair) {
                    Text(named.name.uppercased()).font(Theme.label).capsLabel()
                    Text(named.summary).font(Theme.caption)
                }
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .padding(.horizontal, Theme.Space.medium)
                .padding(.vertical, Theme.Space.small)
                .background(Theme.scrim, in: Theme.shape(Theme.Radius.control))
                .padding(Theme.Space.medium)
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : Theme.Motion.quick, value: named)
        // Each film's label already says its own summary.
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private var bottomBar: some View {
        HStack(spacing: Theme.Space.small) {
            Button { showRoll = true } label: {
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
            .accessibilityLabel(camera.developing > 0 ? "Contact sheet, developing" : "Contact sheet, \(frameCount)")
            .accessibilityValue(store.finishedRoll.map { "Roll \($0) is finished" } ?? "")
            .overlay(alignment: .topLeading) {
                // Waits until the last photo has developed, then stays until the sheet is opened.
                if let roll = store.finishedRoll, !camera.showsNegative {
                    // A button of its own, because a button only answers taps inside its own frame.
                    Button { showRoll = true } label: { RollFinishedTag(roll: roll) }
                        .fixedSize()
                        .offset(y: -tagLift)
                        .transition(.scale(scale: 0.8, anchor: .bottomLeading).combined(with: .opacity))
                        // The contact sheet button already says the roll is finished.
                        .accessibilityHidden(true)
                }
            }
            .animation(reduceMotion ? nil : Theme.Motion.move, value: store.finishedRoll != nil && !camera.showsNegative)
            .onChange(of: store.finishedRoll) { _, roll in
                if let roll { AccessibilityNotification.Announcement("Roll \(roll) is finished").post() }
            }

            FilmPicker(selection: camera.stock) { camera.select($0) }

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

    private var frameCount: String {
        store.frames.count == 1 ? "1 frame" : "\(store.frames.count) frames"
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
            Image(systemName: "slider.horizontal.3")
                .font(Theme.icon)
                .imageScale(.small)
                .foregroundStyle(Theme.dim)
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
        Text("\(Roll.name(roll)) FINISHED")
            .font(Theme.edgePrint)
            .foregroundStyle(Theme.ink)
            .lineLimit(1)
            .padding(.horizontal, Theme.Space.tight)
            .padding(.vertical, 3)
            .background(Theme.accent, in: Theme.shape(Theme.Radius.small))
            .accessibilityHidden(true)
    }
}

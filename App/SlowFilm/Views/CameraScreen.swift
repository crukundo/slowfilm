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
                    .overlay(alignment: .topTrailing) { optionsMenu.padding(10) }
                    .overlay { statusOverlay }
                    .padding(.horizontal, 8)

                if isPlaying {
                    GuessPanel()
                } else {
                    controls
                }
            }
        }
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
            .padding(.top, 6)

        FilmPicker(selection: camera.stock) { camera.select($0) }
            .padding(.top, 4)

        Text(camera.stock.note)
            .font(.system(size: 12))
            .foregroundStyle(Theme.dim)
            .lineLimit(2, reservesSpace: true)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24)
            .padding(.top, 8)

        Spacer(minLength: 4)

        bottomBar
            .padding(.horizontal, 28)
            .padding(.bottom, 6)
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
                    if camera.developing > 0 {
                        Color.black.opacity(0.45)
                        ProgressView().tint(.white)
                    }
                }
                .frame(width: 52, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                }
            }
            .accessibilityLabel(camera.developing > 0 ? "Contact sheet, developing" : "Contact sheet, \(store.frames.count) frames")

            Spacer()
            ShutterButton(isBusy: camera.isCapturing || camera.status != .ready) { camera.shoot() }
            Spacer()

            Button { camera.flip() } label: {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 52, height: 52)
                    .background(Theme.panel, in: Circle())
            }
            .disabled(!camera.canFlip || camera.status != .ready)
            .accessibilityLabel(camera.isFront ? "Switch to back camera" : "Switch to selfie camera")
        }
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
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(.black.opacity(0.45), in: Circle())
                .contentShape(Circle())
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
                ProgressView().tint(.white)
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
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
            VStack(spacing: 10) {
                Text(title).font(.headline).foregroundStyle(.white)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(Theme.dim)
                    .multilineTextAlignment(.center)
                Button(button, action: action)
                    .buttonStyle(.borderedProminent)
                    .foregroundStyle(.black)
                    .padding(.top, 6)
            }
            .padding(28)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

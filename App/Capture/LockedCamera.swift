import AppIntents
import LockedCameraCapture
import SwiftUI

/// The camera as it runs from the Lock Screen, before the phone is unlocked.
///
/// It cannot reach the app's rolls, settings or darkroom. So it takes the photos
/// and leaves them in a folder. The app develops them the next time it opens.
@main
struct SlowFilmCapture: LockedCameraCaptureExtension {
    var body: some LockedCameraCaptureExtensionScene {
        LockedCameraCaptureUIScene { session in
            LockedCamera(session: session)
        }
    }
}

private struct LockedCamera: View {
    let session: LockedCameraCaptureSession
    @State private var store = FrameStore()
    @State private var camera: CameraModel?

    var body: some View {
        ZStack {
            Theme.ink.ignoresSafeArea()
            if let camera {
                CameraScreen()
                    .environment(camera)
                    .environment(store)
            }
        }
        .preferredColorScheme(.dark)
        .tint(Theme.accent)
        .task {
            guard camera == nil else { return }
            Theme.registerFonts()
            // The app's choices have to be in place before the camera reads them.
            if let choices = try? await OpenCamera.appContext { CameraModel.adopt(choices) }
            camera = CameraModel(store: store, handoff: Handoff(folder: session.sessionContentURL) {
                try? await session.openApplication(for: NSUserActivity(activityType: NSUserActivityTypeLockedCameraCapture))
            })
        }
    }
}

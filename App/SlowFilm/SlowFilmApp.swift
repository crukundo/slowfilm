import SwiftUI

@main
struct SlowFilmApp: App {
    @State private var store: FrameStore
    @State private var camera: CameraModel

    init() {
        Theme.registerFonts()
        // The exposure game was removed on 28 December 2026. This clears what it saved.
        for key in ["guessLog", "guessHints"] { UserDefaults.standard.removeObject(forKey: key) }
        let store = FrameStore()
        _store = State(initialValue: store)
        _camera = State(initialValue: CameraModel(store: store))
    }

    var body: some Scene {
        WindowGroup {
            CameraScreen()
                .environment(camera)
                .environment(store)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
    }
}

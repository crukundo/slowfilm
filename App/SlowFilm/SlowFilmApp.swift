import SwiftUI

@main
struct SlowFilmApp: App {
    @State private var store: FrameStore
    @State private var camera: CameraModel

    init() {
        Theme.registerFonts()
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

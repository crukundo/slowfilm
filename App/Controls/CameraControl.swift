import AppIntents
import SwiftUI
import WidgetKit

@main
struct SlowFilmControls: WidgetBundle {
    var body: some Widget {
        CameraControl()
    }
}

/// A button for the Lock Screen, Control Centre and the Action button that opens the camera.
struct CameraControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "app.slowfilm.ios.camera") {
            ControlWidgetButton(action: OpenCamera()) {
                Label("Slow Film", systemImage: "film")
            }
        }
        .displayName("Slow Film")
        .description("Opens the camera, ready to take a photo.")
    }
}

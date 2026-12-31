import AppIntents
import Foundation

/// The photographer's saved choices, as the app passes them to the camera on the Lock Screen.
/// That camera runs outside the app, so it cannot read the app's own settings.
struct CameraChoices: Codable, Sendable {
    var stockID: String
    var focalLength: Int
    var frontFocalLength: Int
    var proRAW: Bool
    var showGrid: Bool
    var filmPreview: Bool
    var mirrorSelfies: Bool
    var flash: Bool
    var showMeter: Bool
    var lensesInMillimetres: Bool
}

/// Opens the camera. The phone runs this from a control on the Lock Screen or in Control Centre,
/// from the Action button and from Camera Control.
///
/// When the phone is locked it opens the capture extension. Otherwise it opens the app.
struct OpenCamera: CameraCaptureIntent {
    typealias AppContext = CameraChoices

    static let title: LocalizedStringResource = "Open Slow Film"
    static let description = IntentDescription("Opens the camera, ready to take a photo.")

    @MainActor
    func perform() async throws -> some IntentResult {
        // The app may be showing a contact sheet. This brings it back to the camera.
        NotificationCenter.default.post(name: .openCamera, object: nil)
        return .result()
    }
}

extension Notification.Name {
    static let openCamera = Notification.Name("openCamera")
}

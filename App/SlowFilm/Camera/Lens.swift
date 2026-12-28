import Foundation

/// A focal length the photographer can choose, in 35 mm terms.
///
/// Some are real lenses. Others are crops from a real lens, the way a 35 mm
/// frame sits inside a 24 mm one.
struct Lens: Identifiable, Hashable {
    let deviceID: String
    /// Focal length of the real lens behind this choice.
    let nativeFocalLength: Int
    let focalLength: Int
    var isFront = false

    var id: String { "\(deviceID)-\(focalLength)" }
    /// How far the frame is cropped. 1 uses the whole sensor.
    var zoom: Double { max(1, Double(focalLength) / Double(nativeFocalLength)) }
    var isCrop: Bool { focalLength != nativeFocalLength }

    /// The selfie camera has one real lens. Longer lengths are crops of it,
    /// up to a 2x crop so the photo keeps enough detail.
    static func frontOptions(deviceID: String, nativeFocalLength native: Double) -> [Lens] {
        let nativeMM = Int(native.rounded())
        let crops = [24, 28, 35, 50].filter { Double($0) > Double(nativeMM) * 1.1 && $0 <= nativeMM * 2 }
        return ([nativeMM] + crops).map {
            Lens(deviceID: deviceID, nativeFocalLength: nativeMM, focalLength: $0, isFront: true)
        }
    }

    /// The choices one real lens offers.
    static func options(deviceID: String, nativeFocalLength native: Double) -> [Lens] {
        let nativeMM = Int(native.rounded())
        var lengths: Set<Int> = [nativeMM]
        if (20...30).contains(nativeMM) {
            // The main lens: the classic street lengths, then a 2x crop.
            lengths.formUnion([28, 35, nativeMM * 2])
        } else if nativeMM > 60 {
            lengths.insert(nativeMM * 2)
        }
        return lengths
            .filter { $0 == nativeMM || Double($0) > Double(nativeMM) * 1.1 }
            .sorted()
            .map { Lens(deviceID: deviceID, nativeFocalLength: nativeMM, focalLength: $0) }
    }
}

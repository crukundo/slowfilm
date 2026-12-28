import Foundation

/// A 3D lookup table that holds one stock's colour and tone response.
///
/// The table is indexed by scene light on a log scale and returns display-linear
/// Display P3. Building it on the CPU keeps the film maths in plain Swift, and
/// the GPU then applies it to every pixel in one step.
public struct FilmLUT {
    /// Range of the log scale, in stops around mid grey.
    public static let shaperLow = -10.0
    public static let shaperHigh = 6.5

    public let size: Int
    /// RGBA floats. Red changes fastest, then green, then blue.
    public let data: Data

    public init(stock: FilmStock, size: Int = 48) {
        self.size = size
        let response = FilmResponse(stock)
        let count = size * size * size * 4
        var values = [Float](repeating: 1, count: count)
        let span = FilmLUT.shaperHigh - FilmLUT.shaperLow
        let last = Double(size - 1)

        // Scene light for each step along one axis.
        let axis: [Double] = (0..<size).map { index in
            let stops = FilmLUT.shaperLow + span * Double(index) / last
            // The lowest entry stands for no light at all.
            return index == 0 ? 0 : FilmResponse.midGrey * pow(2.0, stops)
        }

        values.withUnsafeMutableBufferPointer { buffer in
            let base = buffer.baseAddress!
            DispatchQueue.concurrentPerform(iterations: size) { b in
                var offset = b * size * size * 4
                for g in 0..<size {
                    for r in 0..<size {
                        let out = response.render(RGB(axis[r], axis[g], axis[b]))
                        base[offset] = Float(out.x)
                        base[offset + 1] = Float(out.y)
                        base[offset + 2] = Float(out.z)
                        base[offset + 3] = 1
                        offset += 4
                    }
                }
            }
        }
        data = values.withUnsafeBufferPointer { Data(buffer: $0) }
    }
}

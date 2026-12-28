import CoreImage
import XCTest
@testable import FilmKit

final class FilmKitTests: XCTestCase {
    /// A stock with default tone and no colour changes.
    private func plainStock() -> FilmStock {
        FilmStock(id: "plain", name: "Plain", iso: 100, kind: .colourNegative, note: "")
    }

    func testMidGreyStaysMidGrey() {
        for stock in Stocks.all {
            var neutral = stock
            neutral.tone.exposure = 0
            neutral.tone.fade = 0
            neutral.colour.warmth = 0
            neutral.colour.shadowTint = RGB(0, 0, 0)
            neutral.colour.highlightTint = RGB(0, 0, 0)
            let out = FilmResponse(neutral).render(RGB(repeating: 0.18))
            for i in 0..<3 {
                XCTAssertEqual(out[i], 0.18, accuracy: 0.002, "\(stock.id) channel \(i)")
            }
        }
    }

    func testCurveIsMonotonicAndBounded() {
        for stock in Stocks.all {
            let response = FilmResponse(stock)
            var previous = -1.0
            for step in 0...200 {
                let stops = -12.0 + Double(step) * 0.1
                let out = response.render(RGB(repeating: 0.18 * pow(2, stops)))
                let luma = 0.2290 * out.x + 0.6917 * out.y + 0.0793 * out.z
                XCTAssertGreaterThanOrEqual(luma, previous - 1e-9, "\(stock.id) at \(stops) stops")
                XCTAssertTrue((0...1).contains(luma))
                previous = luma
            }
        }
    }

    func testBlackSettlesAtTheStockFloor() {
        var stock = plainStock()
        stock.tone.blackDensity = 2.0
        let out = FilmResponse(stock).render(RGB(repeating: 0))
        XCTAssertEqual(out.x, 0.01, accuracy: 1e-6)
    }

    /// Grain on a flat grey frame should have the deviation the recipe asks for.
    func testGrainDeviationMatchesRecipe() throws {
        let developer = FilmDeveloper()
        let size = 512
        for sigmaPixels in [0.6, 1.0, 2.0] {
            var stock = plainStock()
            stock.halation.strength = 0
            stock.grain = .init(amount: 0.05, size: sigmaPixels * 36_000 / Double(size), chroma: 0)

            let grey = CIColor(red: 0.18, green: 0.18, blue: 0.18, colorSpace: FilmDeveloper.workingSpace)!
            let flat = CIImage(color: grey).cropped(to: CGRect(x: 0, y: 0, width: size, height: size))
            let metering = Metering(average: 0.18, median: 0.18, highlight: 0.18, peak: 0.18, suggestedGain: 1)
            let source = SourceImage(image: flat, properties: [:], isRAW: true, metering: metering)
            let image = developer.develop(source, stock: stock)

            var pixels = [Float](repeating: 0, count: size * size * 4)
            developer.context.render(image, toBitmap: &pixels, rowBytes: size * 16, bounds: flat.extent,
                                     format: .RGBAf, colorSpace: FilmDeveloper.workingSpace)
            var sum = 0.0, squares = 0.0
            for i in stride(from: 0, to: pixels.count, by: 4) {
                let p = pow(Double(max(pixels[i + 1], 0)), 1 / 2.2)
                sum += p
                squares += p * p
            }
            let count = Double(size * size)
            let mean = sum / count
            let deviation = (squares / count - mean * mean).squareRoot()

            // Tone weight at mid grey is 0.966 (see nkGrain).
            XCTAssertEqual(mean, pow(0.18, 1 / 2.2), accuracy: 0.01, "sigma \(sigmaPixels)")
            XCTAssertEqual(deviation, 0.05 * 0.966, accuracy: 0.006, "sigma \(sigmaPixels)")
        }
    }

    func testCropKeepsTheCentreOfTheFrame() {
        let developer = FilmDeveloper()
        let grey = CIColor(red: 0.18, green: 0.18, blue: 0.18, colorSpace: FilmDeveloper.workingSpace)!
        let flat = CIImage(color: grey).cropped(to: CGRect(x: 0, y: 0, width: 400, height: 300))
        let metering = Metering(average: 0.18, median: 0.18, highlight: 0.18, peak: 0.18, suggestedGain: 1)
        let source = SourceImage(image: flat, properties: [:], isRAW: true, metering: metering)
        let cropped = developer.crop(source, zoom: 2)
        XCTAssertEqual(cropped.image.extent, CGRect(x: 0, y: 0, width: 200, height: 150))
        XCTAssertEqual(developer.crop(source, zoom: 1).image.extent, flat.extent)
    }

    func testMatchingIgnoresABrightWindow() throws {
        // A frame 1 stop darker than the reference, except for 2 tones blown far out.
        let reference = [0.05, 0.08, 0.12, 0.18, 0.30, 0.45]
        var source = reference.map { $0 / 2 }
        source[4] = 9
        source[5] = 14
        let stops = try XCTUnwrap(FilmDeveloper.matchStops(reference: reference, source: source))
        XCTAssertEqual(stops, 1, accuracy: 0.01)
        // Frames at the meter's floor cannot be compared.
        XCTAssertNil(FilmDeveloper.matchStops(reference: Array(repeating: 0.004, count: 6),
                                              source: Array(repeating: 0.004, count: 6)))
    }

    func testHighlightRolloffLandsOnTheViewfinder() throws {
        let knee = FilmDeveloper.highlightKnee
        // A window 12 times brighter than the viewfinder showed it.
        let softness = try XCTUnwrap(FilmDeveloper.highlightSoftness(reference: 1.2, source: 14.4))
        XCTAssertEqual(knee + softness * log(1 + (14.4 - knee) / softness), 1.2, accuracy: 0.01)
        // Highlights already at the viewfinder's level are left alone.
        XCTAssertNil(FilmDeveloper.highlightSoftness(reference: 1.0, source: 0.9))
        // An extreme highlight cannot flatten everything above the knee.
        XCTAssertEqual(try XCTUnwrap(FilmDeveloper.highlightSoftness(reference: 0.7, source: 200)), 0.1, accuracy: 0.001)
    }
}

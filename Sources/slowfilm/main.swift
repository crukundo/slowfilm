import CoreGraphics
import CoreImage
import CoreText
import FilmKit
import Foundation
import ImageIO

// Command-line tool for developing photos and tuning film stocks on a Mac.

let usage = """
slowfilm: develop photos through film stocks

  slowfilm stocks
      List the film library.

  slowfilm develop <photo> [--stock <id>] [--out <file>] [--ev <stops>]
                    [--max <pixels>] [--grain <x>] [--halation <x>] [--seed <n>] [--no-meter]
                    [--highlights <softness>] [--leak] [--date] [--border white|black]
      Develop one photo. The output type follows the file extension (heic, jpg, png, tif).
      --highlights compresses bright areas. Try 0.5 for a gentle roll-off and 0.1 for a firm one.
      --leak adds a light leak. Its place follows --seed.
      --date stamps today's date in the corner.
      --border adds a white or black border.

  slowfilm sheet <photo> [--out <file>] [--tile <pixels>] [--ev <stops>]
      Make a contact sheet of the photo in every stock.

  slowfilm meter <photo>
      Show what the meter reads from the photo.
"""

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

/// Splits arguments into positional values and --name value options.
func parse(_ arguments: [String], flags: Set<String> = []) -> (positional: [String], options: [String: String]) {
    var positional: [String] = []
    var options: [String: String] = [:]
    var index = 0
    while index < arguments.count {
        let argument = arguments[index]
        if argument.hasPrefix("--") {
            let name = String(argument.dropFirst(2))
            if flags.contains(name) {
                options[name] = "true"
            } else if index + 1 < arguments.count {
                options[name] = arguments[index + 1]
                index += 1
            } else {
                fail("Option --\(name) needs a value.")
            }
        } else {
            positional.append(argument)
        }
        index += 1
    }
    return (positional, options)
}

func outputURL(_ path: String?, fallback: String) -> URL {
    let url = URL(fileURLWithPath: path ?? "Output/\(fallback)")
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    return url
}

func stops(_ gain: Double) -> String { String(format: "%+.2f", log2(gain)) }

let arguments = Array(CommandLine.arguments.dropFirst())
guard let command = arguments.first else { print(usage); exit(0) }
let (positional, options) = parse(Array(arguments.dropFirst()), flags: ["no-meter", "leak", "date"])
let developer = FilmDeveloper()

func settings() -> DevelopSettings {
    var settings = DevelopSettings()
    settings.exposure = Double(options["ev"] ?? "") ?? 0
    settings.grain = Double(options["grain"] ?? "") ?? 1
    settings.halation = Double(options["halation"] ?? "") ?? 1
    settings.seed = UInt32(options["seed"] ?? "") ?? 1
    settings.autoExposure = options["no-meter"] == nil
    settings.highlightSoftness = Double(options["highlights"] ?? "")
    settings.finish.lightLeak = options["leak"] != nil
    settings.finish.border = Finish.Border(rawValue: options["border"] ?? "") ?? .none
    if options["date"] != nil {
        settings.finish.dateStamp = true
        settings.dateStamp = DateStamp.text(for: Date())
    }
    return settings
}

do {
    switch command {
    case "stocks":
        for stock in Stocks.all {
            print("\(stock.id.padding(toLength: 16, withPad: " ", startingAt: 0)) \(stock.name), ISO \(stock.iso)")
            print("                 \(stock.note)")
        }

    case "meter":
        guard let path = positional.first else { fail(usage) }
        let source = try developer.load(URL(fileURLWithPath: path), maxLongEdge: 1024)
        let m = source.metering
        print(String(format: "average %.4f  median %.4f  highlight %.3f  peak %.3f", m.average, m.median, m.highlight, m.peak))
        print("mid grey is 0.18. Suggested correction: \(stops(m.suggestedGain)) stops")

    case "develop":
        guard let path = positional.first else { fail(usage) }
        let input = URL(fileURLWithPath: path)
        let stockID = options["stock"] ?? "lantern-400"
        guard let stock = Stocks.find(stockID) else { fail("No stock called \(stockID). Run: slowfilm stocks") }
        let start = Date()
        let source = try developer.load(input, maxLongEdge: Double(options["max"] ?? ""))
        let image = developer.develop(source, stock: stock, settings: settings())
        let name = "\(input.deletingPathExtension().lastPathComponent)-\(stock.id).heic"
        let output = outputURL(options["out"], fallback: name)
        try developer.write(image, to: output, source: source, stock: stock)
        let size = image.extent.size
        print("\(stock.name): \(Int(size.width)) x \(Int(size.height)), meter \(stops(source.metering.suggestedGain)) stops, "
              + String(format: "%.1f s", Date().timeIntervalSince(start)))
        print(output.path)

    case "sheet":
        guard let path = positional.first else { fail(usage) }
        let input = URL(fileURLWithPath: path)
        let tile = Double(options["tile"] ?? "") ?? 640
        let source = try developer.load(input, maxLongEdge: tile)
        var frames: [(String, CGImage)] = []
        // First frame: Apple's own rendering, to compare the stocks against.
        let reference = try developer.reference(input, maxLongEdge: tile)
        frames.append(("Apple default", try developer.makeCGImage(reference.cropped(to: source.image.extent))))
        for stock in Stocks.all {
            let image = developer.develop(source, stock: stock, settings: settings())
            frames.append(("\(stock.name)", try developer.makeCGImage(image)))
        }
        let output = outputURL(options["out"], fallback: "\(input.deletingPathExtension().lastPathComponent)-sheet.jpg")
        try writeSheet(frames, to: output)
        print(output.path)

    default:
        print(usage)
    }
} catch {
    fail("\(error)")
}

/// Lays frames out in a grid with a caption under each, like a contact sheet.
func writeSheet(_ frames: [(String, CGImage)], to url: URL) throws {
    guard let first = frames.first?.1 else { return }
    let columns = first.width >= first.height ? 4 : 5
    let rows = Int(ceil(Double(frames.count) / Double(columns)))
    let gap = 18, caption = 34
    let width = columns * first.width + (columns + 1) * gap
    let height = rows * (first.height + caption) + (rows + 1) * gap

    guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: FilmDeveloper.outputSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        throw FilmError.renderFailed
    }
    context.setFillColor(CGColor(gray: 0.07, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))

    let font = CTFontCreateWithName("Menlo" as CFString, 17, nil)
    let attributes: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0.85, alpha: 1),
    ]
    for (index, frame) in frames.enumerated() {
        let column = index % columns, row = index / columns
        let x = gap + column * (first.width + gap)
        // Core Graphics counts rows from the bottom.
        let top = gap + row * (first.height + caption + gap)
        let y = height - top - first.height
        context.draw(frame.1, in: CGRect(x: x, y: y, width: frame.1.width, height: frame.1.height))
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: frame.0, attributes: attributes))
        context.textPosition = CGPoint(x: x, y: y - 24)
        CTLineDraw(line, context)
    }

    guard let image = context.makeImage(),
          let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil) else {
        throw FilmError.renderFailed
    }
    CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { throw FilmError.renderFailed }
}

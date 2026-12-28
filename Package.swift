// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "SlowFilm",
    platforms: [.macOS(.v13), .iOS(.v17)],
    products: [
        .library(name: "FilmKit", targets: ["FilmKit"]),
        .executable(name: "slowfilm", targets: ["slowfilm"]),
    ],
    targets: [
        // The develop pipeline. Shared by the Mac command-line tool and the iPhone app.
        .target(name: "FilmKit"),
        // Mac command-line tool for developing files and tuning film stocks.
        .executableTarget(name: "slowfilm", dependencies: ["FilmKit"]),
        .testTarget(name: "FilmKitTests", dependencies: ["FilmKit"]),
    ]
)

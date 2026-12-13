// swift-tools-version: 5.9
import PackageDescription

// Die App baut über build.sh mit swiftc. Dieses Paket beschreibt dieselben Quellen
// für Werkzeuge (z. B. CodeQL), die einen Swift-Build brauchen.
let package = Package(
    name: "Takt",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Takt",
            path: "Sources",
            swiftSettings: [.unsafeFlags(["-enable-bare-slash-regex"])]
        )
    ]
)

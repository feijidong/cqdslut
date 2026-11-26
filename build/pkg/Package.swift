// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "cqdslut",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "cqdslut",
            path: "Sources/cqdslut",
            swiftSettings: [.unsafeFlags(["-swift-version", "5"])]
        )
    ]
)

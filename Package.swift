// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "QuickShot",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "QuickShot",
            path: "Sources/QuickShot"
        )
    ],
    swiftLanguageVersions: [.v5]
)

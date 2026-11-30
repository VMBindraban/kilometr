// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DriveLog",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "DriveLog"),
        .testTarget(name: "DriveLogTests", dependencies: ["DriveLog"]),
    ],
    swiftLanguageModes: [.v5]
)

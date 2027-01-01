// swift-tools-version: 6.0
import Foundation
import PackageDescription

// build.sh links CmuxRemoteLayerKit to the pane SDK of the cmux on this Mac. Without that link only the
// reading half is built, so `swift test` works in a fresh clone.
let sdk = FileManager.default.fileExists(atPath: Context.packageDirectory + "/CmuxRemoteLayerKit/Package.swift")

let package = Package(
    name: "InfoWindow",
    platforms: [.macOS(.v14)],
    dependencies: sdk ? [.package(path: "CmuxRemoteLayerKit")] : [],
    targets: [
        .target(name: "InfoCore"),
        .testTarget(name: "InfoCoreTests", dependencies: ["InfoCore"]),
    ] + (sdk ? [.executableTarget(name: "InfoWindow", dependencies: ["InfoCore", .product(name: "CmuxRemoteLayerKit", package: "CmuxRemoteLayerKit")])] : []),
    swiftLanguageModes: [.v5]
)

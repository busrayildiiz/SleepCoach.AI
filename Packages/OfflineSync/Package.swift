// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "OfflineSync",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "OfflineSync", targets: ["OfflineSync"])],
    targets: [
        .target(name: "OfflineSync"),
        .testTarget(name: "OfflineSyncTests", dependencies: ["OfflineSync"])
    ]
)

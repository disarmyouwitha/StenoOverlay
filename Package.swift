// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "StenoOverlayCore",
    platforms: [.macOS(.v14)],
    products: [.library(name: "StenoCore", targets: ["StenoCore"])],
    targets: [.target(name: "StenoCore"), .testTarget(name: "StenoCoreTests", dependencies: ["StenoCore"])]
)

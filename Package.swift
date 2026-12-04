// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "StenoOverlayCore",
    platforms: [.macOS(.v14)],
    products: [.library(name: "StenoCore", targets: ["StenoCore"])],
    targets: [
        .systemLibrary(name: "CSQLite", pkgConfig: "sqlite3", providers: [.apt(["libsqlite3-dev"])]),
        .target(name: "StenoCore", dependencies: ["CSQLite"]),
        .testTarget(name: "StenoCoreTests", dependencies: ["StenoCore", "CSQLite"])
    ]
)

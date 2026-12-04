// swift-tools-version: 5.9
import PackageDescription

#if os(macOS)
let sqlitePackageConfig: String? = nil // SQLite is provided by the macOS SDK.
#else
let sqlitePackageConfig: String? = "sqlite3"
#endif

let package = Package(
    name: "StenoOverlayCore",
    platforms: [.macOS(.v14)],
    products: [.library(name: "StenoCore", targets: ["StenoCore"])],
    targets: [
        .systemLibrary(name: "CSQLite", pkgConfig: sqlitePackageConfig, providers: [.apt(["libsqlite3-dev"])]),
        .target(name: "StenoCore", dependencies: ["CSQLite"]),
        .testTarget(name: "StenoCoreTests", dependencies: ["StenoCore", "CSQLite"])
    ]
)

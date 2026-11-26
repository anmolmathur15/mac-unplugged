// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BatterySession",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "BatterySession", targets: ["BatterySession"])],
    targets: [
        .systemLibrary(name: "CSQLite"),
        .target(name: "CBatteryProcess"),
        .target(name: "BatteryCore", dependencies: ["CSQLite", "CBatteryProcess"]),
        .executableTarget(name: "BatterySession", dependencies: ["BatteryCore"]),
        .testTarget(name: "BatteryCoreTests", dependencies: ["BatteryCore"])
    ]
)

// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MacUnplugged",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "mac-unplugged", targets: ["MacUnplugged"])],
    targets: [
        .systemLibrary(name: "CSQLite"),
        .target(name: "CBatteryProcess"),
        .target(name: "BatteryCore", dependencies: ["CSQLite", "CBatteryProcess"]),
        .executableTarget(name: "MacUnplugged", dependencies: ["BatteryCore"]),
        .testTarget(name: "BatteryCoreTests", dependencies: ["BatteryCore"])
    ]
)

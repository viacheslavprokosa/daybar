// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Daybar",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "Daybar", targets: ["DaybarApp"])],
    targets: [
        .systemLibrary(name: "CSQLite"),
        .target(name: "DaybarCore", dependencies: ["CSQLite"]),
        .executableTarget(name: "DaybarApp", dependencies: ["DaybarCore"]),
        .testTarget(name: "DaybarCoreTests", dependencies: ["DaybarCore"])
    ]
)

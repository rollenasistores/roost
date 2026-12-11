// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Roost",
    platforms: [.macOS(.v13)],
    targets: [
        // Layout and config logic with no dependency on the window server, so it can be checked from the command line.
        .target(name: "RoostCore", path: "Sources/RoostCore"),
        .executableTarget(name: "Roost", dependencies: ["RoostCore"], path: "Sources/Roost"),
        .executableTarget(name: "RoostCtl", path: "Sources/RoostCtl"),
        .executableTarget(name: "RoostCheck", dependencies: ["RoostCore"], path: "Sources/RoostCheck"),
    ]
)
